defmodule RuBEAM.Compiler.Namespaces do
  @moduledoc """
  Flattens `module` nesting before compilation. Classes are closed and modules
  are namespaces, so all of this is static:

    * `module Text; module Levenshtein; ...; end; end` becomes a class node named
      `"Text::Levenshtein"` marked `"__module"`. Under `extend self` /
      `module_function` its `def`s become module functions (`def self.x`).
    * classes inside modules are hoisted with their full name (`"Text::WhiteSimilarity"`)
    * constant writes inside modules are hoisted (in order) as `"Text::X" = ...`

  Every hoisted class carries `"__lex"`: its lexical constant scopes, innermost
  first (`["Text::WhiteSimilarity", "Text"]`), which the compiler uses to resolve
  constant references like Ruby does.
  """

  alias RuBEAM.Compiler.Unsupported
  alias RuBEAM.Locals

  # receiver-less calls in a class body that declare (compiled statically);
  # anything else is a DSL call run at load time
  @class_declarations ~w(attr_reader attr_accessor attr_writer private public protected private_class_method
                         public_class_method include extend prepend alias_method module_function ruby2_keywords
                         private_constant deprecate_constant public_constant undef_method remove_method
                         define_method attr require require_relative)

  @constant_writes ~w(constant_write_node constant_or_write_node constant_and_write_node constant_operator_write_node)

  def flatten(stmts) do
    stmts = stmts |> RuBEAM.Compiler.Structs.with_bases() |> RuBEAM.Compiler.Structs.run() |> outer_locals() |> Enum.map(&builtin_module/1)
    # every constant the program defines, for compile-time `defined?(X)`
    known = known_constants(stmts, [], MapSet.new())
    Process.put({__MODULE__, :known}, known)
    stmts = own_facts(stmts, known)
    stmts = decided_constants(stmts)
    Process.put({__MODULE__, :module_names}, module_names(stmts, [], %{}))
    # modules with `extend self` (or a bare module_function) in any reopening:
    # Ruby makes all their instance methods singleton methods too
    Process.put({__MODULE__, :function_modules}, function_modules(stmts, [], MapSet.new()))
    Process.put({__MODULE__, :handles}, handles(stmts))
    stmts = RuBEAM.Compiler.Conditional.run(stmts, &decision/1, &left_out(&1, &2, nil))
    stmts |> Enum.flat_map(&top(&1, [])) |> own_class_methods() |> merge_modules() |> merge_classes() |> final_aliases() |> RuBEAM.Compiler.Extends.run() |> mixins() |> inherited_aliases()
  end

  # A RUBY_VERSION of a class's own, read in that class, in one under it or that includes it, or in what's inside
  # these, isn't Ruby's. (Classes by the last part of their names: one too many is asked when it runs)
  @facts ["RUBY_VERSION", "RUBY_ENGINE", "RUBY_PLATFORM"]
  defp own_facts(stmts, known) do
    owners = for k <- known, is_binary(k), [fact, owner | _] <- [k |> String.split("::") |> Enum.reverse()], fact in @facts, uniq: true, do: {owner, fact}
    if owners == [], do: stmts, else: mark_facts(stmts, have_facts(Map.new(Enum.group_by(owners, &elem(&1, 0), &elem(&1, 1))), ups(stmts, [])), [])
  end

  # [{class, one that it's under or includes}]
  defp ups(%{"type" => t} = n, acc) when t in ["class_node", "module_node"] do
    name = last_name(n["constant_path"]) || n["name"]
    mixed = for %{"type" => "call_node", "receiver" => nil, "name" => m, "arguments" => %{"arguments" => args}} when m in ["include", "prepend"] <- body_list(n["body"]), a <- args, do: a
    ups(n["body"], for(up <- [n["superclass"] | mixed], up = last_name(up), do: {name, up}) ++ acc)
  end

  defp ups(%{"type" => "def_node"}, acc), do: acc
  defp ups(%{} = n, acc), do: Enum.reduce(Map.values(n), acc, &ups/2)
  defp ups(l, acc) when is_list(l), do: Enum.reduce(l, acc, &ups/2)
  defp ups(_, acc), do: acc

  defp last_name(n), do: with(name when is_binary(name) <- path_name(n), do: name |> String.split("::") |> List.last())

  defp have_facts(have, ups) do
    more = Enum.reduce(ups, have, fn {c, up}, have -> if(have[up], do: Map.update(have, c, have[up], &Enum.uniq(&1 ++ have[up])), else: have) end)
    if more == have, do: have, else: have_facts(more, ups)
  end

  defp mark_facts(%{"type" => t} = n, have, own) when t in ["class_node", "module_node"],
    do: %{n | "body" => mark_facts(n["body"], have, own ++ (have[last_name(n["constant_path"]) || n["name"]] || []))}

  defp mark_facts(%{"type" => "constant_read_node", "name" => c} = n, _, own) when c in @facts, do: if(c in own, do: Map.put(n, "__own_fact", true), else: n)
  defp mark_facts(%{} = n, have, own), do: Map.new(n, fn {k, v} -> {k, mark_facts(v, have, own)} end)
  defp mark_facts(l, have, own) when is_list(l), do: Enum.map(l, &mark_facts(&1, have, own))
  defp mark_facts(x, _, _), do: x

  # `X = Class.new do … end` at the top level: its body sees the file's locals. Those
  # it uses are given to the body as locals of its own (`x = x`), which
  # locals_to_consts makes constants of the class.
  defp outer_locals(stmts) do
    {stmts, _} =
      Enum.map_reduce(stmts, %{}, fn st, written ->
        f = is_integer(st["line"]) && div(st["line"], 1_000_000)
        seen = Map.get(written, f, MapSet.new())
        {give_locals(st, seen), Map.put(written, f, Locals.written(st, seen))}
      end)

    stmts
  end

  defp give_locals(%{"type" => t, "body" => %{"body" => body} = b} = c, seen) when t in ["class_node", "module_node"] and not is_map_key(c, "__keyword") and is_list(body) do
    case c |> Locals.free() |> MapSet.intersection(seen) |> Enum.sort() do
      [] ->
        c

      names ->
        l = c["line"]
        given = for x <- names, do: %{"type" => "local_variable_write_node", "name" => x, "line" => l, "value" => %{"type" => "local_variable_read_node", "name" => x, "line" => l}}
        %{c | "body" => %{b | "body" => given ++ body}}
    end
  end

  defp give_locals(st, _), do: st

  # `module Enumerable` / `module Comparable` add methods to every class that
  # includes them (Array, Hash, String…): compiled like a reopened builtin class.
  # `module Kernel` methods are Object's.
  defp builtin_module(%{"type" => "module_node", "constant_path" => %{"type" => "constant_read_node", "name" => m}} = n)
       when m in ["Enumerable", "Comparable", "Kernel"] do
    name = if m == "Kernel", do: "Object", else: m

    n
    |> Map.merge(%{
      "type" => "class_node",
      "name" => name,
      "constant_path" => %{"type" => "constant_read_node", "name" => name, "line" => n["line"]},
      "superclass" => nil,
      "__builtin_module" => m
    })
  end

  defp builtin_module(n), do: n

  defp function_modules(%{"type" => "module_node"} = n, lex, acc) do
    name = path_name(n["constant_path"]) || n["name"]
    full = qualify(name, lex)
    body = (n["body"] && n["body"]["body"]) || []

    acc =
      if Enum.any?(body, &match?(%{"type" => "call_node", "receiver" => nil, "name" => "extend", "arguments" => %{"arguments" => [%{"type" => "self_node"}]}}, &1)),
        do: MapSet.put(acc, full),
        else: acc

    function_modules(body, [full | lex], acc)
  end

  defp function_modules(%{"type" => "class_node"} = n, lex, acc) do
    name = path_name(n["constant_path"]) || n["name"]
    function_modules((n["body"] && n["body"]["body"]) || [], [qualify(name, lex) | lex], acc)
  end

  defp function_modules(list, lex, acc) when is_list(list), do: Enum.reduce(list, acc, &function_modules(&1, lex, &2))
  defp function_modules(%{"type" => "statements_node", "body" => b}, lex, acc), do: function_modules(b, lex, acc)
  defp function_modules(_, _lex, acc), do: acc

  defp known_constants(%{"type" => t} = n, lex, acc) when t in ["class_node", "module_node"] do
    name = path_name(n["constant_path"]) || n["name"]
    full = Enum.join(Enum.reverse([name | lex]), "::")
    acc = acc |> MapSet.put(name) |> MapSet.put(full)
    known_constants(n["body"], [name | lex], acc)
  end

  defp known_constants(%{"type" => "constant_write_node", "name" => name}, lex, acc),
    do: acc |> MapSet.put(name) |> MapSet.put(Enum.join(Enum.reverse([name | lex]), "::"))

  # `def self.m` in X: "X.m" (and "Last.m"), for `defined?(X.m)`
  defp known_constants(%{"type" => "def_node", "receiver" => %{"type" => "self_node"}, "name" => m}, [_ | _] = lex, acc) do
    full = Enum.join(Enum.reverse(lex), "::")
    acc |> MapSet.put(full <> "." <> m) |> MapSet.put(hd(lex) <> "." <> m)
  end

  # (and a `def` in `class << self`)
  defp known_constants(%{"type" => "singleton_class_node", "expression" => %{"type" => "self_node"} = self, "body" => body}, [_ | _] = lex, acc) do
    own = for %{"type" => "def_node", "receiver" => nil} = d <- body_list(body), do: %{d | "receiver" => self}
    known_constants(own, lex, known_constants(body, lex, acc))
  end

  defp known_constants(%{"type" => "def_node"}, _lex, acc), do: acc
  defp known_constants(%{"type" => _} = n, lex, acc), do: Enum.reduce(n, acc, fn {_, v}, acc -> known_constants(v, lex, acc) end)
  defp known_constants(list, lex, acc) when is_list(list), do: Enum.reduce(list, acc, &known_constants(&1, lex, &2))
  defp known_constants(_, _lex, acc), do: acc

  # `Base = defined?(Faraday::Response::Middleware) ? Faraday::Response::Middleware : Faraday::Middleware`
  # in a file or a module's body: the constant it comes to, so that it can be a superclass
  defp decided_constants(list) when is_list(list), do: Enum.map(list, &decided_constants/1)

  defp decided_constants(%{"type" => t, "body" => %{"type" => "statements_node", "body" => b} = body} = n) when t in ["class_node", "module_node"],
    do: %{n | "body" => %{body | "body" => decided_constants(b)}}

  defp decided_constants(%{"type" => "constant_write_node", "value" => %{"type" => "if_node", "predicate" => p, "statements" => %{"body" => [yes]},
                             "subsequent" => %{"type" => "else_node", "statements" => %{"body" => [no]}}}} = n) do
    case {path_name(yes) && path_name(no), static_defined(p)} do
      {nil, _} -> n
      {_, nil} -> n
      {_, v} -> %{n | "value" => if(v, do: yes, else: no)}
    end
  end

  defp decided_constants(n), do: n

  # `X = A::B` in a file or a module's body: "X" => {"A::B", the scopes it's read in}
  defp module_names(list, lex, acc) when is_list(list), do: Enum.reduce(list, acc, &module_names(&1, lex, &2))
  defp module_names(%{"type" => "statements_node", "body" => b}, lex, acc), do: module_names(b, lex, acc)

  defp module_names(%{"type" => t} = n, lex, acc) when t in ["class_node", "module_node"] do
    name = path_name(n["constant_path"]) || n["name"]
    module_names(n["body"], [if(lex == [] or rooted?(n["constant_path"]), do: name, else: hd(lex) <> "::" <> name) | lex], acc)
  end

  defp module_names(%{"type" => "constant_write_node", "name" => name, "value" => %{"type" => t} = v}, lex, acc) when t in ["constant_read_node", "constant_path_node"] do
    case path_name(v) do
      nil -> acc
      # (`X = ::Target`: read at the top)
      path -> Map.put(acc, if(lex == [], do: name, else: hd(lex) <> "::" <> name), {path, if(rooted?(v), do: [], else: lex)})
    end
  end

  defp module_names(_, _, acc), do: acc

  # `defined?(X)` / `defined?(A::B)` with a constant: true/false at compile time
  # (the program is closed), nil when it isn't a constant test
  defp static_defined(%{"type" => "defined_node", "value" => %{"type" => "parentheses_node", "body" => %{"body" => [inner]}}} = d),
    do: static_defined(%{d | "value" => inner})

  defp static_defined(%{"type" => "defined_node", "value" => %{"type" => t} = v}) when t in ["constant_read_node", "constant_path_node"] do
    name = if t == "constant_read_node", do: v["name"], else: path_name(v)
    known = Process.get({__MODULE__, :known}, MapSet.new())
    name = String.trim_leading(name || "", "::")

    # a bare name may be relative (any namespace's X); a path must match as a
    # whole, or as the tail of a known path when not rooted at ::
    rooted = t == "constant_path_node" and String.starts_with?(path_name(v) || "", "::")
    qualified = String.contains?(name, "::")

    name != "" and
      (RuBEAM.Values.core_const?(name) or MapSet.member?(known, name) or
         (not qualified and MapSet.member?(known, name)) or
         (qualified and not rooted and Enum.any?(known, &String.ends_with?(&1, "::" <> name))))
  end

  # `defined?(OpenSSL.fixed_length_secure_compare)`: false when the receiver
  # constant doesn't exist (otherwise it depends on the method: undecided)
  defp static_defined(%{"type" => "defined_node", "value" => %{"type" => "call_node", "receiver" => %{"type" => rt} = r}} = d)
       when rt in ["constant_read_node", "constant_path_node"] do
    if static_defined(%{d | "value" => r}) do
      known = Process.get({__MODULE__, :known}, MapSet.new())
      name = String.trim_leading(path_name(r) || "", "::")
      m = d["value"]["name"]
      MapSet.member?(known, name <> "." <> m) or MapSet.member?(known, (name |> String.split("::") |> List.last()) <> "." <> m)
    else
      false
    end
  end

  # `X.const_defined?(:Y)` is `defined?(X::Y)`
  defp static_defined(%{"type" => "call_node", "name" => "const_defined?", "receiver" => %{"type" => rt} = r,
                     "arguments" => %{"arguments" => [%{"type" => "symbol_node"} = s]}} = c)
       when rt in ["constant_read_node", "constant_path_node"] do
    static_defined(%{"type" => "defined_node", "line" => c["line"],
             "value" => %{"type" => "constant_path_node", "parent" => r, "name" => s["unescaped"] || s["value"], "line" => c["line"]}})
  end

  # (Rack takes ERB's method for escape_html, which Rails doesn't change, or else CGI's, a
  # method that can be compiled in place: the same here)
  defp static_defined(%{"type" => "and_node", "left" => %{"type" => "defined_node"},
                        "right" => %{"type" => "call_node", "name" => "instance_method", "receiver" => %{"type" => "constant_path_node", "name" => "Escape", "parent" => %{"name" => "ERB"}}}}), do: false

  defp static_defined(%{"type" => "and_node", "left" => l, "right" => r}) do
    case static_defined(l) do
      false -> false
      true -> static_defined(r)
      nil -> nil
    end
  end

  # (there's no GC to ask: `if GC.respond_to?(:total_time)`, `if GC.stat.key?(:total_allocated_objects)`)
  defp static_defined(%{"type" => "call_node", "receiver" => %{"type" => "constant_read_node", "name" => "GC"}}), do: false
  defp static_defined(%{"type" => "call_node", "receiver" => %{"type" => "call_node", "receiver" => %{"type" => "constant_read_node", "name" => "GC"}}}), do: false

  # `if RUBY_VERSION < "4"`, `if RUBY_ENGINE == "jruby"`, `if Gem::Version.new(RUBY_VERSION) >= Gem::Version.new("3.4")`
  defp static_defined(%{"type" => "call_node", "name" => op, "receiver" => r, "arguments" => %{"arguments" => [a]}} = n) when op in ["<", "<=", ">", ">=", "==", "!="] do
    version? = version_new?(r)

    # (`"3" == Gem::Version.new("3")` is a String's `==`)
    with {:ok, x} <- ruby_fact(r), {:ok, y} <- ruby_fact(a), true <- n["block"] == nil and (version? or not version_new?(a)),
         true <- not version? or Enum.all?([x, y], &(&1 =~ ~r/\A\d+(\.\d+)*\z/)) do
      order = if version?, do: compare_versions(x, y), else: if(x == y, do: 0, else: if(x < y, do: -1, else: 1))
      %{"<" => order < 0, "<=" => order <= 0, ">" => order > 0, ">=" => order >= 0, "==" => order == 0, "!=" => order != 0}[op]
    else
      _ -> nil
    end
  end

  # (Nokogiri here has no HTML5 parser: Loofah and rails-html-sanitizer ask)
  defp static_defined(%{"type" => "call_node", "name" => "html5_support?", "arguments" => nil}), do: true

  defp static_defined(%{"type" => "parentheses_node", "body" => %{"type" => "statements_node", "body" => [e]}}), do: static_defined(e)
  # `String.method_defined?(:encode)`: core classes from their method tables;
  # other classes: the polyfill idiom, "not defined" (see Loader)
  defp static_defined(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => rt} = r,
                        "arguments" => %{"arguments" => [%{"type" => "symbol_node"} = s | _]}})
       when rt in ["constant_read_node", "constant_path_node"] and m in ["method_defined?", "public_method_defined?"] do
    c = path_name(r)
    name = s["unescaped"] || s["value"]
    if c && RuBEAM.Values.builtin?(c), do: RuBEAM.MethodTables.responds?(c, name) == true, else: false
  end

  # `if Process.respond_to?(:fork)`: no fork on the BEAM
  defp static_defined(%{"type" => "call_node", "name" => "respond_to?", "receiver" => %{"type" => "constant_read_node", "name" => "Process"},
                        "arguments" => %{"arguments" => [%{"type" => "symbol_node"} = s]}}) do
    if (s["unescaped"] || s["value"]) in ["fork", "_fork", "daemon", "spawn"], do: (s["unescaped"] || s["value"]) == "spawn", else: nil
  end

  defp static_defined(%{"type" => "or_node", "left" => l, "right" => r}) do
    case static_defined(l) do
      true -> true
      false -> static_defined(r)
      nil -> if static_defined(r) == true, do: true
    end
  end

  defp static_defined(%{"type" => "call_node", "name" => "!", "receiver" => r, "arguments" => nil}) when r != nil do
    case static_defined(r) do
      v when is_boolean(v) -> not v
      nil -> nil
    end
  end

  # `Object.new.respond_to?(:untaint)` / `"".respond_to?(:unpack1)`: feature
  # tests on core classes, decided from their method tables
  defp static_defined(%{"type" => "call_node", "name" => "respond_to?", "receiver" => r,
                        "arguments" => %{"arguments" => [%{"type" => "symbol_node"} = s]}}) do
    c =
      case r do
        %{"type" => "call_node", "name" => "new", "arguments" => nil, "receiver" => %{"type" => "constant_read_node", "name" => k}} -> k
        %{"type" => "string_node"} -> "String"
        %{"type" => "integer_node"} -> "Integer"
        %{"type" => "array_node"} -> "Array"
        %{"type" => "hash_node"} -> "Hash"
        _ -> nil
      end

    if c && RuBEAM.Values.builtin?(c), do: RuBEAM.MethodTables.responds?(c, s["unescaped"] || s["value"]) == true
  end

  defp static_defined(_), do: nil

  # `defined?(::Enumerator)`: a core constant, there whatever the program defines
  defp core_test?(%{"value" => %{"type" => "parentheses_node", "body" => %{"body" => [inner]}}}), do: core_test?(%{"value" => inner})

  defp core_test?(%{"value" => %{"type" => t} = v}) when t in ["constant_read_node", "constant_path_node"] do
    name = String.trim_leading((t == "constant_read_node" && v["name"]) || path_name(v) || "", "::")
    RuBEAM.Values.core_const?(name)
  end

  defp core_test?(_), do: false

  defp defines_tested?(st, %{"type" => "defined_node", "value" => %{"type" => "parentheses_node", "body" => %{"body" => [inner]}}} = d),
    do: defines_tested?(st, %{d | "value" => inner})

  defp defines_tested?(st, %{"type" => "defined_node", "value" => v} = d) do
    tested = if not core_test?(d), do: (v["type"] == "constant_read_node" && v["name"]) || path_name(v)
    last = tested && tested |> String.split("::") |> List.last()

    case st do
      %{"type" => "constant_write_node", "name" => ^last} -> true
      %{"type" => t} = d when t in ["class_node", "module_node"] -> (path_name(d["constant_path"]) || d["name"]) in [tested, last]
      _ -> false
    end
  end

  defp defines_tested?(_, _), do: false

  # A class may be reopened to add to it (methods, includes, constants), as long
  # as no method is defined twice: the program is still closed (every reopening is
  # known at compile time), there is just no monkey patching.
  defp merge_classes(nodes) do
    names = for %{"type" => "class_node", "name" => n} <- nodes, into: MapSet.new(), do: n

    {out, _} =
      Enum.reduce(nodes, {[], %{}}, fn
        %{"type" => "class_node", "name" => name} = c, {out, seen} when not is_map_key(c, "__module") ->
          case seen do
            %{^name => idx} ->
              prev = Enum.at(out, idx)
              old = body_of(prev)
              # (`module A::B; class C` and `module A; module B; class C`: names
              # resolve in the scopes each is written in)
              new = if (c["__lex"] || []) == (prev["__lex"] || []), do: body_of(c), else: Enum.map(body_of(c), &own_scope(&1, c["__lex"] || []))
              key = fn d -> {d["receiver"] != nil, d["name"]} end
              defs = fn b -> MapSet.new(for %{"type" => "def_node"} = d <- b, do: key.(d)) end

              # a RuBEAM patch (shims/patches/*.after.rb) may replace a gem's method
              # (unless the patch keeps it under another name: `alias_method :__rails_x, :x`)
              # (in `class << self` too)
              kept = for d <- new, {_, o} <- [alias_names(d)], do: {d["__singleton"] == true, o}
              patched = MapSet.new(for %{"type" => "def_node", "__patch" => true} = d <- new, do: key.(d)) |> MapSet.difference(MapSet.new(kept))
              {dropped, old} = Enum.split_with(old, &(match?(%{"type" => "def_node"}, &1) and MapSet.member?(patched, key.(&1))))
              # (what its super is stays: see aliases/3)
              below = for %{"__below" => b} = d <- dropped, into: %{}, do: {key.(d), b}
              new = Enum.map(new, &if(match?(%{"type" => "def_node"}, &1) and is_map_key(below, key.(&1)), do: Map.put(&1, "__replaced", %{"__below" => below[key.(&1)]}), else: &1))

              # redefinitions: the later one wins, in body order (see aliases/1)
              _ = defs

              if superclass_name(prev) && superclass_name(c) && full_superclass(prev, names) != full_superclass(c, names),
                do: raise(Unsupported, message: "superclass mismatch for class #{name}", line: c["line"])

              merged =
                prev
                |> Map.put("body", %{"type" => "statements_node", "body" => old ++ new, "line" => prev["line"]})
                |> Map.put("superclass", prev["superclass"] || c["superclass"])

              {List.replace_at(out, idx, merged), seen}

            _ ->
              {out ++ [c], Map.put(seen, name, length(out))}
          end

        other, {out, seen} ->
          {out ++ [other], seen}
      end)

    out
  end

  defp own_scope(%{"type" => "def_node"} = d, lex), do: Map.put_new(d, "__lex", lex)
  defp own_scope(%{} = st, lex), do: Map.put_new(st, "__clex", lex)
  defp own_scope(st, _), do: st

  defp body_of(%{"body" => %{"body" => b}}) when is_list(b), do: b
  defp body_of(_), do: []
  # `class Blob < Record` inside ActiveStorage is `class ActiveStorage::Blob <
  # ActiveStorage::Record`: the name as its scopes find it
  defp full_superclass(c, names) do
    name = superclass_name(c)

    if String.starts_with?(name, "::"),
      do: String.trim_leading(name, "::"),
      else: Enum.find_value(tl(c["__lex"] || [nil]), name, &if(MapSet.member?(names, &1 <> "::" <> name), do: &1 <> "::" <> name))
  end

  defp superclass_name(%{"superclass" => nil}), do: nil
  defp superclass_name(%{"superclass" => sc}), do: if(rooted?(sc), do: "::" <> path_name(sc), else: path_name(sc))
  defp superclass_name(_), do: nil

  # `include M` copies M's instance methods into the class (the class's own
  # methods win, as in Ruby). Modules nobody includes keep only module functions.
  # Two included modules defining the same method (API#initialize, then
  # Attributes#initialize calling super): the later copy wins, and its super
  # reaches the earlier one, kept as a hidden method
  defp chain_copied_supers(body) do
    pool = hidden_versions(body)

    {out, _, links, _} =
      Enum.reduce(body, {[], %{}, %{}, %{}}, fn
        %{"type" => "def_node", "receiver" => nil, "__copied" => true, "name" => n} = d, {out, cur, links, seen} ->
          prev = cur[n]

          cond do
            # the same module's again (included by two others): already there
            is_map_key(seen, method_id(d)) ->
              {out, cur, links, seen}

            prev == nil ->
              {[d | out], Map.put(cur, n, d), links, Map.put(seen, method_id(d), n)}

            true ->
              hidden = "__super_#{n}_#{RuBEAM.Fresh.id(d["line"])}"

              case link_super(d, hidden, pool, seen) do
                {d2, link} ->
                  prev2 = %{prev | "name" => hidden, "body" => pin_super(prev["body"], n)}
                  {[d2 | Enum.map(out, &if(&1 === prev, do: prev2, else: &1))], Map.put(cur, n, d2), Map.merge(links, link), Map.put(seen, method_id(d), n)}

                nil ->
                  {[d | Enum.reject(out, &(&1 === prev))], Map.put(cur, n, d), links, Map.put(seen, method_id(d), n)}
              end
          end

        st, {out, cur, links, seen} ->
          {[st | out], cur, links, seen}
      end)

    out |> Enum.reverse() |> apply_links(links)
  end

  # which method in the source it is, whatever it's been renamed to
  defp method_id(d), do: {Regex.replace(~r/^__super_(.+)_\d+x\d+$/, d["name"], "\\1"), d["line"], d["__lex"]}

  # included versions that were hidden behind a newer one, by name
  defp hidden_versions(defs), do: for(%{"type" => "def_node", "receiver" => nil, "name" => "__super_" <> _ = n} = d <- defs, into: %{}, do: {n, d})

  # `super` in `d` goes to the method `target`: {d, links}, or nil when nothing
  # here calls super. A method whose super was already directed to a hidden
  # version (its module includes another one that has the method too) passes it
  # on from the oldest of those: links is %{that one's name => target}. If the
  # chain gets to a module that's already further back (`seen`: method => the name
  # it has there), as in Ruby it isn't there twice: what called it here calls
  # `target`, links being %{{:call, name} => target}
  defp link_super(d, target, pool, seen) do
    if calls_super?(d["body"]) do
      {super_to_call(d, target), %{}}
    else
      case hidden_tail(d, pool, [], seen) do
        nil -> nil
        key -> {d, %{key => target}}
      end
    end
  end

  defp hidden_tail(d, pool, walked, seen) do
    Enum.find_value(hidden_calls(d["body"]), fn n ->
      case pool[n] do
        nil -> nil
        h -> cond do
          n in walked -> nil
          Map.get(seen, method_id(h), n) != n -> {:call, n}
          calls_super?(h["body"]) -> n
          true -> hidden_tail(h, pool, [n | walked], seen)
        end
      end
    end)
  end

  defp hidden_calls(%{"type" => t}) when t in ~w(def_node class_node module_node), do: []
  defp hidden_calls(%{"type" => "call_node", "receiver" => nil, "name" => "__super_" <> _ = n} = c), do: [n | hidden_calls(Map.delete(c, "type"))]
  defp hidden_calls(%{} = n), do: Enum.flat_map(Map.values(n), &hidden_calls/1)
  defp hidden_calls(l) when is_list(l), do: Enum.flat_map(l, &hidden_calls/1)
  defp hidden_calls(_), do: []

  defp apply_links(defs, links) when links == %{}, do: defs

  defp apply_links(defs, links) do
    calls = for {{:call, n}, target} <- links, into: %{}, do: {n, target}

    Enum.map(defs, fn
      %{"type" => "def_node", "receiver" => nil, "name" => n} = d ->
        d = if t = links[n], do: super_to_call(d, t), else: d
        if calls == %{}, do: d, else: Map.update!(d, "body", &retarget(&1, calls))

      d ->
        d
    end)
  end

  defp retarget(%{"type" => "call_node", "receiver" => nil, "name" => n} = c, calls) when is_map_key(calls, n),
    do: retarget(%{c | "name" => calls[n]}, Map.delete(calls, n))

  defp retarget(%{} = n, calls), do: Map.new(n, fn {k, v} -> {k, retarget(v, calls)} end)
  defp retarget(l, calls) when is_list(l), do: Enum.map(l, &retarget(&1, calls))
  defp retarget(x, _), do: x

  @doc false
  def calls_super?(%{"type" => t}) when t in ["super_node", "forwarding_super_node"], do: true
  def calls_super?(%{"type" => t}) when t in ~w(def_node class_node module_node), do: false
  def calls_super?(%{} = n), do: Enum.any?(Map.values(n), &calls_super?/1)
  def calls_super?(list) when is_list(list), do: Enum.any?(list, &calls_super?/1)
  def calls_super?(_), do: false

  # included versions of one method, oldest first -> the newest under the name
  # `final`, its super calling the one before (kept hidden), and so on; the
  # oldest one's super goes past them all, to the superclass
  # -> {defs, links} (see link_super)
  defp chain_versions(defs, final, pool) do
    {[top | rest], links, _} =
      defs
      |> Enum.uniq_by(&method_id/1)
      |> Enum.reduce({[], %{}, %{}}, fn
        %{"name" => n} = d, {[prev | rest], links, seen} ->
          hidden = "__super_#{n}_#{RuBEAM.Fresh.id(d["line"])}"

          seen2 = seen_with(seen, d, n, pool)

          case link_super(d, hidden, pool, seen) do
            {d, link} -> {[d, %{prev | "name" => hidden} | rest], Map.merge(links, link), seen2}
            nil -> {[d], links, seen2}
          end

        %{"name" => n} = d, {[], links, seen} ->
          {[Map.update(d, "body", nil, &pin_super(&1, n))], links, seen_with(seen, d, n, pool)}
      end)

    {[%{top | "name" => final} | rest], links}
  end

  # `d` and the versions hidden behind it
  defp seen_with(seen, d, n, pool) do
    seen = Map.put_new(seen, method_id(d), n)

    Enum.reduce(hidden_calls(d["body"]), seen, fn h, seen ->
      case pool[h] do
        nil -> seen
        hd -> if is_map_key(seen, method_id(hd)), do: seen, else: seen_with(seen, hd, h, pool)
      end
    end)
  end

  # the names that `super` calls in a method are pinned to (an alias's copy)
  defp pinned_supers(%{"type" => t, "__super_name" => n}) when t in ["super_node", "forwarding_super_node"], do: [n]
  defp pinned_supers(%{"type" => t}) when t in ~w(def_node class_node module_node), do: []
  defp pinned_supers(%{} = n), do: Enum.flat_map(Map.values(n), &pinned_supers/1)
  defp pinned_supers(list) when is_list(list), do: Enum.flat_map(list, &pinned_supers/1)
  defp pinned_supers(_), do: []

  # a pinned super into an included module's method that the class keeps as
  # __super_<name>
  defp rewrite_pinned_super(%{"type" => t, "__super_name" => n} = node, copies, fwd) when t in ["super_node", "forwarding_super_node"] and is_map_key(copies, n),
    do: rewrite_super(node, "__super_" <> n, fwd)

  defp rewrite_pinned_super(%{"type" => t} = node, _copies, _fwd) when t in ~w(def_node class_node module_node), do: node
  defp rewrite_pinned_super(%{} = node, copies, fwd), do: Map.new(node, fn {k, v} -> {k, rewrite_pinned_super(v, copies, fwd)} end)
  defp rewrite_pinned_super(list, copies, fwd) when is_list(list), do: Enum.map(list, &rewrite_pinned_super(&1, copies, fwd))
  defp rewrite_pinned_super(other, _copies, _fwd), do: other

  @doc false
  def super_to_call(%{"parameters" => ps} = d, target) do
    %{d | "body" => rewrite_super(d["body"], target, forwarded_args(ps))}
  end

  defp rewrite_super(%{"type" => "forwarding_super_node"} = n, target, {args, blk}),
    do: super_call(n, target, args, n["block"] || blk)

  # (the method's block goes along, named or not)
  defp rewrite_super(%{"type" => "super_node"} = n, target, {_, blk}),
    do: super_call(n, target, (n["arguments"] && n["arguments"]["arguments"]) || [], n["block"] || blk)

  defp rewrite_super(%{"type" => t} = n, _target, _fwd) when t in ~w(def_node class_node module_node), do: n
  defp rewrite_super(%{} = n, target, fwd), do: Map.new(n, fn {k, v} -> {k, rewrite_super(v, target, fwd)} end)
  defp rewrite_super(list, target, fwd) when is_list(list), do: Enum.map(list, &rewrite_super(&1, target, fwd))
  defp rewrite_super(other, _target, _fwd), do: other

  defp super_call(n, target, args, blk) do
    l = n["line"]

    %{"type" => "call_node", "receiver" => nil, "name" => target, "line" => l, "block" => blk, "safe_navigation" => false,
      "arguments" => if(args == [], do: nil, else: %{"type" => "arguments_node", "arguments" => args, "line" => l})}
  end

  # bare `super`: the method's own parameters, passed on
  @own_block %{"type" => "block_argument_node", "expression" => nil, "line" => 0}
  def forwarded_args(nil), do: {[], @own_block}

  def forwarded_args(ps) do
    read = fn name -> %{"type" => "local_variable_read_node", "name" => name, "line" => 0} end
    pos = for(%{"name" => n} <- ps["requireds"] || [], do: read.(n)) ++ for(%{"name" => n} <- ps["optionals"] || [], do: read.(n))
    rest = if (r = ps["rest"]) && r["name"], do: [%{"type" => "splat_node", "expression" => read.(r["name"]), "line" => 0}], else: []
    blk = if (b = ps["block"]) && b["name"], do: %{"type" => "block_argument_node", "expression" => read.(b["name"]), "line" => 0}, else: @own_block

    kws =
      for(%{"name" => n} <- ps["keywords"] || [],
          do: %{"type" => "assoc_node", "line" => 0, "key" => %{"type" => "symbol_node", "unescaped" => n, "value" => n, "line" => 0}, "value" => read.(n)}) ++
        case ps["keyword_rest"] do
          %{"type" => "keyword_rest_parameter_node", "name" => n} when is_binary(n) -> [%{"type" => "assoc_splat_node", "value" => read.(n), "line" => 0}]
          _ -> []
        end

    kw = if kws == [], do: [], else: [%{"type" => "keyword_hash_node", "elements" => kws, "line" => 0}]
    fwd = if match?(%{"type" => "forwarding_parameter_node"}, ps["keyword_rest"]), do: [%{"type" => "forwarding_arguments_node", "line" => 0}], else: []
    posts = for(n <- (ps["rest"] || %{})["__posts"] || [], do: read.(n))
    {pos ++ rest ++ posts ++ kw ++ fwd, blk}
  end

  # `Range.prepend(M)` / `prepend M` in a class body, resolved statically: M's
  # methods replace the class's, whose own versions stay as __prepended_<name>
  # for M's `super` (into a builtin method, `super` stays as it is)
  defp prepends(nodes, table) do
    {top, nodes} =
      Enum.split_with(nodes, &match?(%{"type" => "call_node", "name" => "prepend", "receiver" => %{"type" => t}} when t in ["constant_read_node", "constant_path_node"], &1))

    by_class =
      Enum.reduce(top, %{}, fn c, acc ->
        # (`prepend P, Q` puts P before Q: Q goes in first)
        mods = Enum.reverse((c["arguments"] && c["arguments"]["arguments"]) || [])
        Map.update(acc, path_name(c["receiver"]), mods, &(&1 ++ mods))
      end)

    known = MapSet.new(for %{"type" => "class_node", "name" => n} <- nodes, do: n)

    extra =
      for {cname, _} <- by_class, not MapSet.member?(known, cname) do
        %{"type" => "class_node", "name" => cname, "line" => 0, "superclass" => nil,
          "constant_path" => %{"type" => "constant_read_node", "name" => cname, "line" => 0},
          "body" => %{"type" => "statements_node", "body" => [], "line" => 0}}
      end

    found =
      for %{"type" => "class_node", "name" => cname, "body" => %{"body" => body}} = c when not is_map_key(c, "__module") <- nodes ++ extra, into: %{} do
        inline = Enum.filter(body, &match?(%{"type" => "call_node", "receiver" => nil, "name" => "prepend"}, &1))

        mods =
          for(st <- inline, m <- Enum.reverse((st["arguments"] && st["arguments"]["arguments"]) || []), do: {m, stmt_lex(st, c)}) ++
            for m <- Map.get(by_class, cname, []), do: {m, c["__lex"] || []}

        # (nil: a module that isn't in the program, e.g. patched away: nothing to add.
        # One that's prepended again stays where it is)
        {cname, for({m, lex} <- mods, full = resolve_mixin(path_name(m), lex, table), uniq: true, do: full)}
      end

    Enum.map(nodes ++ extra, fn
      %{"type" => "class_node", "name" => cname, "body" => %{"body" => body} = b} = c when not is_map_key(c, "__module") ->
        body = Enum.reject(body, &match?(%{"type" => "call_node", "receiver" => nil, "name" => "prepend"}, &1))
        above = above(cname, found)
        %{c | "body" => %{b | "body" => Enum.reduce(found[cname], body, &prepend_defs(&2, table[&1], above))}}

      other ->
        other
    end)
  end

  # how many modules the classes above this one have prepended: their hidden methods' names are
  # taken (one of the same name here would override it, and be called by its module's super)
  defp above(cname, found), do: cname |> superclasses([]) |> Enum.map(&length(found[&1] || [])) |> Enum.sum()

  defp prepend_defs(body, pdefs, above \\ 0) do
    own = MapSet.new(for %{"type" => "def_node", "receiver" => nil, "name" => n} <- body, do: n)

    # (a second module with the method: what the first one put there needs another name than
    # the class's own version, which has this one)
    kept = fn n -> Stream.iterate(above + 1, &(&1 + 1)) |> Stream.map(&if(&1 == 1, do: "__prepended_" <> n, else: "__prepended_#{&1}_#{n}")) |> Enum.find(&(&1 not in own)) end

    renamed =
      Enum.map(body, fn
        %{"type" => "def_node", "receiver" => nil, "name" => n} = d ->
          if Enum.any?(pdefs, &match?(%{"type" => "def_node", "name" => ^n}, &1)), do: %{d | "name" => kept.(n), "body" => pin_super(d["body"], n)}, else: d

        st ->
          st
      end)

    added =
      Enum.map(pdefs, fn
        %{"type" => "def_node", "name" => n, "parameters" => ps} = d ->
          if MapSet.member?(own, n),
            do: %{d | "body" => rewrite_super(d["body"], kept.(n), forwarded_args(ps))},
            else: d

        st ->
          st
      end)

    renamed ++ added
  end

  # `prepend Other` in a module: as in a class, whose methods they are once the
  # module is included
  defp module_prepends(table) do
    for {name, defs} <- table, Enum.any?(defs, &(&1["type"] == "__module_prepend")), reduce: table do
      table ->
        {prepends, defs} = Enum.split_with(defs, &(&1["type"] == "__module_prepend"))

        defs =
          for(%{"mods" => mods, "__lex" => lex} <- prepends, m <- Enum.reverse(mods), full = resolve_mixin(path_name(m), lex, table), full != nil, uniq: true, do: full)
          |> Enum.reduce(defs, &prepend_defs(&2, Enum.reject(table[&1], fn d -> d["type"] == "__module_prepend" end)))

        Map.put(table, name, defs)
    end
  end

  # modules including modules: the included methods first, the module's own
  # (later) win; transitively, each module expanded once
  defp expand_includes(table) do
    Enum.reduce(Map.keys(table), table, fn name, t -> elem(expand_one(name, t, []), 1) end)
  end

  defp expand_one(name, table, stack) do
    defs = Map.get(table, name, [])

    if name in stack or not Enum.any?(defs, &match?(%{"type" => "__module_include"}, &1)) do
      {Enum.reject(defs, &match?(%{"type" => "__module_include"}, &1)), table}
    else
      {out, table} =
        Enum.reduce(defs, {[], table}, fn
          %{"type" => "__module_include", "mods" => mods, "__lex" => lex}, {out, table} ->
            # (`include A, B`: A comes first in the ancestors, as if included last)
            Enum.reduce(Enum.reverse(mods), {out, table}, fn m, {out, table} ->
              case resolve_mixin(path_name(m), lex, table) do
                nil -> {out, table}
                full ->
                  {inc, table} = expand_one(full, table, [name | stack])
                  {out ++ inc, table}
              end
            end)

          d, {out, table} ->
            {out ++ [d], table}
        end)

      # own definitions replace included ones of the same name
      own = MapSet.new(for %{"type" => "def_node", "name" => n} <- defs, do: n)
      {incl, mine} = Enum.split_with(out, &(not Enum.member?(defs, &1)))

      # an own method calling `super` reaches the included one, kept as __super_<name>
      # (only when an included module has one: otherwise super goes past the
      # module, to the class's superclass)
      inc_names = MapSet.new(for %{"type" => "def_node", "name" => n} = d <- out, not Enum.member?(defs, d), do: n)
      supering = MapSet.new(for %{"type" => "def_node", "name" => n} = d <- mine, calls_super?(d["body"]), MapSet.member?(inc_names, n), do: n)

      targets = for %{"type" => "def_node", "name" => n} = d <- mine, MapSet.member?(supering, n), into: %{}, do: {n, "__super_#{n}_#{RuBEAM.Fresh.id(d["line"])}"}
      versions = Enum.group_by(for(%{"type" => "def_node"} = d <- incl, do: d), & &1["name"])

      pool = hidden_versions(incl)

      {incl, {_, links}} =
        Enum.flat_map_reduce(incl, {MapSet.new(), %{}}, fn
          %{"type" => "def_node", "name" => n}, {seen, links} ->
            if MapSet.member?(seen, n) or (MapSet.member?(own, n) and not is_map_key(targets, n)) do
              {[], {seen, links}}
            else
              {ds, more} = chain_versions(versions[n], Map.get(targets, n, n), pool)
              {ds, {MapSet.put(seen, n), Map.merge(links, more)}}
            end

          d, acc ->
            {[d], acc}
        end)

      incl = apply_links(incl, links)

      mine = Enum.map(mine, fn
        %{"type" => "def_node", "name" => n} = d when is_map_key(targets, n) -> super_to_call(d, targets[n])
        d -> d
      end)

      out = incl ++ mine
      {out, Map.put(table, name, out)}
    end
  end

  defp defs_of(body), do: for(%{"type" => "def_node", "receiver" => nil} = d <- body, do: d)

  defp attr_names(body) do
    for %{"type" => "call_node", "receiver" => nil, "name" => k, "arguments" => %{"arguments" => args}} when k in ~w(attr_reader attr_writer attr_accessor) <- body,
        a <- args,
        n = a["unescaped"] || a["value"],
        is_binary(n),
        name <- if(k == "attr_reader", do: [n], else: if(k == "attr_writer", do: [n <> "="], else: [n, n <> "="])),
        do: name
  end

  defp mixins(nodes) do
    supers =
      for %{"type" => "class_node", "name" => n} = c when not is_map_key(c, "__module") <- nodes, reduce: %{} do
        acc -> Map.update(acc, n, {path_name(c["superclass"]), if(rooted?(c["superclass"]), do: [], else: tl(c["__lex"] || [n]))}, fn
          {nil, l} -> {path_name(c["superclass"]), if(rooted?(c["superclass"]), do: [], else: l)}
          known -> known
        end)
      end

    Process.put({__MODULE__, :supers}, supers)

    # module instance methods, tagged with the module's lexical scope (constants in
    # them resolve there, wherever they're copied to)
    table =
      for(%{"__module" => true, "__mixin" => defs, "name" => n} = m <- nodes, into: %{}, do: {n, Enum.map(defs, &Map.put_new(&1, "__lex", m["__lex"] || [n]))})
      |> Map.merge(
        # methods added to Enumerable / Comparable: `include Enumerable` copies them
        for %{"type" => "class_node", "__builtin_module" => bm, "body" => %{"body" => body}} <- nodes, bm != "Kernel", reduce: %{} do
          acc -> Map.update(acc, bm, defs_of(body), &(&1 ++ defs_of(body)))
        end
      )
    # which modules each module includes (for ancestors / is_a?): resolved
    # before the includes are expanded away
    minc =
      for {n, defs} <- table, into: %{} do
        {n, for(%{"type" => "__module_include", "mods" => mods, "__lex" => lex} <- defs, m <- mods,
                full = resolve_mixin(path_name(m), lex, table), do: full)}
      end

    trans = fn trans, m, seen ->
      if m in seen, do: [], else: [m | Enum.flat_map(Enum.reverse(Map.get(minc, m, [])), &trans.(trans, &1, [m | seen]))]
    end

    table = table |> module_prepends() |> expand_includes()
    hooks = included_hooks(nodes, table)
    nodes = prepends(nodes, table)
    {nodes, before} = take_singleton_prepends(nodes)

    Enum.map(nodes, fn
      # a module's `extend Other`: Other's (expanded) methods as `def self.x`
      %{"type" => "class_node", "__module" => true, "body" => %{"body" => body} = b} = c ->
        own_s = MapSet.new(for %{"type" => "def_node", "name" => n} <- body, do: n)

        {exts, body} = Enum.split_with(body, &match?(%{"type" => "__module_extend"}, &1))

        ext_defs =
          for %{"mods" => mods, "__lex" => lex} <- exts, m <- Enum.reverse(mods), full = resolve_mixin(path_name(m), lex, table),
              d <- Map.get(table, full, []), d["type"] == "def_node", do: d

        added = for d <- ext_defs, not MapSet.member?(own_s, d["name"]), do: %{d | "receiver" => %{"type" => "self_node", "line" => d["line"]}}

        # (its own `def self.eager_load!` calling super into Other's, or, under
        # `extend self`, into the module's own instance method)
        supers = ext_defs ++ if(c["__extend_self"], do: for(%{"type" => "def_node"} = d <- Map.get(table, c["name"], []), do: d), else: [])
        ext_names = MapSet.new(supers, & &1["name"])
        {own_super, body} = Enum.split_with(body, &(&1["type"] == "def_node" and MapSet.member?(ext_names, &1["name"]) and calls_super?(&1["body"])))
        super_names = MapSet.new(own_super, & &1["name"])
        body = body ++ (supers |> Enum.filter(&MapSet.member?(super_names, &1["name"])) |> singleton_supers(own_super))

        # `extend self`: its own methods come before those of the modules it extends
        selves =
          if c["__extend_self"],
            do: for(%{"type" => "def_node", "name" => n} = d <- Map.get(table, c["name"], []), do: {n, %{d | "receiver" => %{"type" => "self_node", "line" => d["line"]}}}),
            else: []

        selves = for {n, d} <- selves, not MapSet.member?(own_s, n), do: d
        self_names = MapSet.new(selves, & &1["name"])
        added = Enum.reject(added, &MapSet.member?(self_names, &1["name"])) ++ selves

        # (and the modules it includes, for its ancestors: its methods have them
        # copied in already)
        mod_includes = Map.get(minc, c["name"], []) |> Enum.reverse() |> Enum.flat_map(&trans.(trans, &1, [c["name"]])) |> Enum.uniq()

        # (what the module itself is_a?)
        extends =
          if(c["__extend_self"], do: [c["name"] | mod_includes], else: []) ++
            for %{"mods" => mods, "__lex" => lex} <- Enum.reverse(exts), m <- mods, full = resolve_mixin(path_name(m), lex, table) || builtin_mixin(path_name(m)), x <- trans.(trans, full, []), do: x

        Map.merge(%{c | "body" => %{b | "body" => body ++ added}}, %{"__includes" => mod_includes, "__extends" => Enum.uniq(extends)})

      %{"type" => "class_node", "body" => %{"body" => body} = b} = c when not is_map_key(c, "__module") ->
        # (one that a superclass has already, whose `included` has run again: see Lower.body_stmt_plain)
        body = Enum.reject(body, &is_map_key(&1, "__there"))
        # (its readers and writers too: they come before a module's method)
        own = MapSet.new(for(%{"type" => "def_node", "receiver" => nil, "name" => n} <- body, do: n) ++ attr_names(body))

        # an own method calling `super` into an included module's version of it:
        # that version is kept as __super_<name>, and the super calls go there
        # (and an alias of it ahead of the own method, whose super names it:
        # Request's `alias raw_request_method request_method`)
        supers =
          for %{"type" => "def_node", "receiver" => nil, "name" => n} = d <- body, calls_super?(d["body"]), into: MapSet.new(), do: n

        supers =
          for %{"type" => "def_node", "receiver" => nil} = d <- body, n <- pinned_supers(d["body"]), MapSet.member?(own, n), into: supers, do: n

        super_mods =
          for %{"type" => "call_node", "receiver" => nil, "name" => "include", "arguments" => %{"arguments" => mods}} = inc <- body,
              m <- Enum.reverse(mods),
              full = resolve_mixin(path_name(m), stmt_lex(inc, c), table),
              do: full

        super_copies = for full <- super_mods, d <- table[full], MapSet.member?(supers, d["name"]), do: d

        # (several modules' versions: each one's super reaches the one before)
        pool = for full <- super_mods, {n, d} <- hidden_versions(table[full]), into: %{}, do: {n, d}

        {super_copies, links} =
          super_copies
          |> Enum.group_by(& &1["name"])
          |> Enum.map_reduce(%{}, fn {n, ds}, links ->
            {ds, more} = chain_versions(ds, "__super_" <> n, pool)
            {{n, ds}, Map.merge(links, more)}
          end)

        super_copies = Map.new(super_copies)

        body =
          Enum.map(body, fn
            %{"type" => "def_node", "receiver" => nil, "name" => n} = d ->
              d = %{d | "body" => rewrite_pinned_super(d["body"], super_copies, forwarded_args(d["parameters"]))}
              if is_map_key(super_copies, n), do: super_to_call(d, "__super_" <> n), else: d

            st -> st
          end) ++ Enum.concat(Map.values(super_copies))

        included =
          for %{"type" => "call_node", "receiver" => nil, "name" => "include", "arguments" => %{"arguments" => mods}} = inc <- body,
              m <- mods,
              full <- Enum.uniq(Enum.filter([builtin_mixin(path_name(m)), resolve_mixin(path_name(m), stmt_lex(inc, c), table)], & &1)),
              do: full

        body =
          Enum.flat_map(body, fn
            %{"type" => "call_node", "receiver" => nil, "name" => "include", "arguments" => %{"arguments" => mods}} = inc ->
              {known, rest} =
                Enum.split_with(mods, fn m -> resolve_mixin(path_name(m), stmt_lex(inc, c), table) != nil end)

              # Enumerable / Comparable with added methods: copied, and still included
              rest = rest ++ Enum.filter(known, &builtin_mixin(path_name(&1)))

              copied =
                Enum.flat_map(Enum.reverse(known), fn m ->
                  table[resolve_mixin(path_name(m), stmt_lex(inc, c), table)]
                  |> Enum.reject(&MapSet.member?(own, &1["name"]))
                  |> Enum.map(&Map.put(&1, "__copied", true))
                end)

              if rest == [], do: copied, else: copied ++ [put_in(inc, ["arguments", "arguments"], rest)]

            st ->
              [st]
          end)

        # (a module that's made or found as the program runs: `include Snake.new(key_type: :string)`)
        {later, body} = Enum.split_with(body, &(match?(%{"type" => "call_node", "receiver" => nil, "name" => "include"}, &1) and not Enum.any?(&1["arguments"]["arguments"], fn m -> builtin_mixin(path_name(m)) end)))
        c = if later == [], do: c, else: Map.put(c, "__later", Enum.map(later, &module_stmt(&1, stmt_lex(&1, c))))

        body = body |> chain_copied_supers() |> apply_links(links) |> comparable_eq()

        # class methods from `extend M` in the class body and from included
        # modules' `def self.included(base) = base.extend(ClassMethods)` hooks
        extended =
          (for %{"type" => "call_node", "receiver" => nil, "name" => "extend", "arguments" => %{"arguments" => mods}} = ext <- body,
               m <- Enum.reverse(mods), full = resolve_mixin(path_name(m), stmt_lex(ext, c), table) || builtin_mixin(path_name(m)), do: full) ++
            # (extending an object runs `extended`, not `included`)
            if(c["__hidden"], do: [], else: Enum.flat_map(included, &Map.get(hooks, &1, [])))

        ext_defs = for x <- Enum.uniq(extended), d <- Map.get(table, x, []), d["type"] == "def_node", do: d
        ext_names = MapSet.new(ext_defs, & &1["name"])

        # own `def self.x` calling super into an extended module's x: chained
        # after it, like a later module's (as with include)
        {own_super, body} =
          Enum.split_with(body, fn
            %{"type" => "def_node", "receiver" => %{"type" => "self_node"}, "name" => n} = d ->
              MapSet.member?(ext_names, n) and calls_super?(d["body"])

            _ ->
              false
          end)

        own_s = MapSet.new(for %{"type" => "def_node", "receiver" => %{"type" => "self_node"}, "name" => n} <- body, do: n)

        class_methods = ext_defs |> Enum.reject(&MapSet.member?(own_s, &1["name"])) |> singleton_supers(own_super)

        body =
          Enum.reject(body, &match?(%{"type" => "call_node", "receiver" => nil, "name" => "extend"}, &1)) ++ class_methods

        all_included = included |> Enum.reverse() |> Enum.flat_map(&trans.(trans, &1, [])) |> Enum.uniq()
        # (the last extended comes first, as in the class's singleton's ancestors)
        extends = extended |> Enum.uniq() |> Enum.reverse() |> Enum.flat_map(&trans.(trans, &1, [])) |> Enum.uniq()
        Map.merge(c, %{"body" => %{b | "body" => body}, "__includes" => all_included, "__extends" => extends})

      other ->
        other
    end)
    |> singleton_prepends(before, table)
    |> Enum.flat_map(&[&1 |> takes() |> Map.drop(["__mixin", "__later"]) | &1["__later"] || []])
  end

  # `class << self; prepend M; end`, as `prepend` does it for instances: M's
  # methods are the class's (or module's) own, and the ones it had stay under a
  # name of their own, for M's `super`. A method it only inherits isn't there:
  # `super` goes to the superclass as from any class method.
  defp take_singleton_prepends(nodes) do
    Enum.map_reduce(nodes, %{}, fn
      %{"type" => "class_node", "name" => name, "body" => %{"body" => body} = b} = c, acc ->
        case Enum.split_with(body, &match?(%{"type" => "__singleton_prepend"}, &1)) do
          {[], _} -> {c, acc}
          {found, body} -> {%{c | "body" => %{b | "body" => body}}, Map.update(acc, name, found, &(&1 ++ found))}
        end

      n, acc ->
        {n, acc}
    end)
  end

  defp singleton_prepends(nodes, before, _table) when before == %{}, do: nodes

  defp singleton_prepends(nodes, before, table) do
    Enum.map(nodes, fn
      %{"type" => "class_node", "name" => name, "body" => %{"body" => body} = b} = c when is_map_key(before, name) ->
        fulls =
          for %{"mods" => mods, "__lex" => lex} <- before[name], m <- Enum.reverse(mods), full = resolve_mixin(path_name(m), lex, table), full != nil, uniq: true, do: full

        body = fulls |> Enum.with_index(above(name, before)) |> Enum.reduce(body, fn {full, i}, body -> prepend_singleton(body, table[full], "__prepended#{i}_") end)
        c |> Map.put("body", %{b | "body" => body}) |> Map.update("__extends", fulls, &Enum.uniq(fulls ++ &1))

      n ->
        n
    end)
  end

  defp prepend_singleton(body, defs, prefix) do
    defs = for %{"type" => "def_node", "receiver" => nil} = d <- defs, do: d
    names = MapSet.new(defs, & &1["name"])
    own? = &match?(%{"type" => "def_node", "receiver" => %{"type" => "self_node"}}, &1)
    own = for d <- body, own?.(d), MapSet.member?(names, d["name"]), into: MapSet.new(), do: d["name"]

    body =
      Enum.map(body, fn d ->
        if own?.(d) and MapSet.member?(own, d["name"]), do: %{d | "name" => prefix <> d["name"], "body" => pin_super(d["body"], d["name"])}, else: d
      end)

    body ++
      Enum.map(defs, fn %{"name" => n} = d ->
        d = %{d | "receiver" => %{"type" => "self_node", "line" => d["line"]}}
        if MapSet.member?(own, n), do: %{d | "body" => rewrite_super(d["body"], prefix <> n, forwarded_args(d["parameters"]))}, else: d
      end)
  end

  # singleton methods: those of extended modules, with a class's or module's own
  # versions, whose supers reach them
  defp singleton_supers(ext_defs, own) do
    (Enum.map(ext_defs, &Map.put(&1, "__copied", true)) ++ Enum.map(own, &Map.merge(&1, %{"receiver" => nil, "__copied" => true, "__own" => true})))
    |> chain_copied_supers()
    |> Enum.map(fn d ->
      d = %{d | "receiver" => %{"type" => "self_node", "line" => d["line"]}}
      if d["__own"], do: Map.drop(d, ["__own", "__copied"]), else: d
    end)
  end

  defp defines?(%{"type" => t}) when t in ["def_node", "class_node", "module_node", "singleton_class_node"], do: true
  defp defines?(%{} = n), do: n |> Map.values() |> Enum.any?(&defines?/1)
  defp defines?(l) when is_list(l), do: Enum.any?(l, &defines?/1)
  defp defines?(_), do: false

  # core modules: nothing to copy (the class defines the methods), but is_a? sees them
  defp module_stmt(st, lex), do: %{"type" => "__module_stmt", "stmt" => own_consts(st, lex), "__lex" => lex, "__clex" => st["__clex"], "line" => st["line"]}

  # A constant set within a body's statement (`if …; VARY = "vary"; end`) is the class's
  defp own_consts(st, []), do: st

  defp own_consts(%{"type" => "constant_write_node", "name" => c} = cw, [full | _] = lex) do
    cw = %{cw | "value" => own_consts(cw["value"], lex)}
    if String.contains?(c, "::"), do: cw, else: Map.merge(cw, %{"name" => full <> "::" <> c, "__lex" => lex})
  end

  defp own_consts(%{"type" => t} = n, _lex) when t in ["def_node", "class_node", "module_node", "singleton_class_node"], do: n
  defp own_consts(%{"type" => _} = n, lex), do: Map.new(n, fn {k, v} -> {k, own_consts(v, lex)} end)
  defp own_consts(l, lex) when is_list(l), do: Enum.map(l, &own_consts(&1, lex))
  defp own_consts(x, _lex), do: x

  # Comparable#== goes by `<=>`
  defp comparable_eq(body) do
    includes? =
      Enum.any?(body, fn
        %{"type" => "call_node", "receiver" => nil, "name" => "include", "arguments" => %{"arguments" => ms}} -> Enum.any?(ms, &(path_name(&1) == "Comparable"))
        _ -> false
      end)

    defines? = fn m -> Enum.any?(body, &match?(%{"type" => "def_node", "receiver" => nil, "name" => ^m}, &1)) end

    if includes? and defines?.("<=>") and not defines?.("==") do
      src = "def ==(other)\n  return true if equal?(other)\n  r = (self <=> other)\n  r ? r == 0 : false\nend"
      [d] = RuBEAM.Parser.parse_string!(src, "(Comparable)")["statements"]["body"]
      body ++ [d]
    else
      body
    end
  end

  defp builtin_mixin(name) when name in ["Enumerable", "Comparable"], do: name
  defp builtin_mixin(_), do: nil

  # `def self.included(base); base.extend(ClassMethods); end` -> %{module => [extended modules]}
  defp included_hooks(nodes, table) do
    for %{"__module" => true, "name" => n, "body" => %{"body" => body}} = m <- nodes,
        %{"type" => "def_node", "name" => "included", "receiver" => %{"type" => "self_node"}} = d <- body,
        [param | _] <- [hook_params(d)],
        %{"type" => "call_node", "name" => "extend", "receiver" => %{"type" => "local_variable_read_node", "name" => ^param},
          "arguments" => %{"arguments" => mods}} <- body_list(d["body"]),
        x <- mods,
        full = resolve_mixin(path_name(x), m["__lex"] || [n], table),
        reduce: %{} do
      acc -> Map.update(acc, n, [full], &(&1 ++ [full]))
    end
  end

  defp hook_params(%{"parameters" => %{"requireds" => [%{"name" => p} | _]}}), do: [p]
  defp hook_params(_), do: []

  defp resolve_mixin(name, lex, table, seen \\ [])
  defp resolve_mixin(nil, _, _, _), do: nil

  defp resolve_mixin(name, lex, table, seen) do
    names = Process.get({__MODULE__, :module_names}, %{})

    in_scope = fn scopes ->
      Enum.find_value(scopes, fn scope ->
        full = if scope, do: scope <> "::" <> name, else: name

        cond do
          is_map_key(table, full) -> full
          full in seen -> nil
          # (another name of one: `ClientMiddleware = ServerMiddleware`)
          other = names[full] -> resolve_mixin(elem(other, 0), elem(other, 1), table, [full | seen])
          true -> nil
        end
      end)
    end

    # then what the class inherits, then the top level
    in_scope.(lex) || in_scope.(Enum.flat_map(Enum.take(lex, 1), &superclasses(&1, []))) || in_scope.([nil])
  end

  @doc "The class that `O::A` names where `O = Outer` (a module's other name), or nil"
  def renamed(path, lex, known?, n \\ 8)
  def renamed(_, _, _, 0), do: nil

  def renamed(path, lex, known?, n) do
    names = Process.get({__MODULE__, :module_names}, %{})
    parts = String.split(path, "::")

    Enum.find_value((length(parts) - 1)..1//-1, fn i ->
      {first, rest} = Enum.split(parts, i)
      first = Enum.join(first, "::")

      with {to, to_lex} <- Enum.find_value(lex ++ [nil], &names[if(&1, do: &1 <> "::" <> first, else: first)]) do
        full = Enum.join([to | rest], "::")
        Enum.find(Enum.map(to_lex, &(&1 <> "::" <> full)) ++ [full], known?) || renamed(full, to_lex, known?, n - 1)
      end
    end)
  end

  defp superclasses(c, seen) do
    supers = Process.get({__MODULE__, :supers}, %{})

    with {path, lex} when path != nil <- supers[c],
         up when up != nil <- Enum.find(Enum.map(lex, &(&1 <> "::" <> path)) ++ [path], &is_map_key(supers, &1)),
         false <- up in seen do
      [up | superclasses(up, [c | seen])]
    else
      _ -> []
    end
  end

  # a statement spliced in from a concern's `included` block resolves names
  # where it was written first (its "__clex"), then in the class
  defp stmt_lex(st, c), do: (st["__clex"] || []) ++ (c["__lex"] || [])

  # `class << X` outside X (mime-types), when X is a class: a reopening of it, not a module's
  defp own_class_methods(nodes) do
    classes = for %{"type" => "class_node", "name" => n} = c when not is_map_key(c, "__module") <- nodes, into: MapSet.new(), do: n

    Enum.map(nodes, fn
      %{"__sclass" => true, "name" => n} = c -> c |> Map.delete("__sclass") |> Map.drop(if(n in classes, do: ["__module"], else: []))
      c -> c
    end)
  end

  # (what a module's methods take, for `instance_method(:x).super_method.parameters`:
  # the methods themselves are compiled in the classes that include it)
  defp takes(%{"__module" => true, "__mixin" => [_ | _] = defs} = m),
    do: Map.put(m, "__takes", for(%{"type" => "def_node", "name" => n} = d <- defs, do: %{"type" => "def_node", "name" => n, "parameters" => d["parameters"]}))

  defp takes(n), do: n

  # A namespace can be reopened to add members (each file of a gem opens
  # `module Text`); redefining a module function is still an error.
  defp merge_modules(nodes) do
    {out, _} =
      Enum.reduce(nodes, {[], %{}}, fn
        %{"__module" => true, "name" => name} = m, {out, seen} ->
          case seen do
            %{^name => idx} ->
              prev = Enum.at(out, idx)
              # a RuBEAM patch may replace a gem's method
              # (unless the patch keeps it under another name: `alias_method :__rails_x, :x`)
              patched = fn defs ->
                kept = for d <- defs, {_, o} <- [alias_names(d)], do: o
                MapSet.new(for(%{"__patch" => true, "name" => n} <- defs, do: n)) |> MapSet.difference(MapSet.new(kept))
              end
              keep = fn defs, p -> Enum.reject(defs, &(is_map(&1) and &1["type"] in ["def_node", nil] and MapSet.member?(p, &1["name"]) and &1["__patch"] != true)) end
              new = m["body"]["body"]
              new_mixin = Map.get(m, "__mixin", [])
              p_funcs = patched.(new)
              p_mixin = patched.(new_mixin)
              old = keep.(prev["body"]["body"], p_funcs)
              old_mixin = keep.(Map.get(prev, "__mixin", []), p_mixin)
              merged = put_in(prev, ["body", "body"], old ++ new)
              merged = Map.put(merged, "__mixin", old_mixin ++ new_mixin)
              # (a method's last definition says whether it's public)
              [was_public, was_private, public, private] = for n <- [prev, m], k <- ["__public_methods", "__private_methods"], do: n[k] || []
              merged = Map.merge(merged, %{"__public_methods" => (was_public -- private) ++ (public -- was_public), "__private_methods" => (was_private -- public) ++ (private -- was_private)})
              {List.replace_at(out, idx, merged), seen}

            _ ->
              {out ++ [m], Map.put(seen, name, length(out))}
          end

        other, {out, seen} ->
          {out ++ [other], seen}
      end)

    out
  end

  defp top(%{"type" => "module_node"} = m, lex), do: module(m, lex)

  # `class << Diff::LCS` / `class << self`: singleton methods of that namespace
  defp top(%{"type" => "singleton_class_node", "expression" => e} = sc, lex) do
    name = if e["type"] == "self_node", do: hd(lex), else: qualify_path(path_name(e), lex)

    if name do
      {defs, consts} = sclass_parts(sc, [name | lex])

      [%{
         "type" => "class_node",
         "name" => name,
         "line" => sc["line"],
         "superclass" => nil,
         "__module" => true,
         "__sclass" => true,
         "__lex" => [name | lex],
         "body" => %{"type" => "statements_node", "body" => defs, "line" => sc["line"]}
       } | consts]
    else
      left_out("class << expression", sc, [])
    end
  end

  # Static guards: `module Diff; end unless defined? Diff` (namespaces are
  # idempotent), and `unless 0.respond_to?(:positive?)` backports (RuBEAM's
  # builtins are current) are resolved at compile time.
  # `unless Socket.const_defined?(:AF_INET6) … end` at the top level: decided now
  defp top(%{"type" => t, "predicate" => %{"type" => "call_node", "name" => pm} = p} = n, lex)
       when t in ["if_node", "unless_node"] and pm in ["const_defined?", "method_defined?", "public_method_defined?"] do
    case static_defined(p) do
      nil -> [n]
      v ->
        branch = if (t == "if_node") == v, do: body_list(n["statements"]), else: else_stmts(n)
        Enum.flat_map(branch, &top(&1, lex))
    end
  end

  # `if !defined?(Foo)`
  defp top(%{"type" => t, "predicate" => %{"type" => "call_node", "name" => "!", "receiver" => %{"type" => "defined_node"} = p}} = n, lex) when t in ["if_node", "unless_node"],
    do: top(%{n | "type" => if(t == "if_node", do: "unless_node", else: "if_node"), "predicate" => p}, lex)

  # `puts x if defined?(Foo)` is asked when it runs. Definitions are there from the
  # start, so which ones is decided now, as in a class body (static_branches);
  # `unless` keeps its own when the program defines the constant: maybe right there
  defp top(%{"type" => t, "predicate" => %{"type" => "defined_node"} = p} = n, lex) when t in ["if_node", "unless_node"] do
    own = body_list(n["statements"])
    others = else_stmts(n)

    if Enum.any?(own ++ others, &(definition?(&1) or &1["type"] in ["class_node", "module_node", "constant_write_node", "if_node", "unless_node"])) do
      own? =
        case static_defined(p) do
          true -> t == "if_node" or not core_test?(p)
          _ -> t == "unless_node"
        end

      Enum.flat_map(if(own?, do: own, else: others), &top(&1, lex))
    else
      [n]
    end
  end

  defp top(%{"type" => "unless_node", "predicate" => %{"type" => "call_node", "name" => "respond_to?"}}, _lex), do: []

  defp top(%{"type" => "class_node"} = c, lex) do
    # `class Mutable < self` in a class body: the enclosing class
    c =
      case {c["superclass"], lex} do
        {%{"type" => "self_node"} = sn, [outer | _]} -> %{c | "superclass" => %{"type" => "constant_read_node", "name" => outer, "line" => sn["line"]}}
        _ -> c
      end

    full = qualify(path_name(c["constant_path"]) || c["name"], if(rooted?(c["constant_path"]), do: [], else: lex))
    {inner, body} = split_body(c["body"], [full | lex])
    # where the definition runs: from here on the class is among its
    # superclass's subclasses (see Class#subclasses)
    mark = %{"type" => "__class_mark", "name" => full, "line" => c["line"]}
    [Map.merge(c, %{"name" => full, "__lex" => [full | lex], "body" => body}), mark | inner]
  end

  # `Rack::VERSION = "1"` at top level: a constant of that namespace
  defp top(%{"type" => "constant_path_write_node", "target" => target, "value" => v} = w, lex) do
    case path_name(target) do
      nil -> [w]
      name -> [%{"type" => "constant_write_node", "name" => qualify(String.trim_leading(name, "::"), lex), "value" => v, "line" => w["line"], "__lex" => lex}]
    end
  end

  defp top(stmt, _lex), do: [stmt]

  # the public instance methods a module body defines (for
  # `M.public_instance_methods(false)`): `private`/`protected` with no
  # arguments hide the defs after them, `private :x` / `private def x` just x
  defp public_defs(stmts) do
    {names, hidden, _} =
      Enum.reduce(stmts, {[], MapSet.new(), true}, fn
        # (`private def x` and `public def x`, which Lower.mark_private made marked methods. The last of a name tells)
        %{"type" => "def_node", "receiver" => nil, "name" => n} = d, {acc, hid, pub} ->
          if (pub or is_map_key(d, "__public")) and not is_map_key(d, "__private"),
            do: {[n | acc], MapSet.delete(hid, n), pub},
            else: {List.delete(Enum.uniq(acc), n), hid, pub}

        # (`alias left_joins left_outer_joins`: a method of its own)
        %{"type" => t} = al, {acc, hid, pub} when t in ["alias_method_node", "alias_node"] ->
          {new, _} = alias_names(al)
          {if(pub, do: [new | acc], else: acc), hid, pub}

        %{"type" => "call_node", "receiver" => nil, "name" => "alias_method", "arguments" => %{"arguments" => [_, _]}} = al, {acc, hid, pub} ->
          {new, _} = alias_names(al)
          {if(pub, do: [new | acc], else: acc), hid, pub}

        %{"type" => "call_node", "receiver" => nil, "name" => v, "arguments" => args}, {acc, hid, pub} when v in ["private", "protected", "public"] ->
          case (args && args["arguments"]) || [] do
            [] -> {acc, hid, v == "public"}
            as ->
              names = for a <- as, n = a["unescaped"] || a["name"], is_binary(n), do: n
              acc = if v == "public", do: names ++ acc, else: acc
              hid = if v == "public", do: MapSet.difference(hid, MapSet.new(names)), else: MapSet.union(hid, MapSet.new(names))
              {acc, hid, pub}
          end

        _, st -> st
      end)

    names |> Enum.reverse() |> Enum.reject(&(MapSet.member?(hidden, &1) or String.starts_with?(&1, "__"))) |> Enum.uniq()
  end

  defp module(m, lex) do
    full = qualify(path_name(m["constant_path"]) || m["name"], if(rooted?(m["constant_path"]), do: [], else: lex))
    lex = [full | lex]
    stmts = m["body"] |> body_list() |> static_branches() |> locals_to_consts()

    # `extend self`: its instance methods, which mixins/1 also makes its singleton
    # methods once what it includes (and `super` into that) is resolved
    extends_self? = MapSet.member?(Process.get({__MODULE__, :function_modules}, MapSet.new()), full)

    module_wide? =
      not extends_self? and
        Enum.any?(stmts, fn
          %{"type" => "call_node", "receiver" => nil, "name" => "module_function", "arguments" => nil} -> true
          _ -> false
        end)

    # `module_function :a, :b`: just those
    named_functions =
      for %{"type" => "call_node", "receiver" => nil, "name" => "module_function", "arguments" => %{"arguments" => args}} <- stmts,
          %{"type" => t} = a <- args,
          t in ["symbol_node", "string_node"],
          into: MapSet.new(),
          do: a["unescaped"] || a["value"]

    function? = fn name -> module_wide? or MapSet.member?(named_functions, name) end

    # value constants this body builds (`BUGGY = STANDARD.dup`)
    own_consts = for %{"type" => "constant_write_node", "name" => c} <- stmts, into: MapSet.new(), do: c

    {defs, hoisted} =
      Enum.reduce(stmts, {[], []}, fn st, {defs, hoisted} ->
        case st do
          %{"type" => "def_node", "receiver" => nil} = d ->
            # (module_function's copy is public, whatever the method is)
            fun = %{d | "receiver" => %{"type" => "self_node", "line" => d["line"]}} |> Map.delete("__private")
            mixin = Map.put(d, "__mixin", true)

            cond do
              module_wide? -> {[fun | defs], hoisted}
              # (`module_function :x` copies: classes including the module have it too)
              function?.(d["name"]) -> {[fun, mixin | defs], hoisted}
              true -> {[mixin | defs], hoisted}
            end

          %{"type" => "def_node", "receiver" => %{"type" => "self_node"}} = d ->
            {[d | defs], hoisted}

          # a `require` hoisted out by the loader leaves nil behind
          %{"type" => "nil_node"} ->
            {defs, hoisted}

          # visibility doesn't matter here; `private_class_method def self.x …` keeps its def
          # `extend self`: module functions (function_mode?)
          %{"type" => "call_node", "receiver" => nil, "name" => "extend", "arguments" => %{"arguments" => [%{"type" => "self_node"}]}} ->
            {defs, hoisted}

          # (one spliced from an included hook, `base.extend ClassMethods`, is
          # looked up where it was written first, as in a class body)
          %{"type" => "call_node", "receiver" => nil, "name" => "extend", "arguments" => %{"arguments" => [_ | _] = mods}} = ext ->
            {[%{"type" => "__module_extend", "mods" => mods, "__lex" => (ext["__clex"] || []) ++ lex} | defs], hoisted}

          %{"type" => "call_node", "receiver" => nil, "name" => n} = vis
          when n in ~w(extend module_function private public private_constant deprecate_constant protected private_class_method public_class_method ruby2_keywords) ->
            args = (vis["arguments"] && vis["arguments"]["arguments"]) || []

            # (`private def x`: as a def of its own)
            added =
              Enum.flat_map(args, fn
                %{"type" => "def_node", "receiver" => nil} = d ->
                  fun = %{d | "receiver" => %{"type" => "self_node", "line" => d["line"]}} |> Map.delete("__private")

                  cond do
                    module_wide? -> [fun]
                    n == "module_function" -> [fun, Map.put(d, "__mixin", true)]
                    true -> [Map.put(d, "__mixin", true)]
                  end

                %{"type" => "def_node"} = d -> [d]
                _ -> []
              end)

            {Enum.reverse(added) ++ defs, hoisted}

          # (an instance method's alias goes with the mixin's methods: resolved
          # once the module's reopenings are merged, final_aliases)
          %{"type" => "call_node", "receiver" => nil, "name" => n} = al when n in ["alias_method"] ->
            {[if(module_wide?, do: al, else: Map.put(al, "__mixin", true)) | defs], hoisted}

          # attr_reader & co. in a mixin: instance methods for the including class
          %{"type" => "call_node", "receiver" => nil, "name" => k, "arguments" => %{"arguments" => names}} = at
          when k in ~w(attr_accessor attr_reader attr_writer) ->
            generated = attr_defs(k, names, at["line"], nil) |> Enum.map(&if(at["__private"], do: Map.put(&1, "__private", at["__private"]), else: &1))

            generated =
              if module_wide?,
                do: Enum.map(generated, &%{&1 | "receiver" => %{"type" => "self_node", "line" => at["line"]}}),
                else: Enum.map(generated, &Map.put(&1, "__mixin", true))

            {Enum.reverse(generated) ++ defs, hoisted}

          %{"type" => t} = al when t in ["alias_method_node", "alias_node"] ->
            {[if(module_wide?, do: al, else: Map.put(al, "__mixin", true)) | defs], hoisted}

          %{"type" => "singleton_class_node", "expression" => %{"type" => "self_node"}} = sc ->
            {sdefs, consts} = sclass_parts(sc, lex)

            sdefs =
              Enum.map(sdefs, fn
                %{"type" => "call_node", "name" => "extend", "arguments" => %{"arguments" => mods}} -> %{"type" => "__module_extend", "mods" => mods, "__lex" => lex}
                d -> d
              end)

            {Enum.reverse(sdefs) ++ defs, hoisted ++ consts}

          %{"type" => "singleton_class_node"} = sc ->
            {defs, hoisted ++ top(sc, lex)}

          %{"type" => t, "statements" => st} = cond_node when t in ["if_node", "unless_node"] and st != nil ->
            cond do
              Enum.all?(body_list(st), &declaration?/1) -> {defs, hoisted}
              # load-time logic around constants or calls (not defs)
              not Enum.any?(body_list(st), &(&1["type"] in ["def_node", "class_node", "module_node"])) ->
                {defs, hoisted ++ [module_stmt(cond_node, lex)]}
              true -> left_out("module body #{t}", cond_node, {defs, hoisted})
            end

          # Constants may be built while their module body runs (like ivars in
          # initialize): `BUGGY = STANDARD.dup; BUGGY[0] = …` rebinds BUGGY.
          %{"type" => "call_node", "receiver" => %{"type" => "constant_read_node", "name" => c}, "name" => op} = call ->
            # (on a class or module, `XmlBase.cache = true` is a call)
            # (any other call on it without a block may change it too: `Set#merge`
            # in `BOOLEAN_ATTRIBUTES.merge(BOOLEAN_ATTRIBUTES.map(&:to_sym))`;
            # const_mutate writes it back only when it changed)
            plain_args? = call["block"] == nil and not Enum.any?((call["arguments"] || %{})["arguments"] || [], &(&1["type"] in ["keyword_hash_node", "block_argument_node", "splat_node"]))

            if (String.ends_with?(op, ["=", "!"]) or op in ~w(<< push concat delete) or plain_args?) and MapSet.member?(own_consts, c),
              do: {defs, hoisted ++ [Map.merge(call, %{"type" => "__const_mutate", "const" => full <> "::" <> c, "__lex" => lex})]},
              else: {defs, hoisted ++ [module_stmt(call, lex)]}

          # `Helper.fill(self)` and other calls on an explicit receiver run when the
          # module body runs, in order (load time)
          %{"type" => "call_node", "receiver" => r} = call when r != nil ->
            {defs, hoisted ++ [module_stmt(call, lex)]}

          %{"type" => "constant_write_node"} = cw ->
            {defs, hoisted ++ [Map.merge(cw, %{"name" => full <> "::" <> cw["name"], "__lex" => lex})]}

          %{"type" => t} = inner when t in ["module_node", "class_node"] ->
            {defs, hoisted ++ top(inner, lex)}

          # `extend Other` (not self) in a module: Other's methods become this
          # module's singleton methods (resolved in mixins/1)
          %{"type" => "call_node", "receiver" => nil, "name" => "extend", "arguments" => %{"arguments" => mods}}
          when mods != [] and not is_map_key(hd(mods), "__self") and :erlang.map_get("type", hd(mods)) != "self_node" ->
            {[%{"type" => "__module_extend", "mods" => mods, "__lex" => lex} | defs], hoisted}

          # `include Other` in a module: Other's methods become this module's
          # (resolved with the mixin table, see expand_includes)
          %{"type" => "call_node", "receiver" => nil, "name" => "include", "arguments" => %{"arguments" => mods}} ->
            {[%{"type" => "__module_include", "mods" => mods, "__lex" => lex, "__mixin" => true} | defs], hoisted}

          %{"type" => "call_node", "receiver" => nil, "name" => "prepend", "arguments" => %{"arguments" => [_ | _] = mods}} = st ->
            if Enum.all?(mods, &path_name/1),
              do: {[%{"type" => "__module_prepend", "mods" => mods, "__lex" => lex, "__mixin" => true} | defs], hoisted},
              else: left_out("prepend of a module that isn't a constant, in a module", st, {defs, hoisted})

          # `begin … rescue … end` around state (ActiveStorage tries a digest): run
          # when the body runs; with definitions inside it's refused below
          %{"type" => "begin_node"} = st ->
            if defines?(st),
              do: left_out("a definition in begin … end in a module body", st, {defs, hoisted}),
              else: {defs, hoisted ++ [module_stmt(st, lex)]}

          # module-level state, set when the body runs: `@x = …`, `@@x = …`
          %{"type" => t} = st
          when t in ~w(instance_variable_write_node instance_variable_or_write_node instance_variable_operator_write_node __cvar_set __tvar_set
                      or_node and_node parentheses_node) ->
            {defs, hoisted ++ [module_stmt(st, lex)]}

          # a module-level DSL call (`register(:integer, Integer)`): run at load
          # time with self = the module (a require that's still here is of a file
          # that's loaded, or found when it runs)
          %{"type" => "call_node", "receiver" => nil, "name" => n} = call when n not in @class_declarations or n in ["require", "require_relative"] ->
            {defs, hoisted ++ [module_stmt(call, lex)]}

          other ->
            left_out("module body statement #{other["type"]} #{other["name"]}", other, {defs, hoisted})
        end
      end)

    all = aliases(Enum.reverse(defs), false)
    {mixin, funcs} = Enum.split_with(all, &(&1["__mixin"] == true))

    # (an alias waiting for the module's reopenings counts by its new name)
    names = mixin |> Enum.map(fn m -> if(an = alias_names(m), do: elem(an, 0), else: m["name"]) end) |> Enum.filter(&is_binary/1)
    public = public_defs(stmts) |> Enum.filter(&(&1 in names))

    mod = %{
      "type" => "class_node",
      "name" => full,
      "line" => m["line"],
      "superclass" => nil,
      "__module" => true,
      "__extend_self" => extends_self?,
      "__lex" => lex,
      "__mixin" => Enum.map(mixin, &Map.delete(&1, "__mixin")),
      "__public_methods" => public,
      "__private_methods" => Enum.uniq(names) -- public,
      "body" => %{"type" => "statements_node", "body" => funcs, "line" => m["line"]}
    }

    [mod | hoisted]
  end

  # Class bodies may contain constants and nested classes/modules: hoist them.
  defp split_body(nil, _lex), do: {[], nil}



  defp split_body(body, lex) do
    full = hd(lex)
    stmts = body |> body_list() |> static_branches() |> locals_to_consts() |> Enum.map(&own_singleton(&1, full))

    # the class's own singleton methods: a constant's value calling one
    # (`SEPS = separator_regexps(".")`) calls it on the class
    smeths =
      MapSet.new(
        ["new"] ++ for(%{"type" => "def_node", "receiver" => %{"type" => "self_node"}, "name" => n} <- stmts, do: n) ++
          for(%{"type" => "singleton_class_node", "expression" => %{"type" => "self_node"}, "body" => %{"body" => b}} <- stmts,
              %{"type" => "def_node", "name" => n} <- b, do: n)
      )

    # (__own: private ones too, `DEFAULT = new(…)` after `private_class_method :new`)
    self_ref = fn l -> %{"type" => "constant_read_node", "name" => full, "line" => l, "__own" => true} end

    {inner, keep} =
      Enum.reduce(stmts, {[], []}, fn
        %{"type" => "constant_write_node"} = cw, {inner, keep} ->
          cw = %{cw | "value" => on_class(cw["value"], smeths, self_ref)}
          {inner ++ [Map.merge(cw, %{"name" => full <> "::" <> cw["name"], "__lex" => lex})], keep}

        %{"type" => t} = n, {inner, keep} when t in ["module_node", "class_node"] ->
          {inner ++ top(n, lex), keep}

        %{"type" => "singleton_class_node", "expression" => %{"type" => "self_node"}} = sc, {inner, keep} ->
          {defs, consts} = sclass_parts(sc, lex)
          {inner ++ consts, keep ++ defs}

        %{"type" => t, "statements" => st} = n, {inner, keep} when t in ["if_node", "unless_node"] and st != nil ->
          stmts = body_list(st)

          cond do
            Enum.all?(stmts, &declaration?/1) -> {inner, keep}
            # load-time logic (no definitions): runs once with self = the class
            not Enum.any?(stmts, &(&1["type"] in ["def_node", "class_node", "module_node"])) -> {inner ++ [module_stmt(n, lex)], keep}
            n["subsequent"] == nil and n["else_clause"] == nil ->
              # (what isn't a definition runs under the condition; methods ask for it: Compiler.Conditional)
              {defs, runs} = Enum.split_with(stmts, &(&1["type"] in ["def_node", "alias_method_node", "alias_node", "singleton_class_node"] or declaration?(&1)))
              {consts, runs} = Enum.split_with(runs, &(&1["type"] in ["class_node", "module_node"]))
              {more, kept} = if consts == [], do: {[], defs}, else: (fn {i, k} -> {i, k["body"]} end).(split_body(%{st | "body" => consts ++ defs}, lex))
              run = if runs == [], do: [], else: [module_stmt(%{n | "statements" => %{st | "body" => runs}}, lex)]
              {inner ++ more ++ run, keep ++ kept}

            merged = either_way(n, stmts) ->
              {more, kept} = split_body(%{st | "body" => merged}, lex)
              {inner ++ more, keep ++ kept["body"]}

            true ->
              left_out("a definition in one branch of an if, with another in its else, in a class body", n, {inner, keep})
          end

        # load-time statements of the class body, run with self = the class:
        # class-level ivars (`@priority = [...]`) and calls on a receiver
        # (`self.ip_filter = lambda { ... }`)
        %{"type" => t} = st, {inner, keep}
        when t in ~w(instance_variable_write_node instance_variable_or_write_node instance_variable_operator_write_node __cvar_set __tvar_set
                         or_node and_node parentheses_node) ->
          {inner ++ [module_stmt(st, lex)], keep}

        %{"type" => "call_node", "receiver" => r} = st, {inner, keep} when r != nil ->
          {inner ++ [module_stmt(st, lex)], keep}

        # a class-level DSL call (`attribute :name`, `validates …`): a class
        # method run at load time with self = the class (boot), see Runtime.define_method
        %{"type" => "call_node", "receiver" => nil, "name" => n} = st, {inner, keep} when n not in @class_declarations ->
          {inner ++ [module_stmt(st, lex)], keep}

        %{"type" => "nil_node"}, acc ->
          acc

        # `begin; TRIED = …; rescue …; end`: run when the body runs, as in a module's
        %{"type" => "begin_node"} = st, {inner, keep} ->
          # (one with definitions is the compiler's)
          if defines?(st), do: {inner, keep ++ [st]}, else: {inner ++ [module_stmt(st, lex)], keep}

        # `CommandError::ERRORS = {…}`: a constant of a class named in this one
        %{"type" => "constant_path_write_node"} = st, {inner, keep} ->
          {inner ++ top(st, lex), keep}

        # constant visibility/deprecation: no effect on a closed program
        %{"type" => "call_node", "receiver" => nil, "name" => n}, acc when n in ~w(private_constant deprecate_constant public_constant) ->
          acc

        st, {inner, keep} ->
          {inner, keep ++ [st]}
      end)

    {inner, %{"type" => "statements_node", "body" => keep |> undefs(full) |> aliases(false, false), "line" => body["line"]}}
  end

  defp on_class(%{"type" => "call_node", "receiver" => nil, "name" => n} = c, names, ref) do
    c = Map.new(c, fn {k, v} -> {k, on_class(v, names, ref)} end)
    if MapSet.member?(names, n), do: %{c | "receiver" => ref.(c["line"])}, else: c
  end

  defp on_class(%{"type" => t} = n, _names, _ref) when t in ~w(def_node class_node module_node block_node lambda_node), do: n
  defp on_class(%{} = n, names, ref), do: Map.new(n, fn {k, v} -> {k, on_class(v, names, ref)} end)
  defp on_class(l, names, ref) when is_list(l), do: Enum.map(l, &on_class(&1, names, ref))
  defp on_class(x, _, _), do: x

  # A local variable in a class/module body (`ipv6 = Regexp.union(...)` used to
  # build constants below it) becomes a hidden constant of the namespace: it's
  # evaluated once, in order, at load time, and later reads in the body read the
  # constant (not in a `def`, which has its own scope; in a define_method's block, too).
  def locals_to_consts(stmts) do
    stmts = stmts |> Enum.flat_map(&expand_mlhs/1) |> fold_const_builds()

    body_locals(stmts, %{}, MapSet.new())
  end

  # env: each local's constant. kept: the locals that a block which may run later reads (a method's, a lambda): their
  # constant can't be another one from then on, so assigning them again raises
  defp body_locals([], _, _), do: []

  defp body_locals([%{"type" => "local_variable_write_node", "name" => n, "value" => v} = w | rest], env, kept) do
    case assigned_within(v, rest, env) do
      [] ->
        # (its own in each body of a class opened twice)
        c = constant_for(n, env, kept, w["line"])
        [%{"type" => "constant_write_node", "name" => c, "value" => Locals.to_consts(v, env), "line" => w["line"]} | body_locals(rest, Map.put(env, n, c), later(v, kept))]

      names ->
        lifted(w, Enum.uniq([n | names]), rest, env, kept)
    end
  end

  defp body_locals([st | rest], env, kept) do
    case assigned_within(st, rest, env) do
      [] -> [if(env == %{}, do: st, else: Locals.to_consts(st, env)) | body_locals(rest, env, later(st, kept))]
      names -> lifted(st, names, rest, env, kept)
    end
  end

  defp constant_for(n, env, kept, l), do: if(env[n] && MapSet.member?(kept, n), do: env[n], else: "LOCAL__#{n}__#{RuBEAM.Fresh.id(l)}")

  defp later(%{"type" => "lambda_node"} = n, kept), do: MapSet.union(kept, Locals.free(n))
  # (a `define_method` that's a def by now)
  defp later(%{"type" => "def_node", "__captures" => _} = n, kept), do: MapSet.union(kept, Locals.free(n))
  defp later(%{"type" => "call_node", "name" => m, "block" => %{} = b}, kept) when m in ["define_method", "define_singleton_method", "lambda", "proc", "new"], do: MapSet.union(kept, Locals.free(b))
  defp later(%{} = n, kept) when not is_struct(n), do: n |> Map.values() |> later(kept)
  defp later(l, kept) when is_list(l), do: Enum.reduce(l, kept, &later/2)
  defp later(_, kept), do: kept

  # The locals that a statement assigns somewhere in it, and that are read after it or that there were before it:
  # `@k ||= (size = 3; size + 1)`, `if …; x = 2; end`, `X = (y = 5) + 1`, `list.each { |i| sum += i }`
  defp assigned_within(st, rest, env) do
    names = st |> within(MapSet.new(Map.keys(env))) |> Enum.uniq()
    read = if names != [], do: Locals.free(rest)

    case names |> Enum.filter(&(is_map_key(env, &1) or MapSet.member?(read, &1))) |> Enum.sort() do
      [] ->
        []

      names ->
        if body_defines?(if(st["type"] in ["constant_write_node", "local_variable_write_node"], do: st["value"], else: st), false),
          do: left_out("a statement of a class body that assigns a local variable (#{Enum.join(names, ", ")}) and defines a method or a class too: assign it in a statement of its own", st, []),
          else: names
    end
  end

  defp within(%{"type" => t}, _) when t in ["def_node", "class_node", "module_node", "singleton_class_node", "__q__", "lambda_node"], do: []
  # (a block changes the locals that were there before it)
  defp within(%{"type" => "block_node"} = b, env), do: b |> Map.values() |> within(env) |> Enum.filter(&(MapSet.member?(env, &1) and not MapSet.member?(Locals.bound(b), &1)))
  defp within(%{"type" => "local_variable_read_node"}, _), do: []
  defp within(%{"type" => "local_variable_" <> _, "name" => "__" <> _} = n, env), do: within(n["value"], env)
  defp within(%{"type" => "local_variable_" <> _, "name" => x} = n, env), do: [x | within(n["value"], env)]
  defp within(%{} = n, _) when is_struct(n), do: []
  defp within(%{} = n, env), do: n |> Map.values() |> within(env)
  defp within(l, env) when is_list(l), do: Enum.flat_map(l, &within(&1, env))
  defp within(_, _), do: []

  # (what defines something of the class has to stay a statement of its body. A constant set in a block does too)
  defp body_defines?(%{"type" => t}, _) when t in ["def_node", "class_node", "module_node", "singleton_class_node", "alias_method_node", "alias_node", "undef_node", "constant_path_write_node"], do: true
  defp body_defines?(%{"type" => t} = n, in_block?) when t in @constant_writes, do: t != "constant_write_node" or in_block? or body_defines?(n["value"], in_block?)
  defp body_defines?(%{"type" => "call_node", "receiver" => nil, "name" => n}, _) when n in @class_declarations, do: true
  defp body_defines?(%{"type" => t} = n, _) when t in ["block_node", "lambda_node"], do: n |> Map.values() |> body_defines?(true)
  defp body_defines?(%{} = n, b) when not is_struct(n), do: n |> Map.values() |> body_defines?(b)
  defp body_defines?(l, b) when is_list(l), do: Enum.any?(l, &body_defines?(&1, b))
  defp body_defines?(_, _), do: false

  defp constants_set(%{"type" => "constant_write_node", "name" => c} = n), do: [c | constants_set(n["value"])]
  defp constants_set(%{} = n) when not is_struct(n), do: n |> Map.values() |> constants_set()
  defp constants_set(l) when is_list(l), do: Enum.flat_map(l, &constants_set/1)
  defp constants_set(_), do: []

  # (set where its statement is, for what's called in the rest of it: and again when that runs again, in a `retry`)
  defp constants_now(%{"type" => "constant_write_node"} = n), do: %{n | "type" => "__const_now", "value" => constants_now(n["value"])}
  defp constants_now(%{} = n) when not is_struct(n), do: Map.new(n, fn {k, v} -> {k, constants_now(v)} end)
  defp constants_now(l) when is_list(l), do: Enum.map(l, &constants_now/1)
  defp constants_now(x), do: x

  # (by then they're set, or not: these only say that the class has them)
  defp set_constants(consts, l) do
    for c <- consts do
      write = %{"type" => "constant_write_node", "name" => c, "value" => %{"type" => "nil_node", "line" => l}, "line" => l, "__published" => true}
      %{"type" => "if_node", "line" => l, "predicate" => %{"type" => "__q__", "q" => false}, "subsequent" => nil, "statements" => %{"type" => "statements_node", "line" => l, "body" => [write]}}
    end
  end

  # `st` becomes the value of a hidden constant, [x, y] after it has run, and each local one of that
  defp lifted(st, names, rest, env, kept) do
    l = st["line"]
    write = fn n, v -> %{"type" => "local_variable_write_node", "name" => n, "value" => v, "line" => l} end
    read = &%{"type" => "constant_read_node", "name" => &1, "line" => l}
    before = for n <- names, do: write.(n, if(env[n], do: read.(env[n]), else: %{"type" => "nil_node", "line" => l}))
    later = later(st, kept)
    {st, const} = if st["type"] == "constant_write_node", do: {st["value"], st}, else: {st, nil}
    consts = st |> constants_set() |> Enum.uniq()
    st = if consts == [], do: st, else: constants_now(st)
    values = %{"type" => "array_node", "line" => l, "elements" => Enum.map(names, &%{"type" => "local_variable_read_node", "name" => &1, "line" => l})}
    st = Locals.to_consts(st, Map.drop(env, names))
    first = if const, do: [write.("__value", st), %{values | "elements" => values["elements"] ++ [%{"type" => "local_variable_read_node", "name" => "__value", "line" => l}]}], else: [st, values]
    all = "LOCAL__all__#{RuBEAM.Fresh.id(l)}"

    nth = fn i ->
      %{"type" => "call_node", "receiver" => read.(all), "name" => "[]", "block" => nil, "line" => l,
        "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [%{"type" => "integer_node", "value" => i, "line" => l}]}}
    end

    {writes, env} =
      Enum.map_reduce(Enum.with_index(names), env, fn {n, i}, env ->
        c = constant_for(n, env, kept, l)
        {%{"type" => "constant_write_node", "name" => c, "value" => nth.(i), "line" => l}, Map.put(env, n, c)}
      end)

    block = %{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => before ++ first}}

    [%{"type" => "constant_write_node", "name" => all, "value" => block, "line" => l} | writes] ++
      set_constants(consts, l) ++ if(const, do: [%{const | "value" => nth.(length(names))}], else: []) ++ body_locals(rest, env, later)
  end

  # `A, B, *C = "1.2.3".split "."` (rake/version.rb) or `a, b = …` in a body:
  # the parser makes the constants' values hidden locals of a multiple
  # assignment; here each local is a write of its own (a hidden constant, as
  # any body local), read by index from the values, as Ruby splits them
  defp expand_mlhs(%{"type" => "parentheses_node", "body" => %{"type" => "statements_node", "body" => [%{"type" => "multi_write_node"} = mw | more]}} = n) do
    case expand_mlhs(mw) do
      [^mw] -> [n]
      writes -> writes ++ more
    end
  end

  defp expand_mlhs(%{"type" => "multi_write_node", "lefts" => lefts, "rest" => rest, "value" => value} = mw)
       when not is_map_key(mw, "after_rest") do
    rest_name =
      case rest do
        nil -> nil
        %{"type" => "splat_node", "expression" => %{"type" => "local_variable_target_node", "name" => r}} -> r
        _ -> :other
      end

    if rest_name != :other and lefts != [] and Enum.all?(lefts, &match?(%{"type" => "local_variable_target_node"}, &1)) do
      u = RuBEAM.Fresh.id(mw["line"])
      {v0, all} = {"__mlhs_v#{u}", "__mlhs_a#{u}"}
      names = Enum.map(lefts, & &1["name"])

      src =
        Enum.join(
          ["#{v0} = nil", "#{all} = #{v0}.respond_to?(:to_ary) ? #{v0}.to_ary : [#{v0}]"] ++
            Enum.with_index(names, fn n, i -> "#{n} = #{all}[#{i}]" end) ++
            if(rest_name, do: ["#{rest_name} = #{all}.drop(#{length(names)})"], else: []),
          "\n"
        )

      [first | others] = RuBEAM.Parser.parse_string!(src, "(multiple assignment)")["statements"]["body"] |> relined(mw["line"])
      [%{first | "value" => value} | others]
    else
      [mw]
    end
  end

  defp expand_mlhs(st), do: [st]

  defp relined(%{"line" => _} = n, l), do: Map.new(n, fn {"line", _} -> {"line", l}; {k, v} -> {k, relined(v, l)} end)
  defp relined(%{} = n, l), do: Map.new(n, fn {k, v} -> {k, relined(v, l)} end)
  defp relined(xs, l) when is_list(xs), do: Enum.map(xs, &relined(&1, l))
  defp relined(x, _), do: x

  # `TABLE = {}` followed by load-time statements that fill it
  # (`%w(a b).each { |k| TABLE[k] = k.upcase }`): the statements become part of
  # the constant's initializer, working on a local, so the constant is assigned
  # once, complete.
  # (not an object that's shared: a change further down is made on the same one, and may name
  # constants that aren't there yet up here: the AWS gems' shapes)
  defp fold_const_builds([%{"type" => "constant_write_node", "name" => c} = cw | rest]) do
    {builders, others} = if handle?(cw["value"]), do: {[], rest}, else: Enum.split_with(rest, &(not definition_like?(&1) and mutates_const?(&1, c)))

    if builders == [] do
      [cw | fold_const_builds(rest)]
    else
      local = "__const_" <> c
      line = cw["line"]
      env = %{c => local}

      value = %{
        "type" => "parentheses_node",
        "line" => line,
        "body" => %{
          "type" => "statements_node",
          "line" => line,
          "body" =>
            [%{"type" => "local_variable_write_node", "name" => local, "value" => cw["value"], "line" => line}] ++
              Enum.map(builders, &subst_const(&1, env)) ++
              [%{"type" => "local_variable_read_node", "name" => local, "line" => line}]
        }
      }

      # (`TABLE = {}`, `keys = %w(a b)`, `keys.each { |k| TABLE[k] = 1 }`: what the
      # statements read of the body's locals is written first)
      {first, others} = locals_for(others, builders, c)
      first ++ [%{cw | "value" => value} | fold_const_builds(others)]
    end
  end

  defp fold_const_builds([st | rest]), do: [st | fold_const_builds(rest)]
  defp fold_const_builds([]), do: []

  defp handle?(%{"type" => "call_node", "name" => "new", "receiver" => %{} = r}) do
    name = path_name(r)
    name != nil and MapSet.member?(Process.get({__MODULE__, :handles}, MapSet.new()), last_part(name))
  end

  defp handle?(_), do: false

  # The last names of the classes that include RuBEAM::Shared, and of those under them. (What a
  # name in a body means isn't known yet: one that another class has as well doesn't count)
  defp handles(stmts) do
    classes = class_facts(stmts, "", %{})
    shared = for {n, facts} <- classes, :shared in facts, into: MapSet.new(), do: last_part(n)
    if MapSet.size(shared) == 0, do: shared, else: handles_under(shared, classes)
  end

  defp handles_under(shared, classes) do
    under? = fn facts -> :shared in facts or Enum.any?(facts, &match?({:sup, _}, &1)) and Enum.all?(facts, fn {:sup, s} -> s in shared end) end
    {yes, no} = Enum.split_with(classes, fn {_, facts} -> under?.(facts) end)
    more = MapSet.difference(MapSet.new(yes, &last_part(elem(&1, 0))), MapSet.new(no, &last_part(elem(&1, 0))))
    if MapSet.subset?(more, shared), do: more, else: handles_under(MapSet.union(more, shared), classes)
  end

  defp class_facts(%{"type" => t, "constant_path" => cp, "body" => b} = n, outer, acc) when t in ["class_node", "module_node"] do
    full = outer <> "::" <> (path_name(cp) || "?")
    sup = n["superclass"] && (path_name(n["superclass"]) || "?")
    shared? = Enum.any?(body_list(b), &match?(%{"type" => "call_node", "name" => "include", "receiver" => nil, "arguments" => %{"arguments" => [%{"type" => "constant_path_node", "name" => "Shared", "parent" => %{"name" => "RuBEAM"}}]}}, &1))
    facts = if(sup, do: [{:sup, last_part(sup)}], else: []) ++ if(shared?, do: [:shared], else: [])
    class_facts(b, full, if(t == "class_node", do: Map.update(acc, full, facts, &(facts ++ &1)), else: acc))
  end

  defp class_facts(%{"type" => "statements_node", "body" => b}, outer, acc), do: class_facts(b, outer, acc)
  defp class_facts(l, outer, acc) when is_list(l), do: Enum.reduce(l, acc, &class_facts(&1, outer, &2))
  defp class_facts(_, _, acc), do: acc

  defp last_part(name), do: name |> String.split("::") |> List.last()

  defp locals_for(others, readers, c) do
    writes = for %{"type" => "local_variable_write_node", "name" => n} = w <- others, not reads?(w["value"], "constant_read_node", c), do: {n, w}
    needed = Enum.filter(writes, fn {n, _} -> reads?(readers, "local_variable_read_node", n) end) |> Enum.map(&elem(&1, 1))

    case needed do
      [] ->
        {[], others}

      _ ->
        {before, others} = locals_for(others -- needed, needed, c)
        {before ++ needed, others}
    end
  end

  defp reads?(%{"type" => t, "name" => n}, t, n), do: true
  defp reads?(%{} = m, t, n), do: Enum.any?(Map.values(m), &reads?(&1, t, n))
  defp reads?(l, t, n) when is_list(l), do: Enum.any?(l, &reads?(&1, t, n))
  defp reads?(_, _, _), do: false

  defp definition_like?(%{"type" => t}), do: t in ~w(def_node class_node module_node singleton_class_node constant_write_node)

  defp mutates_const?(%{"type" => t, "receiver" => %{"type" => "constant_read_node", "name" => c}}, c)
       when t in ~w(index_operator_write_node index_or_write_node index_and_write_node),
       do: true

  defp mutates_const?(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => "constant_read_node", "name" => c}} = n, c) do
    RuBEAM.Mutation.mutator?(m) or Enum.any?(Map.values(n), &mutates_const?(&1, c))
  end

  defp mutates_const?(%{"type" => "def_node"}, _c), do: false
  defp mutates_const?(%{"type" => _} = n, c), do: Enum.any?(Map.values(n), &mutates_const?(&1, c))
  defp mutates_const?(list, c) when is_list(list), do: Enum.any?(list, &mutates_const?(&1, c))
  defp mutates_const?(_, _c), do: false

  defp subst_const(%{"type" => "def_node"} = d, _env), do: d

  defp subst_const(%{"type" => "constant_read_node", "name" => n} = r, env) when is_map_key(env, n),
    do: %{"type" => "local_variable_read_node", "name" => env[n], "line" => r["line"]}

  defp subst_const(%{"type" => _} = node, env), do: Map.new(node, fn {k, v} -> {k, subst_const(v, env)} end)
  defp subst_const(list, env) when is_list(list), do: Enum.map(list, &subst_const(&1, env))
  defp subst_const(other, _env), do: other

  # constants in `class << X` go to X's namespace (close enough: the singleton
  # class's methods find them the same way)
  defp sclass_parts(sc, lex) do
    full = hd(lex)

    {defs, consts} =
      sc["body"]
      |> body_list()
      |> static_branches()
      |> Enum.reduce({[], []}, fn
        %{"type" => "def_node"} = d, {ds, cs} -> {ds ++ [%{d | "receiver" => %{"type" => "self_node", "line" => d["line"]}}], cs}
        %{"type" => "call_node", "receiver" => nil, "name" => "alias_method"} = al, {ds, cs} -> {ds ++ [Map.put(al, "__singleton", true)], cs}
        %{"type" => t} = al, {ds, cs} when t in ["alias_method_node", "alias_node"] -> {ds ++ [Map.put(al, "__singleton", true)], cs}
        %{"type" => "constant_write_node"} = cw, {ds, cs} -> {ds, cs ++ [Map.merge(cw, %{"name" => full <> "::" <> cw["name"], "__lex" => lex})]}
        %{"type" => "call_node", "receiver" => nil, "name" => k, "arguments" => %{"arguments" => names}} = at, {ds, cs}
        when k in ~w(attr_accessor attr_reader attr_writer) ->
          {ds ++ Enum.map(singleton_attrs(k, names, at["line"]), &if(at["__private"], do: Map.put(&1, "__private", at["__private"]), else: &1)), cs}

        # visibility and CRuby-only hints
        %{"type" => "call_node", "receiver" => nil, "name" => k}, acc
        when k in ~w(private public protected ruby2_keywords silence_redefinition_of_method module_function) ->
          acc

        %{"type" => "undef_node"} = u, {ds, cs} ->
          self_node = %{"type" => "self_node", "line" => u["line"]}
          {ds ++ Enum.map(undefs([u], "class #{full}"), &%{&1 | "receiver" => self_node}), cs}

        # `@@cache = nil` (lowered to class-level state): set when the body runs
        %{"type" => t} = st, {ds, cs} when t in ["__cvar_set", "__tvar_set"] ->
          {ds, cs ++ [module_stmt(st, lex)]}

        # a class defined in `class << self` (`PendingType = Struct.new … do`):
        # a constant of the enclosing namespace
        %{"type" => t} = n, {ds, cs} when t in ["class_node", "module_node"] ->
          {ds, cs ++ top(n, lex)}

        # `include M` in a singleton body (`module ClassMethods; include
        # ActiveModel::Callbacks`): M's methods become the class's own (an
        # `extend M` in the class body, resolved statically)
        %{"type" => "call_node", "receiver" => nil, "name" => "include"} = st, {ds, cs} ->
          {ds ++ [%{st | "name" => "extend"}], cs}

        # `prepend M` there: M's methods go before the class's own singleton ones
        # (resolved in singleton_prepends, when those it extends are known)
        %{"type" => "call_node", "receiver" => nil, "name" => "prepend", "arguments" => %{"arguments" => mods}} = st, {ds, cs} ->
          {ds ++ [%{"type" => "__singleton_prepend", "mods" => mods, "__lex" => (st["__clex"] || []) ++ lex}], cs}

        # `extend M` there: methods for the body to call (`extend Gem::Deprecate`).
        # The singleton class isn't an object here, so the class gets them
        %{"type" => "call_node", "receiver" => nil, "name" => "extend", "arguments" => %{"arguments" => [%{"type" => t} = m]}} = st, {ds, cs}
        when t in ["constant_read_node", "constant_path_node"] and :erlang.map_get("name", m) != "Forwardable" ->
          {ds ++ [st], cs}

        # singleton-level DSL calls run at load time with self = the class
        %{"type" => "call_node", "receiver" => nil, "name" => n} = st, {ds, cs} when n not in @class_declarations ->
          {ds, cs ++ [module_stmt(st, lex)]}

        # a call on another receiver (`TaskManager.record_task_metadata = false`,
        # rake): run at load time, in order, as in a module body
        %{"type" => "call_node", "receiver" => r} = st, {ds, cs} when r != nil and :erlang.map_get("type", r) != "self_node" ->
          {ds, cs ++ [module_stmt(st, lex)]}

        # (its delegations have been expanded: Compiler.Structs)
        %{"type" => "call_node", "receiver" => nil, "name" => "extend", "arguments" => %{"arguments" => [%{"type" => "constant_read_node", "name" => "Forwardable"}]}}, acc ->
          acc

        st, acc ->
          if not declaration?(st) do
            e = %Unsupported{message: "class << body statement #{st["type"]} #{st["name"]} (line #{st["line"]})", line: st["line"]}
            if RuBEAM.Compiler.collect?(), do: RuBEAM.Compiler.report(e), else: raise(e)
          end

          acc
      end)

    {aliases(defs, false), consts}
  end

  # `class << self; attr_accessor :x; end` -> `def self.x = @x` / `def self.x=(v) = (@x = v)`
  defp singleton_attrs(kind, names, line), do: attr_defs(kind, names, line, %{"type" => "self_node", "line" => line})

  # attr_* as plain defs (receiver: nil for instance methods, self for singleton ones)
  defp attr_defs(kind, names, line, self_node) do

    Enum.flat_map(names, fn arg ->
      name = arg["unescaped"] || arg["value"] || raise(Unsupported, message: "#{kind} of a computed name (line #{line})", line: line)
      ivar = "@" <> name

      reader = %{"type" => "def_node", "name" => name, "receiver" => self_node, "parameters" => nil, "line" => line,
                 "body" => %{"type" => "statements_node", "line" => line, "body" => [%{"type" => "instance_variable_read_node", "name" => ivar, "line" => line}]}}

      writer = %{"type" => "def_node", "name" => name <> "=", "receiver" => self_node, "line" => line,
                 "parameters" => %{"type" => "parameters_node", "line" => line, "requireds" => [%{"type" => "required_parameter_node", "name" => "value", "line" => line}],
                                   "optionals" => [], "rest" => nil, "posts" => [], "keywords" => [], "keyword_rest" => nil, "block" => nil},
                 "body" => %{"type" => "statements_node", "line" => line, "body" => [
                   %{"type" => "instance_variable_write_node", "name" => ivar, "line" => line, "value" => %{"type" => "local_variable_read_node", "name" => "value", "line" => line}}]}}

      case kind do
        "attr_accessor" -> [reader, writer]
        "attr_reader" -> [reader]
        "attr_writer" -> [writer]
      end
    end)
  end

  defp declaration?(%{"type" => "call_node", "receiver" => nil, "name" => n})
       when n in ~w(private public protected private_constant deprecate_constant module_function private_class_method public_class_method ruby2_keywords),
       do: true

  # (the methods work without their deprecation warning)
  defp declaration?(%{"type" => "call_node", "name" => "deprecate_methods"}), do: true
  defp declaration?(_), do: false

  defp ruby_fact(%{"type" => "string_node", "unescaped" => v}) when is_binary(v), do: {:ok, v}
  # (rexml asks for it: shims/strscan.rb's)
  defp ruby_fact(%{"type" => "constant_path_node", "name" => "Version", "parent" => %{"name" => "StringScanner"}}), do: {:ok, "3.2.1"}
  # (a class's own: own_facts)
  defp ruby_fact(%{"__own_fact" => true}), do: :error
  defp ruby_fact(%{"type" => "constant_read_node", "name" => c}) when c in ["RUBY_VERSION", "RUBY_ENGINE", "RUBY_PLATFORM"],
    do: Map.fetch(RuBEAM.Values.globals(), c)
  defp ruby_fact(%{"type" => "call_node", "name" => "new", "receiver" => %{"type" => "constant_path_node", "name" => "Version", "parent" => %{"name" => "Gem"}},
                   "arguments" => %{"arguments" => [v]}}) do
    with {:ok, v} <- ruby_fact(v), true <- v =~ ~r/\A\d+(\.\d+)*\z/, do: {:ok, v}
  end

  defp ruby_fact(_), do: :error

  defp version_new?(%{"type" => "call_node", "name" => "new"}), do: true
  defp version_new?(_), do: false

  defp compare_versions(a, b) do
    [a, b] = for v <- [a, b], do: v |> String.split(".") |> Enum.map(&String.to_integer/1) |> Enum.reverse() |> Enum.drop_while(&(&1 == 0)) |> Enum.reverse()
    if a == b, do: 0, else: if(a < b, do: -1, else: 1)
  end

  # a condition that `unfold_defs` or `static_branches` decides
  defp decision(%{"type" => t}) when t in ["true_node", "false_node"], do: t == "true_node"
  defp decision(p), do: static_defined(p)

  # `if TESTING; SIZE = 1; def build = …; else def build = …; end` by a constant: each method
  # asks it when called; the constants are set under it. nil if it's not that simple
  defp either_way(%{"type" => "if_node", "predicate" => %{"type" => "constant_read_node"} = p} = n, yes) do
    no = else_stmts(n)
    def? = &(&1["type"] == "def_node" and &1["receiver"] == nil)
    split = fn l -> {Enum.filter(l, def?), Enum.filter(l, &(&1["type"] == "constant_write_node"))} end
    {{yd, yc}, {nd, nc}} = {split.(yes), split.(no)}
    names = Enum.map(yd, & &1["name"])

    if nc == [] and length(yd) + length(yc) == length(yes) and length(nd) == length(no) and Enum.sort(names) == Enum.sort(Enum.map(nd, & &1["name"])) and
         Enum.all?(yd ++ nd, &((&1["parameters"] || %{"requireds" => []}) |> Map.drop(["line", "type"]) |> Map.values() |> Enum.all?(fn v -> v in [nil, []] end))) do
      pick = fn a, b, l ->
        %{"type" => "if_node", "line" => l, "predicate" => p, "statements" => stmts_of(a, l), "subsequent" => %{"type" => "else_node", "line" => l, "statements" => stmts_of(b, l)}}
      end

      if(yc == [], do: [], else: [%{"type" => "if_node", "line" => n["line"], "predicate" => p, "statements" => %{"type" => "statements_node", "line" => n["line"], "body" => yc}, "subsequent" => nil}]) ++
        Enum.map(yd, fn d ->
          other = Enum.find(nd, &(&1["name"] == d["name"]))
          %{d | "body" => stmts_of(pick.(d["body"], other["body"], d["line"]), d["line"])}
        end)
    end
  end

  defp either_way(_, _), do: nil

  defp stmts_of(%{"type" => "statements_node"} = b, _), do: b
  defp stmts_of(nil, l), do: stmts_of(%{"type" => "nil_node", "line" => l}, l)
  defp stmts_of(st, l), do: %{"type" => "statements_node", "line" => l, "body" => [st]}

  # what can't be compiled: an error, or a line about it and `rest` with RUBEAM_DEBUG_MISSING=1
  defp left_out(what, node, rest) do
    e = %Unsupported{message: "#{what} (line #{node["line"]})", line: node["line"]}
    if RuBEAM.Compiler.collect?(), do: RuBEAM.Compiler.report(e), else: raise(e)
    rest
  end

  # `undef :x` hides an inherited method: a method that raises NoMethodError
  # (dropped when the class defines x again further down)
  defp undefs(stmts, klass) do
    stmts
    |> Enum.with_index()
    |> Enum.flat_map(fn
      {%{"type" => "undef_node"} = u, i} ->
        names = u["names"] || [u["new_name"]]
        later = stmts |> Enum.drop(i + 1) |> Enum.flat_map(fn %{"type" => "def_node", "name" => n} -> [n]; _ -> [] end)

        for nm <- names, n = sym(nm), n not in later do
          msg = "undefined method '#{n}' for #{if String.starts_with?(klass, "class "), do: klass, else: "an instance of #{klass}"}"

          %{
            "type" => "def_node",
            "name" => n,
            "line" => u["line"],
            "receiver" => nil,
            # (nobody has it: `respond_to?` and the like go by this)
            "__private" => :undefined,
            "parameters" => %{"type" => "parameters_node", "requireds" => [], "optionals" => [], "rest" => %{"type" => "rest_parameter_node", "name" => "_"}, "posts" => [], "keywords" => [], "keyword_rest" => nil, "block" => nil},
            "body" => %{"type" => "statements_node", "line" => u["line"], "body" => [
              %{"type" => "call_node", "receiver" => nil, "name" => "raise", "block" => nil, "line" => u["line"],
                "arguments" => %{"type" => "arguments_node", "arguments" => [
                  %{"type" => "constant_read_node", "name" => "NoMethodError", "line" => u["line"]},
                  %{"type" => "string_node", "unescaped" => msg, "line" => u["line"]}
                ]}}
            ]}
          }
        end

      {st, _} ->
        [st]
    end)
  end

  # `alias_method :new, :old` / `alias new old` copy the definition under the new name
  # A class body in order, as Ruby runs it: a later `def` replaces an earlier
  # one (reopening and redefining), and `alias_method new, old` copies the
  # definition of `old` current at that point, so the alias chains of
  # ActiveSupport (`alias_method :at_without_coercion, :at` then
  # `alias_method :at, :at_with_coercion`) keep the original.
  # after reopenings are merged: aliases of methods from another reopening
  defp pin_super(%{"type" => t} = n, name) when t in ["super_node", "forwarding_super_node"],
    do: Map.put_new(n, "__super_name", name) |> Map.new(fn {k, v} -> {k, pin_super(v, name)} end)

  defp pin_super(%{"type" => t} = n, _name) when t in ["def_node", "class_node", "module_node", "singleton_class_node"], do: n
  defp pin_super(%{} = n, name), do: Map.new(n, fn {k, v} -> {k, pin_super(v, name)} end)
  defp pin_super(l, name) when is_list(l), do: Enum.map(l, &pin_super(&1, name))
  defp pin_super(x, _name), do: x

  # of a chain of kept versions, the one whose super has none yet
  defp lowest_version(defs, hidden, name) do
    case Enum.find(defs, &(&1["type"] == "def_node" and &1["name"] == hidden)) do
      nil -> nil
      d -> if name in pinned_supers(d["body"]), do: d, else: Enum.find_value(hidden_calls(d["body"]), &lowest_version(defs, &1, name))
    end
  end

  defp rewrite_pinned(%{"type" => t, "__super_name" => n} = node, n, target, fwd) when t in ["super_node", "forwarding_super_node"], do: rewrite_super(node, target, fwd)
  defp rewrite_pinned(%{"type" => t} = node, _, _, _) when t in ~w(def_node class_node module_node), do: node
  defp rewrite_pinned(%{} = node, n, target, fwd), do: Map.new(node, fn {k, v} -> {k, rewrite_pinned(v, n, target, fwd)} end)
  defp rewrite_pinned(list, n, target, fwd) when is_list(list), do: Enum.map(list, &rewrite_pinned(&1, n, target, fwd))
  defp rewrite_pinned(other, _, _, _), do: other

  defp final_aliases(nodes) do
    Enum.map(nodes, fn
      %{"type" => "class_node", "body" => %{"body" => b} = body} = c when is_list(b) ->
        c = %{c | "body" => %{body | "body" => aliases(b, true, c["__module"] == true)}}
        # a module's instance methods: an alias in one reopening of a method of another
        if is_list(c["__mixin"]), do: %{c | "__mixin" => aliases(c["__mixin"], true)}, else: c

      other -> other
    end)
  end

  # An alias of an inherited method calls it. It takes the parameters that the method has, now that every class's methods
  # are known: what the method does to an argument comes back through a parameter with a name, not out of `*args`
  defp inherited_aliases(nodes) do
    supers = Process.get({__MODULE__, :supers}, %{})

    if Enum.any?(nodes, &match?([_ | _], forwarders(&1))) do
      methods = methods_by_class(nodes)
      Enum.map(nodes, &name_arguments(&1, methods, supers))
    else
      nodes
    end
  end

  defp forwarders(%{"type" => "class_node", "body" => %{"body" => b}}) when is_list(b), do: Enum.filter(b, &is_map_key(&1, "__alias_of"))
  defp forwarders(_), do: []

  defp methods_by_class(nodes) do
    for %{"type" => "class_node", "name" => c, "body" => %{"body" => b}} <- nodes, is_list(b), reduce: %{} do
      acc -> Map.update(acc, c, own_defs(b), &Map.merge(&1, own_defs(b)))
    end
  end

  defp own_defs(b), do: for(%{"type" => "def_node", "name" => m} = d <- b, into: %{}, do: {{d["receiver"] != nil, m}, d})

  defp name_arguments(%{"type" => "class_node", "name" => c, "body" => %{"body" => b} = body} = n, methods, supers) when is_list(b) do
    b =
      Enum.map(b, fn
        %{"__alias_of" => {old, later?}} = d ->
          from = if later?, do: above(c, methods, supers), else: c
          k = {d["receiver"] != nil, old}

          with false <- attr_named?(b, old), %{} = found <- from && inherited(from, k, methods, supers, 0), %{} = same <- same_parameters(d, found["parameters"]) do
            # (the inherited method itself: not what a subclass overrides it with, which may call the alias)
            if later? or is_map_key(methods[c], k), do: same, else: as_super(same, old)
          else
            _ -> d
          end

        st ->
          st
      end)

    %{n | "body" => %{body | "body" => b}}
  end

  defp name_arguments(n, _, _), do: n

  defp as_super(%{"body" => %{"body" => [call]} = body} = d, old),
    do: %{d | "body" => %{body | "body" => [call |> Map.drop(["receiver", "name"]) |> Map.merge(%{"type" => "super_node", "__super_name" => old})]}}

  defp above(c, methods, supers) do
    case supers[c] do
      {sup, lex} when is_binary(sup) -> resolve_mixin(sup, lex, methods)
      _ -> nil
    end
  end

  # (another alias on the way counts as the method that it calls)
  defp inherited(c, {singleton, name} = k, methods, supers, depth) when is_binary(c) and depth < 50 do
    case methods[c][k] do
      %{"__alias_of" => {old, later?}} when old != name or later? -> inherited(if(later?, do: above(c, methods, supers), else: c), {singleton, old}, methods, supers, depth + 1)
      %{} = d -> d
      nil -> inherited(above(c, methods, supers), k, methods, supers, depth + 1)
    end
  end

  defp inherited(_, _, _, _, _), do: nil

  defp same_parameters(d, nil), do: same_parameters(d, %{"requireds" => []})

  defp same_parameters(%{"parameters" => ps, "body" => %{"body" => [call]} = body, "line" => l} = d, of) do
    if Enum.all?(of["requireds"] || [], &(&1["type"] == "required_parameter_node")) and (of["keyword_rest"] == nil or of["keyword_rest"]["type"] == "keyword_rest_parameter_node") do
      names = Enum.with_index(of["requireds"] || [], fn _, i -> "__a#{i}arg" end)
      more? = (of["optionals"] || []) != [] or of["rest"] != nil or (of["posts"] || []) != []
      keys? = (of["keywords"] || []) != [] or of["keyword_rest"] != nil
      read = &%{"type" => "local_variable_read_node", "name" => &1, "line" => l}

      args =
        Enum.map(names, read) ++
          if(more?, do: call["arguments"]["arguments"], else: []) ++
          if(keys?, do: [%{"type" => "keyword_hash_node", "line" => l, "elements" => [%{"type" => "assoc_splat_node", "line" => l, "value" => read.("__akw")}]}], else: [])

      ps = %{ps | "requireds" => Enum.map(names, &%{"type" => "required_parameter_node", "name" => &1, "line" => l}), "rest" => if(more?, do: ps["rest"]),
                  "keyword_rest" => if(keys?, do: %{"type" => "keyword_rest_parameter_node", "name" => "__akw", "line" => l})}

      %{d | "parameters" => ps, "body" => %{body | "body" => [%{call | "arguments" => if(args != [], do: %{"type" => "arguments_node", "line" => l, "arguments" => args})}]}}
    end
  end

  # final?: false while a class's reopenings aren't merged yet (an alias of a
  # method defined in another one waits for final_aliases)
  defp attr_named?(stmts, name) do
    Enum.any?(stmts, fn
      %{"type" => "call_node", "receiver" => nil, "name" => k, "arguments" => %{"arguments" => args}} when k in ~w(attr_reader attr_accessor attr) ->
        Enum.any?(args, &(&1["type"] in ["symbol_node", "string_node"] and &1["unescaped"] == name))

      _ ->
        false
    end)
  end

  # module?: in a module whose methods are its own as well (module_function, extend self), an alias of either kind
  # finds a method of the other. In a class, `class << self; alias [] new` has nothing to do with the instances' []
  defp aliases(stmts, final?, module? \\ true) do
    key = fn d -> {d["receiver"] != nil, d["name"]} end
    drop = fn out, k -> Enum.reject(out, &(match?(%{"type" => "def_node"}, &1) and key.(&1) == k)) end

    # the ClassMethods of a concern that two others depend on count once, where
    # they came first
    stmts = Enum.uniq_by(stmts, fn
      %{"type" => "def_node", "__mixin_cm" => true} = d -> {:cm, method_id(d)}
      _ -> make_ref()
    end)

    {out, _} =
      Enum.reduce(stmts, {[], %{}}, fn st, {out, cur} ->
        case {st, alias_names(st)} do
          # a concern's ClassMethods method overriding another concern's
          # (`Attributes#attribute` calling super into
          # `AttributeRegistration#attribute`): the earlier one stays as a
          # hidden method, which the super calls
          {%{"type" => "def_node"} = d, _} ->
            case cur[key.(d)] || d["__replaced"] do
              # one more module's, after the class's own: it goes between that and the module's before it
              %{"__below" => {below}} = prev when is_map_key(d, "__mixin_cm") and not is_map_key(prev, "__mixin_cm") ->
                name = &"__super_#{&1["name"]}_#{RuBEAM.Fresh.id(&1["line"])}"
                args = forwarded_args(d["parameters"])

                cond do
                  is_binary(below) ->
                    # (the name that the class's own calls goes to the new one)
                    lower = name.(d)
                    out = Enum.map(out, &if(&1["type"] == "def_node" and &1["name"] == below, do: %{&1 | "name" => lower}, else: &1))
                    d2 = %{d | "name" => below, "body" => d["body"] |> rewrite_super(lower, args) |> pin_super(d["name"])}
                    {[d2 | out], cur |> Map.put(key.(d2), d2) |> Map.put({true, lower}, %{cur[key.(d2)] | "name" => lower})}

                  calls_super?(d["body"]) ->
                    lower = %{below | "name" => name.(d), "body" => pin_super(below["body"], d["name"])}
                    prev2 = Map.put(prev, "__below", {%{d | "body" => rewrite_super(d["body"], lower["name"], args)}})
                    {[lower | Enum.map(out, &if(&1 === prev, do: prev2, else: &1))], cur |> Map.put(key.(d), prev2) |> Map.put(key.(lower), lower)}

                  true ->
                    prev2 = Map.put(prev, "__below", {d})
                    {Enum.map(out, &if(&1 === prev, do: prev2, else: &1)), Map.put(cur, key.(d), prev2)}
                end

              # the class's own (`def self.x`, or one a concern's `included` block
              # defines: _helpers in AbstractController::Helpers) comes before a
              # module's it's extended with, whichever is first in the body; its
              # super is the module's
              prev when prev != nil and not is_map_key(prev, "__mixin_cm") and is_map_key(d, "__mixin_cm") ->
                if calls_super?(prev["body"]) do
                  hidden = "__super_#{d["name"]}_#{RuBEAM.Fresh.id(d["line"])}"
                  d2 = %{d | "name" => hidden, "body" => pin_super(d["body"], d["name"])}
                  prev2 = %{prev | "body" => rewrite_super(prev["body"], hidden, forwarded_args(prev["parameters"]))} |> Map.put("__below", {hidden})
                  out = Enum.map(out, &if(&1 === prev, do: prev2, else: &1))
                  {[d2 | out], cur |> Map.put(key.(d), prev2) |> Map.put(key.(d2), d2)}
                else
                  prev2 = Map.put(prev, "__below", {d})
                  {Enum.map(out, &if(&1 === prev, do: prev2, else: &1)), Map.put(cur, key.(d), prev2)}
                end

              # the class's own, written a second time: its super is what the first one's was
              # ("__below": the module's method that's kept hidden, or itself while nothing calls it)
              %{"__below" => {below}} when not is_map_key(d, "__mixin_cm") and not is_map_key(d, "__below") ->
                rest = drop.(out, key.(d))

                cond do
                  not calls_super?(d["body"]) ->
                    d2 = Map.put(d, "__below", {below})
                    {[d2 | rest], Map.put(cur, key.(d), d2)}

                  is_binary(below) ->
                    d2 = %{d | "body" => rewrite_super(d["body"], below, forwarded_args(d["parameters"]))} |> Map.put("__below", {below})
                    {[d2 | rest], Map.put(cur, key.(d), d2)}

                  true ->
                    hidden = "__super_#{d["name"]}_#{RuBEAM.Fresh.id(d["line"])}"
                    kept = %{below | "name" => hidden, "body" => pin_super(below["body"], d["name"])}
                    d2 = %{d | "body" => rewrite_super(d["body"], hidden, forwarded_args(d["parameters"]))} |> Map.put("__below", {hidden})
                    {[d2, kept | rest], cur |> Map.put(key.(d), d2) |> Map.put(key.(kept), kept)}
                end

              # both have modules' methods below: those of the second are over the first's
              %{"__below" => {below}} when is_map_key(d, "__below") and not is_map_key(d, "__mixin_cm") ->
                {over} = d["__below"]
                rest = drop.(out, key.(d))
                lowest = if is_binary(over), do: lowest_version(rest, over, d["name"])
                open? = if is_binary(over), do: lowest != nil, else: calls_super?(over["body"])

                {lower, kept} =
                  if is_binary(below) or not open? do
                    {below, []}
                  else
                    hidden = "__super_#{d["name"]}_#{RuBEAM.Fresh.id(d["line"])}"
                    {hidden, [%{below | "name" => hidden, "body" => pin_super(below["body"], d["name"])}]}
                  end

                {d2, rest} =
                  cond do
                    not open? -> {d, rest}
                    is_binary(over) -> {d, Enum.map(rest, &if(&1 === lowest, do: %{&1 | "body" => rewrite_pinned(&1["body"], d["name"], lower, forwarded_args(&1["parameters"]))}, else: &1))}
                    true -> {Map.put(d, "__below", {%{over | "body" => rewrite_super(over["body"], lower, forwarded_args(over["parameters"]))}}), rest}
                  end

                {[d2 | kept ++ rest], Enum.reduce(kept, Map.put(cur, key.(d), d2), &Map.put(&2, key.(&1), &1))}

              %{"__mixin_cm" => true} = prev when d != prev ->
                if calls_super?(d["body"]) do
                  hidden = "__super_#{d["name"]}_#{RuBEAM.Fresh.id(d["line"])}"
                  prev2 = %{prev | "name" => hidden, "body" => pin_super(prev["body"], prev["name"])}
                  d2 = %{d | "body" => rewrite_super(d["body"], hidden, forwarded_args(d["parameters"]))}
                  d2 = if is_map_key(d, "__mixin_cm"), do: d2, else: Map.put(d2, "__below", {hidden})
                  out = Enum.map(out, &if(&1 === prev, do: prev2, else: &1))
                  {[d2 | out], cur |> Map.put(key.(d), d2) |> Map.put(key.(prev2), prev2)}
                else
                  d2 = if is_map_key(d, "__mixin_cm") or is_map_key(d, "__below"), do: d, else: Map.put(d, "__below", {prev})
                  {[d2 | drop.(out, key.(d))], Map.put(cur, key.(d), d2)}
                end

              _ ->
                {[d | drop.(out, key.(d))], Map.put(cur, key.(d), d)}
            end

          # (`private def x`)
          {%{"type" => "call_node", "receiver" => nil, "name" => v, "arguments" => %{"arguments" => [%{"type" => "def_node", "receiver" => nil} = d]}}, nil}
          when v in ["private", "protected"] ->
            {[st | out], Map.put(cur, key.(d), d)}

          {_, nil} ->
            {[st | out], cur}

          {_, {new, old}} ->
            singleton = st["__singleton"] == true

            src =
              cond do
                # `class << self; alias_method :create, :new; def new(name) …`:
                # the alias keeps the original constructor (a forwarder to it)
                singleton and old == "new" and cur[{true, "new"}] == nil -> nil
                # (an instance alias of an attr_reader isn't the class method
                # of that name: TemplatePath's `alias to_s virtual`)
                not singleton and attr_named?(stmts, old) -> cur[{false, old}]
                true ->
                  cur[{singleton, old}] || ((singleton or module?) && cur[{not singleton, old}]) || nil
              end

            # `alias_method :regular_writer, :[]=` ahead of the class's own
            # `def []=`: the alias keeps the inherited method (a call to super)
            later? = src == nil and final? and Enum.any?(stmts, &(&1["type"] == "def_node" and &1["name"] == old and key.(&1) == {singleton, old}))

            old = if singleton and old == "new" and src == nil, do: "__orig_new", else: old

            d =
              case src do
                src when src in [nil, false] and not final? and old != "__orig_new" ->
                  nil

                # alias of an attr_reader, a builtin (`alias starts_with? start_with?`)…:
                # a method forwarding its arguments
                src when src in [nil, false] ->
                  l = st["line"]
                  rd = fn n -> %{"type" => "local_variable_read_node", "name" => n, "line" => l} end
                  setter? = String.ends_with?(old, "=") and old not in ["==", "!=", "<=", ">=", "===", "[]="]

                  {params, args, blk} =
                    if setter? do
                      {%{"type" => "parameters_node", "requireds" => [%{"type" => "required_parameter_node", "name" => "__av", "line" => l}], "optionals" => [], "rest" => nil, "posts" => [], "keywords" => [], "keyword_rest" => nil, "block" => nil, "line" => l},
                       %{"type" => "arguments_node", "line" => l, "arguments" => [rd.("__av")]}, nil}
                    else
                      {%{"type" => "parameters_node", "requireds" => [], "optionals" => [], "posts" => [], "keywords" => [], "line" => l,
                         "rest" => %{"type" => "rest_parameter_node", "name" => "__aargs", "line" => l},
                         "keyword_rest" => nil,
                         "block" => %{"type" => "block_parameter_node", "name" => "__ablk", "line" => l}},
                       %{"type" => "arguments_node", "line" => l, "arguments" => [%{"type" => "splat_node", "expression" => rd.("__aargs"), "line" => l}]},
                       %{"type" => "block_argument_node", "expression" => rd.("__ablk"), "line" => l}}
                    end

                  call =
                    if later?,
                      do: %{"type" => "super_node", "__super_name" => old, "arguments" => args, "block" => blk, "line" => l},
                      else: %{"type" => "call_node", "receiver" => if(setter? or old == "[]=", do: %{"type" => "self_node", "line" => l}), "name" => old, "arguments" => args, "block" => blk, "line" => l}

                  %{
                    "type" => "def_node",
                    "name" => new,
                    "line" => l,
                    "receiver" => if(singleton, do: %{"type" => "self_node"}),
                    "parameters" => params,
                    "body" => %{"type" => "statements_node", "line" => l, "body" => [call]}
                  }
                  |> then(&if(setter?, do: &1, else: Map.put(&1, "__alias_of", {old, later?})))

                # the copy's `super` still means the original's
                d ->
                  %{d | "name" => new, "body" => d["body"] |> RuBEAM.Desugar.callee(new) |> pin_super(old)}
              end

            if d == nil,
              do: {[st | out], cur},
              else: {[d | drop.(out, key.(d))], Map.put(cur, key.(d), d)}
        end
      end)

    Enum.reverse(out)
  end

  defp alias_names(%{"type" => "call_node", "receiver" => nil, "name" => "alias_method", "arguments" => %{"arguments" => [a, b]}}),
    do: {sym(a), sym(b)}

  defp alias_names(%{"type" => t, "new_name" => a, "old_name" => b}) when t in ["alias_method_node", "alias_node"] and b != nil,
    do: {sym(a), sym(b)}
  defp alias_names(_), do: nil

  defp sym(s) when is_binary(s), do: s
  defp sym(%{"unescaped" => s}), do: s
  defp sym(%{"value" => s}) when is_binary(s), do: s

  defp qualify_path(nil, _lex), do: nil
  defp qualify_path(name, []), do: name
  defp qualify_path(name, [outer | _] = lex), do: if(String.contains?(name, "::"), do: name, else: qualify(name, lex) |> then(fn _ -> outer <> "::" <> name end))

  defp qualify(name, []), do: name
  defp qualify(name, [outer | _]), do: outer <> "::" <> name

  def path_name(%{"type" => "constant_read_node", "name" => n}), do: n
  def path_name(%{"type" => "constant_path_node", "parent" => nil, "name" => n}), do: n

  def path_name(%{"type" => "constant_path_node", "parent" => p, "name" => n}) do
    case path_name(p) do
      nil -> nil
      pn -> pn <> "::" <> n
    end
  end

  def path_name(_), do: nil

  # `class ::A::B` (written so inside another module, or made by a hoisted
  # load hook): named from the top, whatever encloses it
  def rooted?(%{"type" => "constant_path_node", "parent" => nil}), do: true
  def rooted?(%{"type" => "constant_path_node", "parent" => p}), do: rooted?(p)
  def rooted?(_), do: false

  defp body_list(nil), do: []
  defp body_list(%{"type" => "statements_node", "body" => b}), do: unfold_defs(b)
  defp body_list(other), do: unfold_defs([other])

  # `if Loofah.html5_support?; def html5_fragment(...) ... end; end` in a class
  # body: classes are closed, so methods are defined statically. A conditional
  # holding only definitions defines them unconditionally (both branches); the
  # condition still decides at runtime wherever it's used as a value.
  defp unfold_defs(stmts) do
    stmts
    |> Enum.map(fn
      # `undef to_yaml if method_defined?(:to_yaml)`: the same without the question, but for a
      # method that nothing in the program has
      %{"type" => "if_node", "predicate" => %{"type" => "call_node", "receiver" => nil, "name" => "method_defined?"},
        "statements" => %{"body" => [%{"type" => "undef_node"} = u]}} -> u

      %{"type" => "begin_node"} = n -> begin_const(n)
      %{"predicate" => %{"type" => "call_node", "name" => "const_defined?"} = p} = n ->
        case static_defined(p) do
          nil -> n
          v -> %{n | "predicate" => (if v, do: %{"type" => "true_node"}, else: %{"type" => "false_node"}) |> Map.put("line", n["line"])}
        end

      n ->
        n
    end)
    |> Enum.flat_map(fn
      %{"type" => t, "predicate" => %{"type" => pt}} = n when t in ["if_node", "unless_node"] and pt in ["true_node", "false_node"] ->
        if (t == "if_node") == (pt == "true_node"), do: body_list(n["statements"]), else: else_stmts(n)

      # `if defined?(Process::CLOCK_MONOTONIC) ... else ... end`: decided now
      %{"type" => t, "predicate" => pred} = n when t in ["if_node", "unless_node"] and is_map(pred) and
                                                   :erlang.map_get("type", pred) in ["defined_node", "and_node", "or_node", "parentheses_node", "call_node"] ->
        case static_defined(pred) do
          nil ->
            # undecided: a conditional holding only definitions defines both
            branches = branch_stmts(n)
            if pred["type"] not in ["defined_node", "and_node", "parentheses_node"] and branches != [] and Enum.all?(branches, &definition?/1),
              do: branches,
              else: [n]

          v ->
            own = body_list(n["statements"])
            # `X = 1 unless defined?(X)`: X is "known" because of this very branch
            if (t == "if_node") == v or (t == "unless_node" and own != [] and Enum.any?(own, &defines_tested?(&1, pred))),
              do: own,
              else: else_stmts(n)
        end

      %{"type" => t, "predicate" => %{"type" => pt}} = n when t in ["if_node", "unless_node"] and pt != "defined_node" ->
        branches = branch_stmts(n)
        if branches != [] and Enum.all?(branches, &definition?/1), do: branches, else: [n]

      st ->
        [st]
    end)
  end

  # `begin; try; rescue TypeError; X = false; else X = true; end`: `X = begin; try; rescue TypeError; false; else true; end`
  defp begin_const(%{"ensure_clause" => nil, "statements" => %{"body" => tried}, "else_clause" => %{"statements" => %{"body" => [%{"type" => "constant_write_node", "name" => c} = w]} = yes} = other,
                     "rescue_clause" => %{"subsequent" => nil, "statements" => %{"body" => [%{"type" => "constant_write_node", "name" => c} = no]} = left} = rescued} = n) do
    if Enum.any?(tried, &(&1["type"] == "constant_write_node")),
      do: n,
      else: %{w | "value" => %{n | "else_clause" => %{other | "statements" => %{yes | "body" => [w["value"]]}},
                                   "rescue_clause" => %{rescued | "statements" => %{left | "body" => [no["value"]]}}}}
  end

  defp begin_const(n), do: n

  # `if defined?(::JSON::Coder) && …` in a class or module body, decidable now
  # (the program is closed): the taken branch's statements, in place
  defp static_branches(stmts) do
    Enum.flat_map(stmts, fn
      # `public alias_method :reset, :initialize` (ActiveRecord::RuntimeRegistry):
      # the alias, then the visibility of the name it defines
      %{"type" => "call_node", "receiver" => nil, "name" => v,
        "arguments" => %{"arguments" => [%{"type" => "call_node", "receiver" => nil, "name" => "alias_method",
                                           "arguments" => %{"arguments" => [new, _]}} = al]} = args} = n
      when v in ["private", "protected", "public"] ->
        [al, %{n | "arguments" => %{args | "arguments" => [new]}}]

      %{"type" => t, "predicate" => p} = n when t in ["if_node", "unless_node"] ->
        case static_defined(p) do
          v when is_boolean(v) ->
            branch = if (t == "if_node") == v, do: body_list(n["statements"]), else: else_stmts(n)
            static_branches(branch)

          nil ->
            [n]
        end

      # `case RUBY_PLATFORM when /linux/, *[/darwin/] … else … end` around definitions
      %{"type" => "case_node", "predicate" => %{"type" => "constant_read_node", "name" => c}} = n when c in ["RUBY_PLATFORM", "RUBY_ENGINE"] ->
        case static_case(n, RuBEAM.Values.globals()[c]) do
          :unknown -> [n]
          body -> static_branches(body)
        end

      st ->
        [st]
    end)
  end

  # `class HTTP; class << HTTP`: the class itself, as `class << self`
  defp own_singleton(%{"type" => "singleton_class_node", "expression" => %{"type" => "constant_read_node", "name" => n} = e} = sc, full) do
    if n == full |> String.split("::") |> List.last(), do: %{sc | "expression" => %{"type" => "self_node", "line" => e["line"]}}, else: sc
  end

  defp own_singleton(st, _), do: st

  defp static_case(n, value) do
    Enum.reduce_while(n["conditions"], nil, fn w, _ ->
      tests = Enum.map(w["conditions"], &static_match(&1, value))

      cond do
        true in tests -> {:halt, body_list(w["statements"])}
        :unknown in tests -> {:halt, :unknown}
        true -> {:cont, nil}
      end
    end) || body_list((n["else_clause"] || %{})["statements"])
  end

  defp static_match(%{"type" => "string_node", "unescaped" => s}, v), do: s == v
  defp static_match(%{"type" => "regular_expression_node", "unescaped" => s}, v) do
    if Regex.match?(~r/^[\w -]+$/, s), do: String.contains?(v, s), else: :unknown
  end
  defp static_match(%{"type" => "splat_node", "expression" => %{"type" => "array_node", "elements" => els}}, v) do
    tests = Enum.map(els, &static_match(&1, v))
    cond do
      true in tests -> true
      :unknown in tests -> :unknown
      true -> false
    end
  end
  defp static_match(_, _), do: :unknown

  defp else_stmts(n) do
    case n["subsequent"] || n["else_clause"] || n["consequent"] do
      %{"type" => "else_node", "statements" => st} -> body_list(st)
      %{"type" => "if_node"} = elsif -> unfold_defs([elsif])
      _ -> []
    end
  end

  defp branch_stmts(n) do
    own = body_list(n["statements"])

    alt =
      case n["subsequent"] || n["else_clause"] || n["consequent"] do
        %{"type" => "else_node", "statements" => st} -> body_list(st)
        %{"type" => "if_node"} = elsif -> branch_stmts(elsif)
        _ -> []
      end

    own ++ alt
  end

  defp definition?(%{"type" => t}) when t in ~w(def_node alias_method_node alias_node), do: true
  defp definition?(%{"type" => "call_node", "receiver" => nil, "name" => "alias_method"}), do: true
  defp definition?(st), do: declaration?(st)
end
