defmodule RuBEAM.Lower do
  @moduledoc """
  Compile-time lowering of class-level state and the macros built on it, in the
  spirit of Roundhouse ("no metaprogramming over runtime data"): when a macro's
  arguments are literals, what it would generate at boot is known, so it's
  generated here as plain definitions.

    * `@@x` reads/writes become class-level state of the lexically enclosing
      class or module (`__cvar_get` / `__cvar_set`, kept like class ivars in
      persistent_term). Subclasses see the owner's variable.
    * `mattr_reader/writer/accessor` and `cattr_*` (ActiveSupport) with symbol
      arguments become `def self.x` / `def x` over a `@@x`; `default:` or a
      block sets the initial value.
    * `thread_mattr_*` / `thread_cattr_*`: the same, but per process
      (`__tvar_*`: the process dictionary): a Ruby thread's locals are a
      process's here.
  """

  @adds RuBEAM.Mutation.adds()
  @readers ~w(mattr_reader cattr_reader)
  @writers ~w(mattr_writer cattr_writer)
  @accessors ~w(mattr_accessor cattr_accessor)
  @thread ~w(thread_mattr_reader thread_cattr_reader thread_mattr_writer thread_cattr_writer thread_mattr_accessor thread_cattr_accessor)

  def run(ast) do
    ast = RuBEAM.StaticBodies.run(ast)
    ast = update_in(ast, ["statements"], &(&1 && &1 |> nameless_classes() |> constant_singletons() |> config_accessors() |> config_names([]) |> current_attributes() |> load_hooks()))
    Process.put({__MODULE__, :class_methods}, class_methods_bodies(ast, "Object", %{}))
    ast = update_in(ast, ["statements"], &(&1 && numbered(&1)))
    Process.put({__MODULE__, :superclasses}, written_supers(ast, "Object", %{}))
    Process.put({__MODULE__, :hooks}, ast |> hooks("Object", %{}) |> later_deps())
    Process.put({__MODULE__, :module_names}, module_names(ast, MapSet.new(~w(Enumerable Comparable Kernel))))
    Process.put({__MODULE__, :path_lits}, path_lits(ast, "Object", %{}))
    Process.put({__MODULE__, :spots}, Enum.reduce((ast["statements"] || %{})["body"] || [], %{}, &(class_spots(&1, [], &2) |> then(fn acc -> made_spots(&1, [], acc) end))))
    ast = update_in(ast, ["statements"], &(&1 && reopen_loops(&1)))
    Process.put({__MODULE__, :dm_defs}, [])
    Process.put({__MODULE__, :class_defs}, class_defs(ast))
    Process.put({__MODULE__, :def_counts}, def_counts(ast))
    Process.put({__MODULE__, :def_macros}, def_macros(ast, "Object", %{}))
    Process.put({__MODULE__, :included_defs}, included_defs(ast, "Object", MapSet.new()))
    Process.put({__MODULE__, :included}, %{})
    Process.put({__MODULE__, :mixing}, mixing(ast))
    ast = walk(ast, "Object")

    # hidden methods of computed-name define_methods (see walk/2): on Object, so
    # whichever class the DSL ran on has them
    case Enum.reverse(Process.get({__MODULE__, :dm_defs}, [])) do
      [] -> ast
      defs ->
        l = hd(defs)["line"]
        obj = %{"type" => "class_node", "name" => "Object", "line" => l, "superclass" => nil,
                "constant_path" => %{"type" => "constant_read_node", "name" => "Object", "line" => l},
                "body" => %{"type" => "statements_node", "line" => l, "body" => defs}}
        update_in(ast, ["statements", "body"], &(&1 ++ [obj]))
    end
  end

  # ActionPack's `Config.generate_accessors(self, :a, …)`: readers and writers
  # over `config`, for the instances and for the class
  defp config_accessors(%{"type" => t, "body" => b} = n) when t in ["module_node", "class_node"], do: %{n | "body" => config_accessors(b)}

  defp config_accessors(%{"type" => "statements_node", "body" => stmts} = b) do
    %{b | "body" => Enum.flat_map(stmts, fn
      %{"type" => "call_node", "name" => "generate_accessors", "block" => nil, "receiver" => %{"name" => "Config"},
        "arguments" => %{"arguments" => [%{"type" => "self_node"} | keys]}} = c ->
        src = Enum.map_join(keys, "\n", fn %{"type" => "symbol_node", "unescaped" => k} -> "def #{k} = config[:#{k}]\ndef #{k}=(value)\nconfig[:#{k}] = value\nend" end)

        (src <> "\nmodule ClassMethods\n" <> src <> "\nend")
        |> RuBEAM.Parser.parse_string!("(accessors)")
        |> get_in(["statements", "body"])
        |> reline(c["line"])

      st ->
        [config_accessors(st)]
    end)}
  end

  defp config_accessors(n), do: n

  # `Class.new.include(ActionText::ContentHelper).new`: a class to try a module
  # on. What it's made of is known here, so it's a hidden class with no name,
  # written after the last of those modules' definitions (or, for modules that
  # aren't the program's, before the statement that uses it).
  defp nameless_classes(%{"body" => stmts} = b) when is_list(stmts) do
    classes = Enum.reduce(stmts, %{}, &class_spots(&1, [], &2))
    # (read only when such a class is found: see keeps_state?)
    Process.put({__MODULE__, :all}, stmts)

    {stmts, made} =
      stmts
      |> Enum.with_index()
      |> Enum.map_reduce([], fn {st, i}, made ->
        case nameless(st, [], classes) do
          ^st -> {st, made}
          st -> {st, for(c <- Process.delete({__MODULE__, :nameless}) || [], do: {i, c}) ++ made}
        end
      end)

    for k <- [:all, :stateful], do: Process.delete({__MODULE__, k})
    if made == [], do: b, else: %{b | "body" => place_nameless(stmts, made)}
  end

  defp nameless_classes(b), do: b

  defp subclass_made(%{"type" => "call_node", "name" => "new", "block" => nil, "receiver" => %{"type" => "constant_read_node", "name" => "Class"},
                       "arguments" => %{"arguments" => [base]}} = made, path, classes, once?) do
    with name when name != nil <- full_name(RuBEAM.Compiler.Namespaces.path_name(base), path, classes),
         true <- once? or not keeps_state?(name),
         do: hidden_class(rooted_path(name, made["line"]), [], made["line"]),
         else: (_ -> nil)
  end

  defp subclass_made(_, _, _, _), do: nil

  # Do instances of the class, or of one it inherits from, find something kept by their own
  # class (`self.class.setting`)? Those of two subclasses would each find their own.
  defp keeps_state?(name) do
    {supers, stateful} =
      with nil <- Process.get({__MODULE__, :stateful}) do
        all = Process.get({__MODULE__, :all}, [])
        found = {written_supers(all, "Object", %{}), stateful(all)}
        Process.put({__MODULE__, :stateful}, found)
        found
      end

    was = Process.put({__MODULE__, :superclasses}, supers)
    line = [name | superclass_line(name)]
    if was, do: Process.put({__MODULE__, :superclasses}, was), else: Process.delete({__MODULE__, :superclasses})
    Enum.any?(line, &(&1 in stateful))
  end

  # the classes whose body, or a module they extend or include, has a class method that
  # writes an ivar, `inherited`, or a class_attribute
  defp stateful(all) do
    table = kept_facts(all, "Object", %{})
    for {name, _} <- table, class_state?(name, table, []), into: MapSet.new(), do: name
  end

  # for each class and module: does its own class (own) or its objects (objects) keep
  # something, and the modules it extends and includes, each with where that's written
  defp kept_facts(%{"type" => t} = n, owner, acc) when t in ["class_node", "module_node"] do
    full = scoped(owner, RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || n["name"])
    stmts = (n["body"] && n["body"]["body"]) || []
    kept_facts(stmts, full, Enum.reduce(stmts, note(acc, full, []), &kept_fact(&1, full, &2)))
  end

  # (`Base.extend(Settings)`, outside the class)
  defp kept_facts(%{"type" => "call_node", "name" => t, "receiver" => %{"type" => r} = c} = n, owner, acc)
       when t in ["extend", "include"] and r in ["constant_read_node", "constant_path_node"] do
    name = RuBEAM.Compiler.Namespaces.path_name(c)
    note(acc, name, for(m <- module_args(n), do: {if(t == "extend", do: :extends, else: :includes), {owner, m}}))
  end

  defp kept_facts(list, owner, acc) when is_list(list), do: Enum.reduce(list, acc, &kept_facts(&1, owner, &2))
  defp kept_facts(%{} = n, owner, acc), do: Enum.reduce(Map.values(n), acc, &kept_facts(&1, owner, &2))
  defp kept_facts(_, _owner, acc), do: acc

  defp kept_fact(st, full, acc) do
    case st do
      %{"type" => "singleton_class_node"} ->
        inner = (st["body"] && st["body"]["body"]) || []

        # (`inherited` runs once for the hidden class, as the program starts)
        own = writes_ivar?(st) or calls?(st, ~w(attr_accessor attr_writer)) or Enum.any?(inner, &match?(%{"type" => "def_node", "name" => "inherited"}, &1))
        note(acc, full, [own: own] ++ for(%{"name" => "include", "receiver" => nil} = c <- inner, m <- module_args(c), do: {:extends, {full, m}}))

      %{"type" => "def_node", "name" => hook, "receiver" => %{"type" => "self_node"}} when hook in ["included", "extended"] ->
        note(acc, full, hook_facts(st, full, if(hook == "included", do: :own, else: :objects)))

      %{"type" => "def_node", "name" => name, "receiver" => %{"type" => "self_node"}} ->
        note(acc, full, own: name == "inherited" or writes_ivar?(st))

      %{"type" => "def_node", "receiver" => nil} ->
        note(acc, full, objects: st["name"] == "inherited" or writes_ivar?(st))

      %{"type" => "call_node", "name" => "class_attribute", "receiver" => nil} ->
        note(acc, full, own: true)

      %{"type" => "call_node", "name" => a, "receiver" => nil} when a in ["attr_accessor", "attr_writer"] ->
        note(acc, full, objects: true)

      %{"type" => "call_node", "name" => t, "receiver" => nil} when t in ["extend", "include"] ->
        note(acc, full, for(m <- module_args(st), do: {if(t == "extend", do: :extends, else: :includes), {full, m}}))

      # a concern's
      %{"type" => "call_node", "name" => "included", "receiver" => nil, "block" => %{}} ->
        note(acc, full, hook_facts(st["block"], full, :own))

      %{"type" => "call_node", "name" => "class_methods", "receiver" => nil, "block" => %{}} ->
        note(acc, full, own: writes_ivar?(st["block"]) or calls?(st["block"], ~w(attr_accessor attr_writer)))

      %{"type" => "module_node", "name" => "ClassMethods"} ->
        note(acc, full, extends: {full, "ClassMethods"})

      _ ->
        acc
    end
  end

  # what an `included` or `extended` hook does to the class
  defp hook_facts(body, full, kind) do
    keeps = calls?(body, ~w(class_attribute instance_variable_set)) or singleton_state?(body)
    [{kind, keeps} | for(c <- calls_of(body, "extend"), m <- module_args(c), do: {:extends, {full, m}})]
  end

  defp singleton_state?(%{"type" => "singleton_class_node"} = n), do: writes_ivar?(n) or calls?(n, ~w(attr_accessor attr_writer))
  defp singleton_state?(%{} = n), do: Enum.any?(Map.values(n), &singleton_state?/1)
  defp singleton_state?(l) when is_list(l), do: Enum.any?(l, &singleton_state?/1)
  defp singleton_state?(_), do: false

  defp calls_of(%{"type" => "call_node", "name" => name} = n, name), do: [n | calls_of(Map.delete(n, "type"), name)]
  defp calls_of(%{} = n, name), do: Enum.flat_map(Map.values(n), &calls_of(&1, name))
  defp calls_of(l, name) when is_list(l), do: Enum.flat_map(l, &calls_of(&1, name))
  defp calls_of(_, _), do: []

  defp module_args(%{"arguments" => %{"arguments" => args}}), do: for(a <- args, name = RuBEAM.Compiler.Namespaces.path_name(a), do: name)
  defp module_args(_), do: []

  defp note(acc, full, facts) do
    was = Map.get(acc, full, %{own: false, objects: false, extends: [], includes: []})

    Map.put(acc, full, Enum.reduce(facts, was, fn
      {k, v}, f when k in [:own, :objects] -> Map.update!(f, k, &(&1 or v))
      {k, v}, f -> Map.update!(f, k, &[v | &1])
    end))
  end

  defp class_state?(name, table, seen) do
    f = table[name]

    f != nil and name not in seen and
      (f.own or Enum.any?(f.extends, &object_state?(written_module(&1, table), table, [])) or
         Enum.any?(f.includes, &class_state?(written_module(&1, table), table, [name | seen])))
  end

  defp object_state?(name, table, seen) do
    f = table[name]
    f != nil and name not in seen and (f.objects or Enum.any?(f.includes, &object_state?(written_module(&1, table), table, [name | seen])))
  end

  defp written_module({owner, name}, table) do
    scopes = if owner == "Object", do: [], else: owner |> String.split("::") |> Enum.scan(&(&2 <> "::" <> &1)) |> Enum.reverse()
    Enum.find(Enum.map(scopes, &(&1 <> "::" <> name)) ++ [String.trim_leading(name, "::")], &is_map_key(table, &1))
  end

  defp writes_ivar?(%{"type" => "instance_variable_" <> rest} = n), do: String.ends_with?(rest, "write_node") or writes_ivar?(Map.delete(n, "type"))
  defp writes_ivar?(%{} = n), do: Enum.any?(Map.values(n), &writes_ivar?/1)
  defp writes_ivar?(l) when is_list(l), do: Enum.any?(l, &writes_ivar?/1)
  defp writes_ivar?(_), do: false

  defp calls?(%{"type" => "call_node", "name" => name} = n, names), do: name in names or calls?(Map.delete(n, "type"), names)
  defp calls?(%{} = n, names), do: Enum.any?(Map.values(n), &calls?(&1, names))
  defp calls?(l, names) when is_list(l), do: Enum.any?(l, &calls?(&1, names))
  defp calls?(_, _), do: false

  # A reference to it; the class is written by nameless_classes. (One that only tries a
  # module on is like an object's own, `+…+`: its object's `class` is just the name between.
  # A subclass is a class like others, whose class methods are asked for.)
  defp hidden_class(superclass, included, l) do
    name = "#<Class:0x#{String.pad_leading(RuBEAM.Fresh.id(l), 16, "0")}>"
    name = if superclass && included == [], do: name, else: "+" <> name <> "+"
    ref = %{"type" => "constant_path_node", "parent" => nil, "name" => name, "line" => l}

    include = %{"type" => "call_node", "receiver" => nil, "name" => "include", "block" => nil, "line" => l,
                "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => included}}

    cls = %{"type" => "class_node", "name" => name, "constant_path" => ref, "superclass" => superclass, "line" => l, "__hidden" => true,
            "body" => %{"type" => "statements_node", "line" => l, "body" => if(included == [], do: [], else: [include])}}

    Process.put({__MODULE__, :nameless}, [cls | Process.get({__MODULE__, :nameless}, [])])
    ref
  end

  defp place_nameless(stmts, made) do
    spots = stmts |> Enum.with_index() |> Enum.map(fn {st, i} -> {i, class_spots(st, [], %{})} end)

    at =
      Enum.group_by(made, fn {i, c} ->
        used = for m <- List.wrap(c["superclass"]) ++ for(%{"arguments" => %{"arguments" => ms}} <- c["body"]["body"], m <- ms, do: m), do: String.trim_leading(RuBEAM.Compiler.Namespaces.path_name(m), "::")
        spots |> Enum.filter(fn {_, s} -> Enum.any?(used, &is_map_key(s, &1)) end) |> Enum.map(&(elem(&1, 0) + 1)) |> Enum.max(fn -> i end)
      end, &elem(&1, 1))

    (Enum.with_index(stmts) ++ [{nil, length(stmts)}])
    |> Enum.flat_map(fn {st, i} -> Enum.reverse(at[i] || []) ++ if(st, do: [st], else: []) end)
  end

  defp nameless(%{"type" => t, "body" => b} = n, path, classes) when t in ["class_node", "module_node"],
    do: %{n | "body" => nameless(b, path ++ [RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || "?"], classes)}

  defp nameless(%{"type" => "call_node", "name" => "include", "block" => nil, "arguments" => %{"arguments" => [_ | _] = mods},
                  "receiver" => %{"type" => "call_node", "name" => "new", "block" => nil, "receiver" => %{"type" => "constant_read_node", "name" => "Class"}} = made} = n, path, classes) do
    supers = (made["arguments"] || %{})["arguments"] || []
    names = Enum.map(supers ++ mods, &full_name(RuBEAM.Compiler.Namespaces.path_name(&1), path, classes))

    if length(supers) < 2 and nil not in names do
      {above, included} = Enum.split(Enum.map(names, &rooted_path(&1, n["line"])), length(supers))
      hidden_class(List.first(above), included, n["line"])
    else
      n
    end
  end

  # `Class.new(Base).new(x)`, and `@renderer ||= Class.new(ActionController::Base).renderer`
  # (ActionText::Rendering): one hidden class for however many times it runs, which can't
  # be told apart when only instances are made, or when it runs once: when a class or a
  # module keeps it, that is. An object's `@it ||=` runs once for each, so it's like the
  # first. Instances may tell by what their class keeps: that isn't done. (Others raise.)
  defp nameless(%{"type" => "call_node", "name" => "new", "receiver" => %{"type" => "call_node", "name" => "new"} = made} = n, path, classes) do
    n = Map.new(n, fn {k, v} -> {k, if(k == "receiver", do: v, else: nameless(v, path, classes))} end)
    %{n | "receiver" => subclass_made(made, path, classes, false) || nameless(made, path, classes)}
  end

  defp nameless(%{"type" => t, "value" => %{"type" => "call_node", "receiver" => %{} = made} = v} = n, path, classes)
       when t in ["instance_variable_or_write_node", "class_variable_or_write_node", "constant_or_write_node"] do
    once? = t != "instance_variable_or_write_node" or Process.get({__MODULE__, :of_object}) != true

    case subclass_made(made, path, classes, once?) do
      nil -> Map.new(n, fn {k, v} -> {k, nameless(v, path, classes)} end)
      ref -> %{n | "value" => Map.new(v, fn {k, x} -> {k, if(k == "receiver", do: ref, else: nameless(x, path, classes))} end)}
    end
  end

  # (an instance method's `@x` is each object's; a class' and a module's own are kept once)
  defp nameless(%{"type" => t} = n, path, classes) when t in ["def_node", "singleton_class_node"] do
    of_object? = t == "def_node" and n["receiver"] == nil and List.last(path) != "ClassMethods" and Process.get({__MODULE__, :of_object}) != :singleton
    was = Process.put({__MODULE__, :of_object}, if(of_object?, do: true, else: :singleton))
    n = Map.new(n, fn {k, v} -> {k, nameless(v, path, classes)} end)
    if was, do: Process.put({__MODULE__, :of_object}, was), else: Process.delete({__MODULE__, :of_object})
    n
  end

  defp nameless(%{} = n, path, classes), do: Map.new(n, fn {k, v} -> {k, nameless(v, path, classes)} end)
  defp nameless(l, path, classes) when is_list(l), do: Enum.map(l, &nameless(&1, path, classes))
  defp nameless(n, _, _), do: n

  # a constant's full name from where it's written, or nil for a computed one
  defp full_name(nil, _, _), do: nil
  defp full_name("::" <> name, _, _), do: name
  defp full_name(name, path, classes), do: Enum.find(Enum.map(length(path)..0//-1, &Enum.join(Enum.take(path, &1) ++ [name], "::")), name, &is_map_key(classes, &1))

  # `Null = Object.new; def Null.complete!; end` (Active Support's
  # ExecutionWrapper): a constant's object with methods of its own is made of a
  # hidden class with them, as one that's extended is (Compiler.Extends)
  defp constant_singletons(%{"body" => stmts} = b) do
    Process.put({__MODULE__, :hook_classes}, Enum.reduce(stmts, %{}, &class_spots(&1, [], &2)))
    constant_singletons(b, [])
  end

  defp constant_singletons(%{"type" => "statements_node", "body" => stmts} = b, path) do
    of = fn
      # (the parser reads `def X.m` as `def self.m`, and keeps the name)
      %{"type" => "def_node", "receiver" => %{"type" => "self_node", "const" => c}} -> c
      _ -> nil
    end

    stmts = Enum.flat_map(stmts, &tapped_singletons/1)

    made =
      for %{"type" => "constant_write_node", "name" => c, "value" => v} <- stmts,
          %{"type" => "call_node", "name" => "new", "receiver" => %{"type" => "constant_read_node"}} <- [unfrozen(v)],
          do: c

    given = stmts |> Enum.group_by(of) |> Map.take(made)

    stmts =
      Enum.flat_map(stmts, fn
        %{"type" => "constant_write_node", "name" => c, "value" => value, "line" => l} = w when is_map_key(given, c) ->
          %{"receiver" => on} = v = unfrozen(value)
          classes = Process.get({__MODULE__, :hook_classes})
          of = Enum.find(Enum.map(length(path)..0//-1, &Enum.join(Enum.take(path, &1) ++ [on["name"]], "::")), on["name"], &is_map_key(classes, &1))
          name = "+#{of}+" <> Enum.join(path ++ [c], "::")
          ref = %{"type" => "constant_path_node", "parent" => nil, "name" => name, "line" => l}

          [%{"type" => "class_node", "name" => name, "constant_path" => ref, "superclass" => if(on["name"] != "Object", do: on), "line" => l, "__hidden" => true,
             "body" => %{"type" => "statements_node", "line" => l, "body" => Enum.map(given[c], &%{&1 | "receiver" => nil})}},
           %{w | "value" => if(value == v, do: %{v | "receiver" => ref}, else: %{value | "receiver" => %{v | "receiver" => ref}})}]

        st ->
          if is_map_key(given, of.(st)), do: [], else: [constant_singletons(st, path)]
      end)

    %{b | "body" => stmts}
  end

  defp constant_singletons(%{"type" => t, "body" => %{} = b} = n, path) when t in ["class_node", "module_node"],
    do: %{n | "body" => constant_singletons(b, path ++ [RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || "?"])}

  defp constant_singletons(n, _), do: n

  defp unfrozen(%{"type" => "call_node", "name" => "freeze", "receiver" => %{} = v, "arguments" => nil, "block" => nil}), do: v
  defp unfrozen(v), do: v

  # `X = Object.new.tap { |x| def x.inspect = "…" }.freeze` (ruby_llm): the same, written with a block
  # (`tap` is a `__rubeam_tap` by now, whose block ends with its variable: RuBEAM.Desugar)
  defp tapped_singletons(%{"type" => "constant_write_node", "name" => c, "value" => value} = w) do
    with %{"type" => "call_node", "name" => "__rubeam_tap", "receiver" => %{"type" => "call_node", "name" => "new", "block" => nil} = v,
           "block" => %{"type" => "block_node", "parameters" => ps, "body" => %{"body" => [_ | _] = body}}} <- unfrozen(value),
         [var] <- block_param_names(ps),
         {[_ | _] = body, [%{"type" => "local_variable_read_node", "name" => ^var}]} <- Enum.split(body, -1),
         true <- Enum.all?(body, &match?(%{"__value_def" => {^var, _}}, &1)) do
      defs = for %{"__value_def" => {_, d}} <- body, do: %{d | "receiver" => %{"type" => "self_node", "line" => d["line"], "const" => c}}
      [%{w | "value" => if(unfrozen(value) == value, do: v, else: %{value | "receiver" => v})} | defs]
    else
      _ -> [w]
    end
  end

  defp tapped_singletons(st), do: [st]

  # `options = app.config.action_text` in code that runs as the app starts is a
  # short name for that setting, which `options.editor = :x` changes. As a value
  # it would be a copy, and the change lost, so the name's uses are the setting
  # itself. (Only a name given once, before it's used.)
  defp config_names(%{"type" => "call_node", "name" => m, "block" => %{"type" => "block_node", "body" => %{"type" => "statements_node"} = b} = blk} = n, path)
       when m in ["initializer", "after_initialize", "before_initialize", "before_configuration", "to_prepare", "on_load", "configure"],
       do: %{n | "block" => %{blk | "body" => b |> named_configs(path) |> config_names(path)}}

  defp config_names(%{"type" => "call_node", "name" => "__native__",
                      "arguments" => %{"arguments" => [%{"unescaped" => "Startup"} = s, a, l, %{"type" => "lambda_node", "body" => %{"type" => "statements_node"} = b} = f]} = args} = n, path),
       do: %{n | "arguments" => %{args | "arguments" => [s, a, l, %{f | "body" => b |> named_configs(path) |> config_names(path)}]}}

  defp config_names(%{"type" => t, "body" => b} = n, path) when t in ["module_node", "class_node"],
    do: %{n | "body" => config_names(b, path ++ [RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || "?"])}

  defp config_names(%{"type" => "statements_node", "body" => b} = n, path), do: %{n | "body" => config_names(b, path)}

  # (an initializer an engine has only `if` a library does something: Lexxy's)
  defp config_names(%{"type" => t} = n, path) when t in ["if_node", "unless_node", "else_node"],
    do: Map.new(n, fn {k, v} -> {k, if(k in ["statements", "subsequent", "else_clause"], do: config_names(v, path), else: v)} end)

  defp config_names(l, path) when is_list(l), do: Enum.map(l, &config_names(&1, path))
  defp config_names(n, _), do: n

  defp named_configs(%{"body" => stmts} = b, path) do
    Enum.reduce(stmts, b, fn
      %{"type" => "local_variable_write_node", "name" => name, "value" => v} = st, b ->
        named = collect(b, fn
          %{"type" => t, "name" => ^name} when is_binary(t) -> if(t != "local_variable_read_node" and String.starts_with?(t, "local_variable_") or String.ends_with?(t, "_parameter_node"), do: name)
          _ -> nil
        end)

        # (`config` alone is asked of self, which is another in a hook's block,
        # `ar_config = config.active_record` in Active Record's railtie: there
        # it's the railtie's by name. What's before the write can't have used it)
        in_hook = if own_config?(v), do: collect(b, fn
          %{"type" => "call_node", "name" => m, "block" => %{} = blk} when m in ["on_load", "class_eval", "module_eval", "instance_eval", "class_exec", "instance_exec"] ->
            if refs_local?(blk, name), do: name

          _ -> nil
        end), else: []

        if setting?(v) and length(named) == 1 and (in_hook == [] or path != []),
          do: %{b | "body" => b["body"] |> Enum.reject(&(&1 === st)) |> put_local(name, if(in_hook == [], do: v, else: config_of(v, path)))},
          else: b

      _, b ->
        b
    end)
  end

  defp config_of(%{"receiver" => nil} = c, path), do: %{c | "receiver" => rooted_path(Enum.join(path, "::"), c["line"])}
  defp config_of(%{"receiver" => r} = c, path), do: %{c | "receiver" => config_of(r, path)}

  defp own_config?(%{"type" => "call_node", "name" => "config", "receiver" => nil}), do: true
  defp own_config?(%{"type" => "call_node", "receiver" => r}), do: own_config?(r)
  defp own_config?(_), do: false

  # `app.config.x`, `config.x.y`, `Rails.application.config.x`, `Rails.application.config`
  defp setting?(%{"type" => "call_node", "name" => "config", "receiver" => %{"type" => "call_node", "name" => "application", "receiver" => %{"name" => "Rails"}}, "arguments" => nil, "block" => nil}), do: true
  defp setting?(%{"type" => "call_node", "name" => "configuration", "receiver" => %{"type" => "constant_read_node", "name" => "Rails"}, "arguments" => nil, "block" => nil}), do: true

  defp setting?(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => "call_node"} = r, "arguments" => nil, "block" => nil}),
    do: String.match?(m, ~r/\A[a-z_]\w*\z/) and (setting?(r) or (r["name"] == "config" and r["arguments"] == nil and (r["receiver"] == nil or r["receiver"]["type"] == "local_variable_read_node")))

  defp setting?(_), do: false

  defp put_local(%{"type" => "local_variable_read_node", "name" => name}, name, v), do: v
  defp put_local(%{} = n, name, v), do: Map.new(n, fn {k, x} -> {k, put_local(x, name, v)} end)
  defp put_local(l, name, v) when is_list(l), do: Enum.map(l, &put_local(&1, name, v))
  defp put_local(x, _, _), do: x

  # `class Current < ActiveSupport::CurrentAttributes; attribute :user, …`: the
  # methods Rails makes from strings, from the same names here. The attributes'
  # are in a module the class includes, for its own `def user=(value); super`;
  # the class has each of its instance's public methods.
  defp current_attributes(%{"type" => "statements_node", "body" => stmts} = b) do
    supers = Enum.reduce(stmts, %{}, &superclasses(&1, [], &2))
    names = current_classes(supers, MapSet.new(["ActiveSupport::CurrentAttributes"]))
    if MapSet.size(names) == 1, do: b, else: %{b | "body" => Enum.map(stmts, &current_class(&1, [], names))}
  end

  defp current_attributes(other), do: other

  defp superclasses(%{"type" => t, "body" => body} = n, path, acc) when t in ["class_node", "module_node"] do
    path = path ++ [RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || "?"]
    sup = n["superclass"] && RuBEAM.Compiler.Namespaces.path_name(n["superclass"])
    acc = if sup, do: Map.put(acc, Enum.join(path, "::"), {sup, path}), else: acc
    Enum.reduce((body && body["body"]) || [], acc, &superclasses(&1, path, &2))
  end

  defp superclasses(_, _, acc), do: acc

  defp current_classes(supers, found) do
    more =
      for {name, {sup, path}} <- supers, name not in found,
          Enum.any?(0..(length(path) - 1), &(Enum.join(Enum.take(path, &1) ++ [String.trim_leading(sup, "::")], "::") in found)),
          into: found, do: name

    if more == found, do: found, else: current_classes(supers, more)
  end

  defp current_class(%{"type" => t, "body" => %{"type" => "statements_node", "body" => stmts} = b} = n, path, names) when t in ["class_node", "module_node"] do
    path = path ++ [RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || "?"]
    full = Enum.join(path, "::")
    stmts = Enum.map(stmts, &current_class(&1, path, names))
    stmts = if full != "ActiveSupport::CurrentAttributes" and full in names, do: with_attributes(stmts, n["line"]), else: stmts
    %{n | "body" => %{b | "body" => stmts}}
  end

  defp current_class(n, _, _), do: n

  # (what CurrentAttributes' class has itself, or a class does: not replaced)
  @current_own ~w(initialize instance attribute set reset defaults defaults= resets before_reset after_reset clear_all)

  defp with_attributes(stmts, line) do
    attributes =
      Enum.flat_map(stmts, fn
        %{"type" => "call_node", "receiver" => nil, "name" => "attribute", "arguments" => %{"arguments" => args}} ->
          for %{"type" => t, "unescaped" => a} when t in ["symbol_node", "string_node"] <- args, do: a

        _ ->
          []
      end)

    own = for %{"type" => "def_node", "receiver" => %{"type" => "self_node"}, "name" => m} <- stmts, do: m

    {publics, _} =
      Enum.flat_map_reduce(stmts, true, fn
        %{"type" => "call_node", "receiver" => nil, "name" => v, "arguments" => nil}, _ when v in ["private", "protected", "public"] -> {[], v == "public"}
        %{"type" => "def_node", "receiver" => nil, "name" => m}, true -> {[m], true}
        _, public? -> {[], public?}
      end)

    readers = attributes -- own
    writers = Enum.map(attributes, &(&1 <> "=")) -- own
    others = Enum.reject(Enum.uniq(publics), &(&1 in own or &1 in readers or &1 in writers or &1 in @current_own or RuBEAM.MethodTables.class?(&1) or not String.match?(&1, ~r/\A[a-z_]\w*[?!=]?\z/)))

    src =
      if(attributes == [], do: "", else: "module AttributeMethods__\n" <> Enum.map_join(attributes, "", &"def #{&1} = @attributes[:#{&1}]\ndef #{&1}=(value)\n@attributes[:#{&1}] = value\nend\n") <> "end\ninclude AttributeMethods__\n") <>
        Enum.map_join(readers, "", &"def self.#{&1} = instance.#{&1}\n") <>
        Enum.map_join(writers ++ others, "", fn m ->
          if String.ends_with?(m, "="), do: "def self.#{m}(value)\ninstance.#{String.trim_trailing(m, "=")} = value\nend\n", else: "def self.#{m}(...) = instance.#{m}(...)\n"
        end)

    (src |> RuBEAM.Parser.parse_string!("(attribute)") |> get_in(["statements", "body"]) |> Kernel.||([]) |> reline(line)) ++ stmts
  end

  # `ActiveSupport.on_load(:action_view) { include X; … }`, where a class runs
  # those hooks (`run_load_hooks(:action_view, self)`): a hook that declares
  # something reopens the class. It goes after the class's definition or where
  # it's written, whichever is later, as at run time.
  defp load_hooks(%{"type" => "statements_node", "body" => stmts} = b) do
    types = Enum.reduce(stmts, %{}, &class_spots(&1, [], &2))
    classes = types |> Map.keys() |> MapSet.new()
    Process.put({__MODULE__, :hook_classes}, types)
    # (where each is first defined: `if defined?(Rails::Railtie)` asks what is by then)
    first = stmts |> Enum.with_index() |> Enum.reduce(%{}, fn {st, i}, acc -> Map.merge(Map.new(class_spots(st, [], %{}), &{elem(&1, 0), i}), acc) end)

    sites =
      stmts
      |> Enum.with_index()
      |> Enum.reduce(%{}, fn {st, i}, acc ->
        Enum.reduce(hook_sites(st, [], classes), acc, fn {hook, c}, acc -> Map.update(acc, hook, [{c, i}], &(&1 ++ [{c, i}])) end)
      end)

    {stmts, moved} =
      stmts
      |> Enum.with_index()
      |> Enum.map_reduce([], fn {st, i}, moved ->
        Process.put({__MODULE__, :defined_by_now}, &(is_map_key(first, &1) and first[&1] < i))
        {st, found} = take_hooks(st, [], sites)
        {defined, found} = Enum.split_with(found, &(elem(&1, 0) == :defined))
        {placed, found} = Enum.split_with(found, &(elem(&1, 0) == :placed))
        {given, found} = Enum.split_with(found, &(elem(&1, 0) == :visibility))
        Process.put({__MODULE__, :visibility}, Process.get({__MODULE__, :visibility}, []) ++ Enum.map(given, &elem(&1, 1)))
        {mixed, found} = Enum.split_with(found, &(elem(&1, 0) == :mixed))

        # An initializer's hook, written before the class that runs it: its modules go
        # into the class right before that (`run_load_hooks(:action_controller_api, self)`),
        # where the rest of the hook finds them (`helper_method :x` after `include
        # ActionController::Helpers`, Jbuilder's). If they're defined by then: or it's reopened
        {within, after_it} =
          for({:mixed, hook, given, names, reopen} <- mixed, {c, at} <- hook_classes(sites, hook), do: {hook, given, names, reopen, c, at})
          |> Enum.split_with(fn {hook, given, names, _, c, at} ->
            is_binary(hook) and i < at and Enum.all?(names, &(is_map_key(first, &1) and first[&1] < at)) and
              (fn st -> before_hooks(st, {c, hook, given}, []) != st end).(Enum.at(stmts, at))
          end)

        Process.put({__MODULE__, :within}, Process.get({__MODULE__, :within}, []) ++ for({hook, given, _, _, c, at} <- within, do: {at, {c, hook, given}}))
        # ({hook, class}: only when that's the class it runs on)
        new = for {hook, reopen} <- found, {c, at} <- hook_classes(sites, hook), node = reopen.(c), uniq: true, do: {max(i, at), node}
        new = Enum.map(defined, fn {_, node} -> {i, node} end) ++ Enum.map(placed, fn {_, names, node} -> {names |> Enum.map(&Map.get(first, &1, i)) |> Enum.max() |> max(i), node} end) ++
          for({_, _, _, reopen, c, at} <- after_it, node = reopen.(c), uniq: true, do: {max(i, at), node}) ++ new
        {st, moved ++ new}
      end)

    within = Enum.group_by(Process.delete({__MODULE__, :within}) || [], &elem(&1, 0), &elem(&1, 1))
    stmts = if within == %{}, do: stmts, else: for({st, i} <- Enum.with_index(stmts), do: Enum.reduce(Map.get(within, i, []), st, &before_hooks(&2, &1, [])))
    moved = delivery_settings(stmts, first) ++ moved
    stmts = with_visibility(stmts, Enum.group_by(Process.delete({__MODULE__, :visibility}) || [], &elem(&1, 0), &elem(&1, 1)), [])
    by_pos = Enum.group_by(moved, &elem(&1, 0), &elem(&1, 1))
    %{b | "body" => stmts |> Enum.with_index() |> Enum.flat_map(fn {st, i} -> [st | Map.get(by_pos, i, [])] end)}
  end

  defp load_hooks(other), do: other

  # the class `name` with `given` before its `run_load_hooks(:hook, …)`
  defp before_hooks(%{"type" => t, "body" => %{"body" => stmts} = b} = n, {name, hook, given} = what, path) when t in ["class_node", "module_node"] do
    path = path ++ [RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || "?"]
    own? = Enum.join(path, "::") == name

    stmts =
      Enum.flat_map(stmts, fn
        %{"type" => "call_node", "name" => "run_load_hooks", "arguments" => %{"arguments" => [%{"unescaped" => ^hook} | _]}} = c when own? -> given ++ [c]
        st -> [before_hooks(st, what, path)]
      end)

    %{n | "body" => %{b | "body" => stmts}}
  end

  defp before_hooks(st, _, _), do: st

  # `add_delivery_method :resend, Resend::Mailer` (a gem's, in a hook or an initializer) declares
  # resend_settings as the program starts: declared in ActionMailer::Base, for each name given
  defp delivery_settings(stmts, %{"ActionMailer::Base" => at}) do
    case stmts |> Enum.reduce([], &delivery_names/2) |> Enum.uniq() |> Enum.reverse() do
      [] ->
        []

      names ->
        body = names |> Enum.map_join("\n", &"class_attribute :#{&1}_settings")
        code = "class ::ActionMailer::Base\n#{body}\nend" |> RuBEAM.Parser.parse_string!("(delivery methods)") |> Map.fetch!("statements") |> Map.fetch!("body")
        Enum.map(code, &{at, &1})
    end
  end

  defp delivery_settings(_, _), do: []

  defp delivery_names(%{"type" => "def_node"}, acc), do: acc

  defp delivery_names(%{"type" => "call_node", "name" => "add_delivery_method", "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => name} | _]}}, acc)
       when name not in ["smtp", "file", "sendmail", "test"],
       do: [name | acc]

  defp delivery_names(%{} = n, acc), do: Enum.reduce(n, acc, fn {_, v}, acc -> delivery_names(v, acc) end)
  defp delivery_names(l, acc) when is_list(l), do: Enum.reduce(l, acc, &delivery_names/2)
  defp delivery_names(_, acc), do: acc

  defp hook_classes(sites, {hook, class}), do: for({^class, _} = s <- Enum.uniq(sites[hook]), do: s)
  defp hook_classes(sites, hook), do: Enum.uniq(sites[hook])

  defp class_spots(%{"type" => t} = n, path, acc) when t in ["class_node", "module_node"] do
    path = path ++ [RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || "?"]
    acc = Map.put_new(acc, Enum.join(path, "::"), t)
    Enum.reduce((n["body"] && n["body"]["body"]) || [], acc, &class_spots(&1, path, &2))
  end

  defp class_spots(_, _, acc), do: acc

  # (`Point = Struct.new(:x)`, `Plain = Class.new(Base) do … end`)
  defp made_spots(%{"type" => t} = n, path, acc) when t in ["class_node", "module_node"] do
    path = path ++ [RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || "?"]
    Enum.reduce((n["body"] && n["body"]["body"]) || [], acc, &made_spots(&1, path, &2))
  end

  defp made_spots(%{"type" => "constant_write_node", "name" => name, "value" => %{"type" => "call_node", "name" => m, "receiver" => %{"type" => t, "name" => c}}}, path, acc)
       when {c, m} in [{"Class", "new"}, {"Struct", "new"}, {"Data", "define"}, {"Module", "new"}] and t in ["constant_read_node", "constant_path_node"],
       do: Map.put_new(acc, Enum.join(path ++ [name], "::"), if(c == "Module", do: "module_node", else: "class_node"))

  defp made_spots(_, _, acc), do: acc

  defp hook_sites(%{"type" => t, "body" => b} = n, path, classes) when t in ["class_node", "module_node"],
    do: Enum.flat_map((b && b["body"]) || [], &hook_sites(&1, path ++ [RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || "?"], classes))

  defp hook_sites(%{"type" => "call_node", "name" => "run_load_hooks", "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => hook}, base]}}, path, classes) do
    case base do
      %{"type" => "self_node"} ->
        [{hook, Enum.join(path, "::")}]

      _ ->
        name = RuBEAM.Compiler.Namespaces.path_name(base)
        full = name && Enum.find(Enum.map(length(path)..0//-1, &Enum.join(Enum.take(path, &1) ++ [name], "::")), &MapSet.member?(classes, &1))
        if full, do: [{hook, full}], else: []
    end
  end

  defp hook_sites(_, _, _), do: []

  # {the statement without the hooks that declare, [{hook, fn class -> reopening} | {:defined, class or module}]}
  defp take_hooks(%{"type" => "call_node", "name" => "on_load", "block" => %{"type" => "block_node", "parameters" => nil, "body" => %{"body" => body}},
                    "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => hook}]}} = n, path, sites) do
    if is_map_key(sites, hook) and Enum.any?(body, &declares?/1) do
      l = n["line"]
      # (a class in a block is defined where the block is written, not in the class the hook runs on)
      {defs, body} = Enum.split_with(body, &(&1["type"] in ["class_node", "module_node"]))

      within = fn node ->
        Enum.reduce(Enum.reverse(path), node, fn outer, inner ->
          %{Map.take(outer, ["type", "name", "constant_path", "line", "superclass"]) | "superclass" => nil}
          |> Map.put("body", %{"type" => "statements_node", "line" => l, "body" => [inner]})
        end)
      end

      reopen = fn c ->
        # (ActiveJob::Continuable, a module, runs hooks too)
        type = Map.get(Process.get({__MODULE__, :hook_classes}), c, "class_node")
        within.(%{"type" => type, "line" => l, "name" => c |> String.split("::") |> List.last(), "superclass" => nil,
                  "constant_path" => rooted_path(c, l), "body" => %{"type" => "statements_node", "line" => l, "body" => body}})
      end

      {%{"type" => "nil_node", "line" => l}, Enum.map(defs, &{hook, fn _ -> within.(&1) end}) ++ if(body == [], do: [], else: [{hook, reopen}])}
    else
      {n, []}
    end
  end

  defp take_hooks(%{"type" => t, "body" => %{"type" => "statements_node", "body" => stmts} = b} = n, path, sites) when t in ["class_node", "module_node"] do
    {stmts, found} = Enum.map_reduce(stmts, [], fn st, acc -> {st, f} = take_hooks(st, path ++ [Map.put_new(n, "superclass", nil)], sites); {st, acc ++ f} end)
    {%{n | "body" => %{b | "body" => stmts}}, found}
  end

  # `initializer "x" do ActiveSupport.on_load(:active_storage_blob) { def … } end`
  # (Action Text's engine): methods can only be added by reopening. The block's
  # variables aren't there then, so a hook using one stays. So do modules named by
  # a constant (`include ActiveStorage::Attached::Model`): models' bodies run when
  # the program loads, before the initializers, and need them. The same in
  # `config.after_initialize do … end` (Propshaft's railtie)
  defp take_hooks(%{"type" => "call_node", "receiver" => on, "name" => name, "block" => %{"type" => "block_node", "body" => %{"body" => stmts} = b} = blk} = n, path, sites)
       when (name == "initializer" and on == nil) or (name == "after_initialize" and :erlang.map_get("name", on) == "config") do
    {stmts, found} =
      stmts
      |> Enum.flat_map(&each_hook/1)
      |> after_guards()
      |> Enum.map_reduce([], fn
        %{"type" => "call_node", "name" => "on_load", "block" => %{"parameters" => ps, "body" => %{"body" => body} = b} = blk} = st, acc ->
          {st, body, acc} = take_sent(st, body |> Enum.flat_map(&settled/1), path, sites, acc)
          {mixins, rest} = Enum.split_with(body, &(named_mixin?(&1) or singleton_mixin?(&1)))

          cond do
            mixins != [] and ps == nil and is_map_key(sites, hook_name(st)) and not Enum.any?(rest, &(&1["type"] in ["def_node", "class_node", "module_node"])) ->
              given = Enum.map(mixins, &hook_mixin(&1, path))
              {_, f} = take_hooks(%{st | "block" => %{blk | "body" => %{b | "body" => given}}}, path, sites)
              names = for c <- mixins, m <- rooted_mixin(%{c | "receiver" => nil}, path)["arguments"]["arguments"], do: String.trim_leading(RuBEAM.Compiler.Namespaces.path_name(m) || "", "::")
              f = for {hook, reopen} <- f, do: {:mixed, hook, given, names, reopen}
              {if(rest == [], do: %{"type" => "nil_node", "line" => st["line"]}, else: %{st | "block" => %{blk | "body" => %{b | "body" => rest}}}), acc ++ f}

            not Enum.any?(body, &(&1["type"] in ["def_node", "class_node", "module_node"])) or free_locals(st["block"]) != [] -> {st, acc}
            # (no class of the program runs this hook)
            not is_map_key(sites, hook_name(st)) -> {%{"type" => "nil_node", "line" => st["line"]}, acc}
            true -> (fn {st, f} -> {st, acc ++ f} end).(take_hooks(st, path, sites))
          end

        %{"type" => "call_node", "name" => "to_prepare", "block" => %{"type" => "block_node", "parameters" => nil, "body" => %{"body" => body} = b} = blk} = st, acc ->
          {given, rest} = Enum.split_with(body, &(singleton_mixin(&1, path) != nil))

          {if(given == [], do: st, else: %{st | "block" => %{blk | "body" => %{b | "body" => if(rest == [], do: [%{"type" => "nil_node", "line" => st["line"]}], else: rest)}}}),
           acc ++ Enum.map(given, &{:defined, singleton_mixin(&1, path)})}

        # `module ::ActionController; … end` (jbuilder's): the same outside the block
        %{"type" => t, "constant_path" => %{"type" => "constant_path_node", "parent" => nil}} = st, acc when t in ["class_node", "module_node"] ->
          {%{"type" => "nil_node", "line" => st["line"]}, acc ++ [{:defined, st}]}

        # `Turbo::Broadcastable.include(TurboPower::Broadcastable)` (an engine's), of classes and
        # modules of the program: X with it in its body
        %{"__guarded" => true} = st, acc ->
          {Map.delete(st, "__guarded"), acc}

        st, acc ->
          case initializer_mixin(st, path) do
            nil -> {st, acc}
            placed -> {%{"type" => "nil_node", "line" => st["line"]}, acc ++ [placed]}
          end
      end)

    {%{n | "block" => %{blk | "body" => %{b | "body" => stmts}}}, found}
  end

  # A startup file (config/initializers/x.rb, a block of RuBEAM.Native.Startup):
  # what a hook declares reopens the class, the rest runs when the file does
  defp take_hooks(%{"type" => "call_node", "receiver" => nil, "name" => "__native__",
                    "arguments" => %{"arguments" => [%{"unescaped" => "Startup"}, _, _, %{"type" => "lambda_node", "body" => %{"body" => stmts}}]}} = n, path, sites) do
    {stmts, found} =
      Enum.flat_map_reduce(stmts, [], fn
        %{"type" => "call_node", "name" => "on_load", "block" => %{"type" => "block_node", "parameters" => nil, "body" => %{"body" => body} = b} = blk} = st, acc ->
          {given, body} = Enum.split_with(body, &(module_visibility(&1) != nil))
          acc = acc ++ Enum.map(given, &{:visibility, module_visibility(&1)})
          {declared, rest} = Enum.split_with(body, &declares?/1)
          st = if given == [], do: st, else: %{st | "block" => %{blk | "body" => %{b | "body" => body}}}

          if declared == [] or not is_map_key(sites, hook_name(st)) or free_locals(blk) != [] do
            {[st], acc}
          else
            with_body = &%{st | "block" => %{blk | "body" => %{b | "body" => &1}}}
            {_, f} = take_hooks(with_body.(declared), path, sites)
            {if(rest == [], do: [], else: [with_body.(rest)]), acc ++ f}
          end

        st, acc ->
          case module_visibility(st) do
            nil -> {[st], acc}
            given -> {[], acc ++ [{:visibility, given}]}
          end
      end)

    {put_in(n, ["arguments", "arguments", Access.at(3), "body", "body"], stmts), found}
  end

  # `if defined?(ActiveSupport.on_load)` around it (chartkick): a program with the class has it.
  # `require "gem/railtie" if defined?(Rails::Railtie)`, as most gems load theirs: with a class
  # that's defined by then
  defp take_hooks(%{"type" => "if_node", "predicate" => %{"type" => "defined_node", "value" => v}, "statements" => %{"body" => stmts} = b} = n, path, sites) do
    active_support = case v do
      %{"name" => "on_load", "receiver" => r} -> r
      v -> v
    end

    name = String.trim_leading(RuBEAM.Compiler.Namespaces.path_name(v) || "", "::")

    if match?(%{"type" => "constant_read_node", "name" => "ActiveSupport"}, active_support) or (path == [] and Process.get({__MODULE__, :defined_by_now}).(name)) do
      {stmts, found} = Enum.map_reduce(stmts, [], fn st, acc -> {st, f} = take_hooks(st, path, sites); {st, acc ++ f} end)
      {%{n | "statements" => %{b | "body" => stmts}}, found}
    else
      {n, []}
    end
  end

  defp take_hooks(n, _, _), do: {n, []}

  # `%i[action_controller_base action_mailer].each { |base| ActiveSupport.on_load(base) { … } }`:
  # each hook's own block (the views' helpers are found before this pass:
  # RuBEAM.Loader asks too, for an engine)
  @doc false
  def each_hook(%{"type" => "call_node", "name" => "each", "receiver" => %{"type" => "array_node", "elements" => [_ | _] = els},
                   "block" => %{"type" => "block_node", "parameters" => ps, "body" => %{"body" => [%{"type" => "call_node", "name" => "on_load"}]} = body}} = n) do
    case block_param_names(ps) do
      [var] -> if Enum.all?(els, &(&1["type"] == "symbol_node")), do: unroll(els, var, body), else: [n]
      _ -> [n]
    end
  end

  def each_hook(st), do: [st]

  # `if defined?(ActiveJob) … end` in a hook (Turbo's, for its models' module): the
  # program has that class or module, so what's within always runs
  defp settled(%{"type" => "if_node", "subsequent" => nil, "statements" => %{"body" => body}, "predicate" => %{"type" => "defined_node", "value" => v}} = st) do
    name = RuBEAM.Compiler.Namespaces.path_name(v)
    if name && is_map_key(Process.get({__MODULE__, :hook_classes}), String.trim_leading(name, "::")), do: Enum.flat_map(body, &settled/1), else: [st]
  end

  defp settled(st), do: [st]

  # `ActionController::Base.send :include, X` in a hook that class runs
  # (geared_pagination's): `include X`, for that class alone. So is
  # `ActiveJob::Base.include X`, also in a hook within that hook that runs too
  # (Active Job's railtie: once Active Record is there)
  defp take_sent(%{"block" => %{"body" => b} = blk} = st, body, path, sites, acc) do
    classes = for {c, _} <- Map.get(sites, hook_name(st), []), do: c

    split = fn stmts ->
      stmts
      |> Enum.split_with(&case direct_mixin(&1) do
        %{"type" => "call_node", "name" => "send", "receiver" => %{"type" => t} = on, "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => m}, _ | _]}}
        when m in ["include", "extend", "prepend"] and t in ["constant_read_node", "constant_path_node"] ->
          String.trim_leading(RuBEAM.Compiler.Namespaces.path_name(on) || "", "::") in classes

        _ ->
          false
      end)
      |> then(fn {sent, rest} -> {Enum.map(sent, &direct_mixin/1), rest} end)
    end

    {body, nested} =
      Enum.map_reduce(body, [], fn
        %{"type" => "call_node", "name" => "on_load", "block" => %{"type" => "block_node", "parameters" => nil, "body" => %{"body" => stmts} = b} = blk} = inner, acc ->
          case is_map_key(sites, hook_name(inner)) && split.(stmts) do
            {[_ | _] = sent, rest} -> {%{inner | "block" => %{blk | "body" => %{b | "body" => if(rest == [], do: [%{"type" => "nil_node", "line" => inner["line"]}], else: rest)}}}, acc ++ sent}
            _ -> {inner, acc}
          end

        other, acc ->
          {other, acc}
      end)

    {sent, rest} = split.(body)
    sent = nested ++ sent

    found =
      Enum.flat_map(sent, fn %{"receiver" => on, "arguments" => %{"arguments" => [%{"unescaped" => m} | mods]} = args} = c ->
        mixin = rooted_mixin(%{c | "receiver" => nil, "name" => m, "arguments" => %{args | "arguments" => mods}}, path)
        {_, f} = take_hooks(%{st | "block" => %{blk | "parameters" => nil, "body" => %{b | "body" => [mixin]}}}, path, sites)
        class = String.trim_leading(RuBEAM.Compiler.Namespaces.path_name(on), "::")
        Enum.map(f, fn {hook, reopen} -> {{hook, class}, reopen} end)
      end)

    {if(sent == [], do: st, else: %{st | "block" => %{blk | "body" => %{b | "body" => rest}}}), rest, acc ++ found}
  end

  # `X.include M` as `X.send :include, M`
  defp direct_mixin(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => t}, "arguments" => %{"arguments" => [_ | _] = mods} = args} = c)
       when m in ["include", "extend", "prepend"] and t in ["constant_read_node", "constant_path_node"] do
    if Enum.all?(mods, &(&1["type"] in ["constant_read_node", "constant_path_node"])),
      do: %{c | "name" => "send", "arguments" => %{args | "arguments" => [%{"type" => "symbol_node", "unescaped" => m, "value" => m, "line" => c["line"]} | mods]}},
      else: c
  end

  defp direct_mixin(c), do: c

  # `next unless app.config.x.enabled`: whether an `X.include(M)` below it runs is known when the
  # program starts. It stays where it is, and raises when it's reached
  defp after_guards(stmts) do
    {free, rest} = Enum.split_while(stmts, &(not leaves?(&1)))
    free ++ Enum.map(rest, &if(match?(%{"type" => "call_node", "name" => n} when n in ["include", "prepend", "extend"], &1), do: Map.put(&1, "__guarded", true), else: &1))
  end

  defp leaves?(%{"type" => t}) when t in ["next_node", "return_node", "break_node"], do: true
  defp leaves?(%{"type" => t}) when t in ["def_node", "lambda_node", "class_node", "module_node"], do: false
  # (a loop's own `break` and `next`)
  defp leaves?(%{"type" => t} = n) when t in ["while_node", "until_node", "for_node"], do: returns?(n)
  # (a `next` in a block of its own ends that)
  defp leaves?(%{"type" => "block_node", "body" => b}), do: returns?(b)
  defp leaves?(%{} = n), do: Enum.any?(Map.values(n), &leaves?/1)
  defp leaves?(l) when is_list(l), do: Enum.any?(l, &leaves?/1)
  defp leaves?(_), do: false

  # -> {:placed, the names that must be defined first, X reopened}
  defp initializer_mixin(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => t} = on, "block" => nil, "arguments" => %{"arguments" => [_ | _]}, "line" => l} = c, path)
       when m in ["include", "prepend", "extend"] and t in ["constant_read_node", "constant_path_node"] do
    classes = Process.get({__MODULE__, :hook_classes})
    full = String.trim_leading(RuBEAM.Compiler.Namespaces.path_name(on) || "", "::")

    with true <- named_mixin?(%{c | "receiver" => nil}), type when type != nil <- classes[full],
         %{"arguments" => %{"arguments" => mods}} = mixin = rooted_mixin(%{c | "receiver" => nil}, path),
         names = Enum.map(mods, &String.trim_leading(RuBEAM.Compiler.Namespaces.path_name(&1) || "", "::")),
         true <- Enum.all?(names, &is_map_key(classes, &1)) do
      {:placed, [full | names],
       %{"type" => type, "line" => l, "name" => full |> String.split("::") |> List.last(), "superclass" => nil, "constant_path" => rooted_path(full, l),
         "body" => %{"type" => "statements_node", "line" => l, "body" => [mixin]}}}
    else
      _ -> nil
    end
  end

  defp initializer_mixin(_, _), do: nil

  # `X.singleton_class.prepend(M)` in an initializer's `config.to_prepare`
  # (Lexxy's), which always runs: X with `class << self; prepend M; end`
  defp singleton_mixin(%{"type" => "call_node", "name" => m, "line" => l, "arguments" => %{"arguments" => [_ | _]},
                         "receiver" => %{"type" => "call_node", "name" => "singleton_class", "receiver" => %{"type" => t} = on, "arguments" => nil}} = c, path)
       when m in ["include", "prepend"] and t in ["constant_read_node", "constant_path_node"] do
    full = String.trim_leading(RuBEAM.Compiler.Namespaces.path_name(on) || "", "::")

    with type when type != nil <- Map.get(Process.get({__MODULE__, :hook_classes}), full),
         true <- named_mixin?(%{c | "receiver" => nil}) do
      mixin = rooted_mixin(%{c | "receiver" => nil}, path)
      body = &%{"type" => "statements_node", "line" => l, "body" => [&1]}

      %{"type" => type, "line" => l, "name" => full |> String.split("::") |> List.last(), "superclass" => nil, "constant_path" => rooted_path(full, l),
        "body" => body.(%{"type" => "singleton_class_node", "line" => l, "expression" => %{"type" => "self_node", "line" => l}, "body" => body.(mixin)})}
    else
      _ -> nil
    end
  end

  defp singleton_mixin(_, _), do: nil

  # `singleton_class.prepend M` in a hook, whose self is the class
  defp singleton_mixin?(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => "call_node", "name" => "singleton_class", "receiver" => nil, "arguments" => nil}} = c),
    do: m in ["include", "prepend"] and named_mixin?(%{c | "receiver" => nil})

  defp singleton_mixin?(_), do: false

  defp hook_mixin(c, path) do
    mixin = rooted_mixin(%{c | "receiver" => nil}, path)
    if singleton_mixin?(c), do: singleton_body(mixin), else: mixin
  end

  defp named_mixin?(%{"type" => "call_node", "receiver" => nil, "name" => m, "arguments" => %{"arguments" => mods}}) when m in ["include", "extend", "prepend"],
    do: Enum.all?(mods, &(&1["type"] in ["constant_read_node", "constant_path_node"]))

  defp named_mixin?(_), do: false

  # `include Reflection::X` in ActiveStorage::Engine: ActiveStorage's, though the
  # class it's moved to (ActiveRecord::Base) would find ActiveRecord's
  defp rooted_mixin(%{"arguments" => %{"arguments" => mods} = args} = c, path) do
    classes = Process.get({__MODULE__, :hook_classes})
    outer = Enum.map(path, &(RuBEAM.Compiler.Namespaces.path_name(&1["constant_path"]) || &1["name"]))

    mods =
      for m <- mods do
        name = RuBEAM.Compiler.Namespaces.path_name(m) || ""
        full = Enum.find(Enum.map(length(outer)..0//-1, &Enum.join(Enum.take(outer, &1) ++ [name], "::")), &is_map_key(classes, &1))
        if full && not String.starts_with?(name, "::"), do: rooted_path(full, m["line"]), else: m
      end

    %{c | "arguments" => %{args | "arguments" => mods}}
  end

  # the modules' bodies with `public :x` at their end ({module => calls})
  defp with_visibility(stmts, given, _) when given == %{}, do: stmts

  defp with_visibility(stmts, given, path) do
    Enum.map(stmts, fn
      %{"type" => t, "body" => %{"type" => "statements_node", "body" => body} = b} = n when t in ["class_node", "module_node"] ->
        path = path ++ [RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || "?"]
        %{n | "body" => %{b | "body" => with_visibility(body, given, path) ++ Map.get(given, Enum.join(path, "::"), [])}}

      n ->
        n
    end)
  end

  # `M.send(:public, :x)`, M a module of the program: {M, `public :x`}. Its
  # methods are compiled in the classes that include or prepend it, so they're
  # made public (or private) as that's done
  defp module_visibility(%{"type" => "call_node", "name" => "send", "receiver" => %{"type" => t} = on, "block" => nil,
                           "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => v} | [_ | _] = names]} = args} = c)
       when v in ["public", "private", "protected"] and t in ["constant_read_node", "constant_path_node"] do
    full = String.trim_leading(RuBEAM.Compiler.Namespaces.path_name(on) || "", "::")

    if Process.get({__MODULE__, :hook_classes})[full] == "module_node" and Enum.all?(names, &(&1["type"] == "symbol_node")) do
      {full, %{c | "receiver" => nil, "name" => v, "arguments" => %{args | "arguments" => names}}}
    end
  end

  defp module_visibility(_), do: nil

  defp hook_name(%{"arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => hook} | _]}}), do: hook
  defp hook_name(_), do: nil

  defp declares?(%{"type" => t}) when t in ["def_node", "singleton_class_node", "alias_method_node", "alias_node", "class_node", "module_node"], do: true
  defp declares?(%{"type" => "call_node", "receiver" => nil, "name" => n}),
    do: n in ~w(include extend prepend attr_reader attr_writer attr_accessor class_attribute delegate define_method alias_method cattr_accessor mattr_accessor)
  defp declares?(st), do: singleton_mixin?(st)

  # locals a block reads from its enclosing scope
  defp free_locals(b), do: b |> RuBEAM.Locals.free() |> Enum.sort()

  defp collect(%{} = n, f) do
    own = case f.(n) do nil -> []; x -> [x] end
    own ++ Enum.flat_map(Map.values(n), &collect(&1, f))
  end

  defp collect(l, f) when is_list(l), do: Enum.flat_map(l, &collect(&1, f))
  defp collect(_, _), do: []

  @core_modules ~w(Enumerable Comparable Kernel)

  # top level `[Array, Hash].each { |k| k.include(M) }` (also reverse_each,
  # prepend, extend, class_eval): one `class Array; include M; end` per class
  defp reopen_loops(%{"type" => "statements_node", "body" => stmts} = b),
    do: %{b | "body" => stmts |> Enum.map(&nested_reopens(&1, [])) |> Enum.flat_map(&reopen_loop/1)}

  defp reopen_loops(other), do: other

  # the same in module and class bodies: `Object.prepend(self)`,
  # `NormalizedValueType.include(Decorator)` (self: the enclosing module; a
  # one-segment receiver that's a core class is the top-level one)
  defp nested_reopens(%{"type" => t, "body" => %{"type" => "statements_node", "body" => stmts} = b} = n, path)
       when t in ["module_node", "class_node"] and is_list(stmts) do
    path = path ++ [RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || "?"]
    {anon, stmts} = Enum.split_with(stmts, &(anonymous_prepend(&1) != nil))
    stmts = Enum.flat_map(stmts, &include_each(&1, stmts))

    stmts =
      (stmts ++ Enum.flat_map(anon, &anonymous_prepend/1))
      |> Enum.map(&nested_reopens(&1, path))
      |> Enum.flat_map(fn
        %{"type" => "call_node", "name" => m, "receiver" => %{"type" => rt} = r, "arguments" => nil, "block" => %{}} = c
        when m in ["class_eval", "module_eval", "instance_eval"] and rt in ["constant_read_node", "constant_path_node"] ->
          reopen_loop(%{c | "receiver" => meant(r, path)}, path)

        %{"type" => "constant_write_node", "value" => %{"receiver" => %{"type" => "parentheses_node"}}} = c ->
          reopen_loop(c, path)

        %{"type" => "call_node", "name" => m, "receiver" => %{"type" => rt} = r, "block" => nil,
          "arguments" => %{"arguments" => [_ | _] = mods}} = c
        when m in ["include", "prepend", "extend"] and rt in ["constant_read_node", "constant_path_node"] ->
          mods = Enum.map(mods, fn
            %{"type" => "self_node", "line" => l} -> rooted_path(Enum.join(path, "::"), l)
            %{"type" => t} = m when t in ["constant_read_node", "constant_path_node"] -> meant(m, path)
            other -> other
          end)

          reopen_loop(%{c | "receiver" => meant(r, path), "arguments" => %{c["arguments"] | "arguments" => mods}}, path)

        %{"type" => "call_node", "name" => m, "receiver" => %{"type" => "call_node", "name" => "singleton_class"}} = c when m in ["include", "prepend"] ->
          reopen_loop(c, path)

        st ->
          [st]
      end)

    %{n | "body" => %{b | "body" => stmts}}
  end

  defp nested_reopens(n, _path), do: n

  # A constant written in the body of `path`: rooted where it's not one of that body's own, or
  # `class X` there would be a new class in it
  defp meant(%{"line" => l} = r, path) do
    spots = Process.get({__MODULE__, :spots}, %{})
    name = RuBEAM.Compiler.Namespaces.path_name(r)

    cond do
      name == nil or RuBEAM.Compiler.Namespaces.rooted?(r) or is_map_key(spots, Enum.join(path ++ [name], "::")) -> r
      # (the scopes around it, then the classes above the one it's in, then the top)
      found = Enum.find(Enum.map((length(path) - 1)..1//-1, &Enum.join(Enum.take(path, &1) ++ [name], "::")) ++ Enum.map(superclass_line(Enum.join(path, "::")), &(&1 <> "::" <> name)) ++ [name],
                        &is_map_key(spots, &1)) -> rooted_path(found, l)
      r["type"] == "constant_read_node" and RuBEAM.Values.builtin?(name) -> rooted_path(name, l)
      true -> r
    end
  end

  # `class << self; … end` of one statement
  defp singleton_body(%{"line" => l} = st),
    do: %{"type" => "singleton_class_node", "line" => l, "expression" => %{"type" => "self_node", "line" => l}, "body" => %{"type" => "statements_node", "line" => l, "body" => [st]}}

  # `MODULES = [A, B].freeze; MODULES.each { |m| include m }`: one include each
  defp include_each(%{"type" => "call_node", "name" => "each", "receiver" => %{"type" => "constant_read_node", "name" => list},
                      "block" => %{"type" => "block_node", "parameters" => bp, "body" => %{"body" => [%{"type" => "call_node", "name" => "include", "receiver" => nil} = inc]}}} = c, stmts) do
    els =
      Enum.find_value(stmts, fn
        %{"type" => "constant_write_node", "name" => ^list, "value" => %{"type" => "call_node", "name" => "freeze", "receiver" => %{"type" => "array_node", "elements" => els}}} -> els
        %{"type" => "constant_write_node", "name" => ^list, "value" => %{"type" => "array_node", "elements" => els}} -> els
        _ -> nil
      end)

    with [var] <- block_param_names(bp),
         %{"arguments" => [%{"type" => "local_variable_read_node", "name" => ^var}]} <- inc["arguments"],
         true <- els != nil and Enum.all?(els, &(&1["type"] in ["constant_read_node", "constant_path_node"])) do
      Enum.map(els, &%{inc | "arguments" => %{inc["arguments"] | "arguments" => [&1]}})
    else
      _ -> [c]
    end
  end

  defp include_each(st, _), do: [st]

  # `prepend Module.new { def commit! … end }`: its methods win, so they're
  # defined last (when none calls super, which would be the module's own)
  defp anonymous_prepend(%{"type" => "call_node", "name" => "prepend", "receiver" => nil,
                           "arguments" => %{"arguments" => [%{"type" => "call_node", "name" => "new", "receiver" => %{"name" => "Module"},
                                                              "block" => %{"type" => "block_node", "parameters" => nil, "body" => %{"body" => defs}}}]}}) do
    super? = collect(defs, fn %{"type" => t} when t in ["super_node", "forwarding_super_node"] -> true; _ -> nil end) != []
    if not super? and Enum.all?(defs, &(&1["type"] == "def_node")), do: defs
  end

  defp anonymous_prepend(_), do: nil

  # "A::B" -> ::A::B
  defp rooted_path(name, l) do
    name
    |> String.split("::")
    |> Enum.reduce(nil, fn seg, parent -> %{"type" => "constant_path_node", "parent" => parent, "name" => seg, "line" => l} end)
  end

  # names defined with `module` anywhere (last path segment and full path)
  defp module_names(%{"type" => "module_node"} = n, acc) do
    acc =
      case RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) do
        nil -> acc
        p -> acc |> MapSet.put(p) |> MapSet.put(p |> String.split("::") |> List.last())
      end

    module_names(n["body"], acc)
  end

  defp module_names(%{} = n, acc), do: Enum.reduce(n, acc, fn {_, v}, acc -> module_names(v, acc) end)
  defp module_names(l, acc) when is_list(l), do: Enum.reduce(l, acc, &module_names/2)
  defp module_names(_, acc), do: acc

  # top level `Integer.include M` / `Foo::Bar.prepend M`: a reopening with `include M`
  defp reopen_loop(st, path \\ [])

  # `QRCode.send :include, M`, as it was written while include was private
  defp reopen_loop(%{"type" => "call_node", "name" => s, "receiver" => %{"type" => rt}, "block" => nil,
                     "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => m} | [_ | _] = mods]} = args} = c, path)
       when s in ["send", "__send__", "public_send"] and m in ["include", "prepend", "extend"] and rt in ["constant_read_node", "constant_path_node"] do
    case reopen_loop(%{c | "name" => m, "arguments" => %{args | "arguments" => mods}}, path) do
      [%{"type" => "call_node"}] -> [c]
      reopened -> reopened
    end
  end

  # `Rails::Application.send(:attr_accessor, :importmap)`
  defp reopen_loop(%{"type" => "call_node", "name" => s, "receiver" => %{"type" => rt} = r, "block" => nil,
                     "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => m} | [_ | _] = names]} = args, "line" => l} = c, path)
       when s in ["send", "__send__", "public_send"] and m in ["attr_accessor", "attr_reader", "attr_writer"] and rt in ["constant_read_node", "constant_path_node"] do
    # (reopened as for a module of that name: a class or a module, as it is)
    with true <- Enum.all?(names, &(&1["type"] in ["symbol_node", "string_node"])),
         [%{"body" => body} = reopened] when is_map(body) <-
           reopen_loop(%{c | "name" => "include", "arguments" => %{args | "arguments" => [r]}}, path) do
      attr = %{c | "receiver" => nil, "name" => m, "arguments" => %{args | "arguments" => names}}
      [%{reopened | "body" => %{"type" => "statements_node", "line" => l, "body" => [attr]}}]
    else
      _ -> [c]
    end
  end

  defp reopen_loop(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => rt} = r, "block" => nil,
                     "arguments" => %{"arguments" => [_ | _] = mods}} = c, path)
       when m in ["include", "prepend", "extend"] and rt in ["constant_read_node", "constant_path_node"] do
    name = RuBEAM.Compiler.Namespaces.path_name(r)

    if name && Enum.all?(mods, &(&1["type"] in ["constant_read_node", "constant_path_node"])) do
      l = c["line"]
      mods_set = Process.get({__MODULE__, :module_names}, MapSet.new())
      # the one this name means here (a `module Sanitizer` elsewhere isn't it)
      spots = Process.get({__MODULE__, :spots}, %{})
      known = Enum.find_value(length(path)..0//-1, &spots[Enum.join(Enum.take(path, &1) ++ [name], "::")])
      type = known || if(MapSet.member?(mods_set, name), do: "module_node", else: "class_node")

      [%{"type" => type, "line" => l, "name" => name |> String.split("::") |> List.last(), "superclass" => nil,
         "constant_path" => r,
         "body" => %{"type" => "statements_node", "line" => l, "body" => [%{c | "receiver" => nil}]}}]
    else
      [c]
    end
  end

  # `X.singleton_class.prepend(M)`: `class << self; prepend M; end` in X
  defp reopen_loop(%{"type" => "call_node", "name" => m, "block" => nil, "arguments" => %{"arguments" => [_ | _]},
                     "receiver" => %{"type" => "call_node", "name" => "singleton_class", "arguments" => nil, "receiver" => %{"type" => rt} = r}} = c, path)
       when m in ["include", "prepend"] and rt in ["constant_read_node", "constant_path_node"] do
    case reopen_loop(%{c | "receiver" => r}, path) do
      [%{"type" => "class_node", "body" => %{"body" => [mixin]} = b} = reopened] -> [%{reopened | "body" => %{b | "body" => [singleton_body(mixin)]}}]
      _ -> [c]
    end
  end

  defp reopen_loop(%{"type" => "call_node", "name" => each, "receiver" => %{"type" => "array_node", "elements" => els},
                     "block" => %{"type" => "block_node", "parameters" => bp, "body" => %{"body" => body}}} = c, _path)
       when each in ["each", "reverse_each"] and is_list(els) do
    names = Enum.map(els, &RuBEAM.Compiler.Namespaces.path_name/1)

    with true <- Enum.all?(els, &(&1["type"] in ["constant_read_node", "constant_path_node"])),
         [var] <- block_param_names(bp),
         stmts = Enum.map(body, &reopen_stmt(&1, var)),
         true <- Enum.all?(stmts, &(&1 != nil)) do
      stmts = List.flatten(stmts)
      names = if each == "reverse_each", do: Enum.reverse(names), else: names
      l = c["line"]

      Enum.map(names, fn name ->
        type = if name in @core_modules, do: "module_node", else: "class_node"
        %{"type" => type, "line" => l, "name" => name, "superclass" => nil,
          "constant_path" => %{"type" => "constant_read_node", "name" => name, "line" => l},
          "body" => %{"type" => "statements_node", "line" => l, "body" => stmts}}
      end)
    else
      _ -> [c]
    end
  end

  # `Anchor::BOL.class_eval { def human_name = "…" }`: the class or module, reopened. (A block
  # without definitions runs as any other, with the class as self)
  defp reopen_loop(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => rt} = r, "arguments" => nil,
                     "block" => %{"type" => "block_node", "parameters" => nil, "body" => %{"type" => "statements_node", "body" => body}}} = c, path)
       when m in ["class_eval", "module_eval", "instance_eval"] and rt in ["constant_read_node", "constant_path_node"] do
    # (`instance_eval`'s are methods of the class itself)
    only_defs = Enum.all?(body, &(&1["type"] == "def_node"))
    l = c["line"]

    with true <- if(m == "instance_eval", do: only_defs, else: Enum.any?(body, &(&1["type"] == "def_node"))),
         [%{"body" => %{} = b} = reopened] <-
           reopen_loop(%{c | "name" => "include", "block" => nil, "arguments" => %{"type" => "arguments_node", "line" => c["line"], "arguments" => [r]}}, path) do
      body = if m == "instance_eval", do: Enum.map(body, &%{&1 | "receiver" => &1["receiver"] || %{"type" => "self_node", "line" => l}}), else: body
      [%{reopened | "body" => %{b | "body" => body}}]
    else
      _ -> [c]
    end
  end

  # `Sitemap = (Config = Class.new do … end).new`
  defp reopen_loop(%{"type" => "constant_write_node", "value" => %{"type" => "call_node", "receiver" => %{"type" => "parentheses_node", "body" =>
                       %{"body" => [%{"type" => "constant_write_node", "name" => inner} = cw]}}} = v} = w, _path) do
    case class_new(cw, nil) do
      nil -> [w]
      k -> [k, %{w | "value" => %{v | "receiver" => %{"type" => "constant_read_node", "name" => inner, "line" => cw["line"]}}}]
    end
  end

  # `ActionDispatch::Request.__send__(:include, M) if defined?(ActionDispatch::Request)` (geocoder's),
  # of a class or module the program has
  defp reopen_loop(%{"type" => "if_node", "subsequent" => nil, "statements" => %{"body" => [_ | _] = body},
                     "predicate" => %{"type" => "defined_node", "value" => %{"type" => t} = v}} = st, path) when t in ["constant_read_node", "constant_path_node"] do
    name = String.trim_leading(RuBEAM.Compiler.Namespaces.path_name(v) || "", "::")
    reopened = if is_map_key(Process.get({__MODULE__, :spots}, %{}), name), do: Enum.flat_map(body, &reopen_loop(&1, path)), else: []
    if reopened != [] and Enum.all?(reopened, &(&1["type"] in ["class_node", "module_node"])), do: reopened, else: [st]
  end

  defp reopen_loop(%{"type" => "constant_write_node"} = w, _path), do: [class_new(w, nil) || w]
  defp reopen_loop(st, _path), do: [st]

  defp class_new(%{"name" => name, "value" => %{"type" => "call_node", "name" => "new", "receiver" => %{"type" => "constant_read_node", "name" => "Class"}} = v} = w, owner) do
    sup =
      case v["arguments"] do
        nil -> nil
        %{"arguments" => [%{"type" => t} = s]} when t in ["constant_read_node", "constant_path_node"] -> s
        # (`class Error < StandardError; NotFound = Class.new(self)`)
        %{"arguments" => [%{"type" => "self_node"} = s]} when owner not in [nil, "Object"] -> rooted_path(owner, s["line"])
        _ -> :dynamic
      end

    body =
      case v["block"] do
        nil -> []
        %{"type" => "block_node", "parameters" => nil, "body" => b} -> (b && b["body"]) || []
        _ -> :dynamic
      end

    if sup != :dynamic and body != :dynamic do
      l = w["line"]
      %{"type" => "class_node", "line" => l, "name" => name, "superclass" => sup,
        "constant_path" => %{"type" => "constant_read_node", "name" => name, "line" => l},
        "body" => %{"type" => "statements_node", "line" => l, "body" => body}}
    end
  end

  # `ClassHash = Module.new do … end`
  defp class_new(%{"name" => name, "value" => %{"type" => "call_node", "name" => "new", "arguments" => nil, "receiver" => %{"type" => "constant_read_node", "name" => "Module"},
                                                "block" => %{"type" => "block_node", "parameters" => nil, "body" => %{"body" => body}}}} = w, _owner) do
    l = w["line"]
    %{"type" => "module_node", "line" => l, "name" => name, "constant_path" => %{"type" => "constant_read_node", "name" => name, "line" => l},
      "body" => %{"type" => "statements_node", "line" => l, "body" => body}}
  end

  defp class_new(_, _), do: nil

  # `k.include(M)` -> `include M`; `k.class_eval do … end` -> its body
  defp reopen_stmt(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => "local_variable_read_node", "name" => v}} = c, v)
       when m in ["include", "prepend", "extend", "undef_method", "remove_method", "alias_method", "private", "public"],
       do: %{c | "receiver" => nil}

  defp reopen_stmt(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => "local_variable_read_node", "name" => v},
                     "block" => %{"type" => "block_node", "parameters" => nil, "body" => %{"body" => body}}}, v) when m in ["class_eval", "module_eval"],
       do: if(not refs_local?(body, v), do: body)

  defp reopen_stmt(_, _), do: nil

  # module full name -> {"extended" | "included" => statements of its
  # `def self.extended(base); base.class_eval do … end; end`}
  defp hooks(%{"type" => t} = n, owner, acc) when t in ["class_node", "module_node"] do
    full = scoped(owner, RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || n["name"])
    stmts = (n["body"] && n["body"]["body"]) || []

    acc =
      Enum.reduce(stmts, acc, fn
        %{"type" => "def_node", "receiver" => %{"type" => "self_node"}, "name" => h, "parameters" => %{"requireds" => [%{"name" => base}]}} = d, acc
        when h in ["extended", "included", "append_features"] ->
          h = if h == "append_features", do: "included", else: h

          # `base.class_eval do … end` bodies, and `base.delegate …` style calls;
          # the rest as calls of the methods body_stmt_plain makes of it
          evals =
            Enum.flat_map(hook_parts(%{d | "name" => h}, base, full), fn
              {:rest, name, _} -> [hook_call(full, name, d["line"])]
              stmts -> stmts
            end)

          # (one defined again to do nothing takes the first one's place too)
          cond do
            evals != [] -> Map.update(acc, full, %{h => evals}, &Map.put(&1, h, evals))
            is_map_key(acc, full) -> Map.update!(acc, full, &Map.delete(&1, h))
            true -> acc
          end

        _, acc ->
          acc
      end)

    if at = n["__at"], do: Process.put({__MODULE__, :at}, at)

    acc =
      cond do
        t == "class_node" -> acc
        concern?(stmts) -> concern_hooks(full, stmts, acc)
        true -> (keep_later(full, stmts); acc)
      end

    hooks(stmts, full, acc)
  end

  defp hooks(list, owner, acc) when is_list(list), do: Enum.reduce(list, acc, &hooks(&1, owner, &2))
  defp hooks(%{} = n, owner, acc), do: Enum.reduce(Map.values(n), acc, &hooks(&1, owner, &2))
  defp hooks(_, _owner, acc), do: acc

  # `module ActionController; module ApiRendering; include ActionView::Rendering`, in Jbuilder's
  # railtie: a concern opened again to include another. The classes that include it from
  # there on get that one's methods and block too, as in Ruby, and those before don't
  # (perhaps written before the concern itself: its autoload brings that later)
  defp keep_later(full, stmts) do
    at = Process.get({__MODULE__, :at}, 0)
    mods = for %{"type" => "call_node", "receiver" => nil, "name" => "include", "arguments" => %{"arguments" => mods}} <- stmts, m <- Enum.reverse(mods), do: Map.put(m, "__from", at)
    if mods != [], do: Process.put({__MODULE__, :later}, [{full, mods} | Process.get({__MODULE__, :later}, [])])
  end

  defp later_deps(table) do
    for {full, mods} <- Enum.reverse(Process.delete({__MODULE__, :later}) || []), reduce: table do
      %{^full => %{"concern" => true, "included_deps" => deps} = e} = table ->
        %{table | full => %{e | "included_deps" => deps ++ Enum.filter(mods, &concern_named?(&1, full, table))}}

      table ->
        table
    end
  end

  # (a module that's no concern is included in this one itself)
  defp concern_named?(m, owner, table) do
    match?(%{"concern" => true}, table[mixin_name(m, owner, [])])
  end

  # the reopening without those
  defp without_later(%{"body" => stmts} = b, full, table) when is_map_key(table, full) do
    if table[full]["concern"] && not concern?(stmts) do
      stmts =
        Enum.flat_map(stmts, fn
          %{"type" => "call_node", "receiver" => nil, "name" => "include", "arguments" => %{"arguments" => mods} = args} = c ->
            case Enum.reject(mods, &concern_named?(&1, full, table)) do
              [] -> []
              ^mods -> [c]
              mods -> [%{c | "arguments" => %{args | "arguments" => mods}}]
            end

          st ->
            [st]
        end)

      %{b | "body" => stmts}
    else
      b
    end
  end

  defp without_later(b, _, _), do: b

  # the place of each class and module among the program's statements (taken off by walk)
  defp numbered(%{"body" => stmts} = b) when is_list(stmts) do
    stmts =
      for {st, i} <- Enum.with_index(stmts),
          do: if(is_map(st) and st["type"] in ["class_node", "module_node"], do: Map.put(st, "__at", i), else: st)

    %{b | "body" => stmts}
  end

  defp numbered(b), do: b

  # A hook's statements in order: lists of those that run in the base's body, and
  # {:rest, name, stmts} for what doesn't fit there (`Registry.add(base)`, an `if`,
  # a loop): a method of the module's own, called from there with the base. In one
  # piece when one of them may depend on another (a local, a `return`).
  defp hook_parts(d, base, full) do
    stmts = (d["body"] && d["body"]["body"]) || []
    locals = locals_set(stmts, [])

    parts =
      stmts
      |> Enum.reject(&(&1["type"] in ["super_node", "forwarding_super_node"]))
      |> Enum.map(fn st ->
        # (one that uses a local of the hook's has to run in it)
        in_body = if not Enum.any?(locals, &refs_local?(st, &1)), do: in_base(st, base, full)
        in_body || {:rest, st}
      end)

    rest = for {:rest, st} <- parts, do: st
    name = &"__#{d["name"]}_rest_#{&1}"

    cond do
      rest == [] -> parts
      Enum.any?(rest, &ties?/1) ->
        # (where the last of them was)
        {before, [_ | later]} = Enum.split(parts, length(parts) - 1 - Enum.find_index(Enum.reverse(parts), &match?({:rest, _}, &1)))
        Enum.reject(before, &match?({:rest, _}, &1)) ++ [{:rest, name.(0), rest}] ++ later

      true ->
        parts
        |> Enum.chunk_by(&match?({:rest, _}, &1))
        |> Enum.with_index()
        |> Enum.flat_map(fn
          {[{:rest, _} | _] = some, i} -> [{:rest, name.(i), Enum.map(some, &elem(&1, 1))}]
          {some, _} -> some
        end)
    end
  end

  # (a block's and a def's are their own)
  defp locals_set(%{"type" => t}, acc) when t in ["block_node", "lambda_node", "def_node"], do: acc
  defp locals_set(%{"type" => "local_variable_" <> kind, "name" => n} = w, acc) when kind != "read_node", do: locals_set(w["value"], [n | acc])
  defp locals_set(%{} = n, acc), do: Enum.reduce(Map.values(n), acc, &locals_set/2)
  defp locals_set(l, acc) when is_list(l), do: Enum.reduce(l, acc, &locals_set/2)
  defp locals_set(_, acc), do: acc

  defp ties?(%{"type" => t}) when t in ["local_variable_write_node", "local_variable_operator_write_node", "local_variable_or_write_node",
                                        "local_variable_and_write_node", "multi_write_node", "return_node"], do: true
  defp ties?(%{"type" => "def_node"}), do: false
  defp ties?(%{} = n), do: Enum.any?(Map.values(n), &ties?/1)
  defp ties?(l) when is_list(l), do: Enum.any?(l, &ties?/1)
  defp ties?(_), do: false

  # what a hook's statement is in the body of the class it's given; nil when it isn't one there
  defp in_base(st, base, full) do
    case st do
      %{"type" => "call_node", "name" => ce, "receiver" => %{"type" => "local_variable_read_node", "name" => ^base},
        "block" => %{"type" => "block_node", "body" => %{"body" => body}}}
      when ce in ["class_eval", "module_eval", "instance_eval"] ->
        body

      # `base.send :include, M`
      %{"type" => "call_node", "name" => "send", "receiver" => %{"type" => "local_variable_read_node", "name" => ^base},
        "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => m} | rest]} = args} = c ->
        in_base(%{c | "name" => m, "arguments" => if(rest != [], do: %{args | "arguments" => rest})}, base, full)

      # (`base.extend self`: the module)
      %{"type" => "call_node", "receiver" => %{"type" => "local_variable_read_node", "name" => ^base}, "block" => nil} = c ->
        if refs_local?(c["arguments"], base), do: nil, else: [%{c | "receiver" => nil, "arguments" => named_self(c["arguments"], full)}]

      # `class << base; attr_accessor :x; end`
      %{"type" => "singleton_class_node", "expression" => %{"type" => "local_variable_read_node", "name" => ^base} = e} = sc ->
        [%{sc | "expression" => %{"type" => "self_node", "line" => e["line"]}}]

      _ ->
        nil
    end
  end

  defp named_self(%{"type" => "self_node", "line" => l}, full), do: named(full, l)
  defp named_self(%{} = n, full), do: Map.new(n, fn {k, v} -> {k, named_self(v, full)} end)
  defp named_self(l, full) when is_list(l), do: Enum.map(l, &named_self(&1, full))
  defp named_self(v, _), do: v

  defp named(full, l), do: full |> String.split("::") |> Enum.reduce(nil, &%{"type" => "constant_path_node", "parent" => &2, "name" => &1, "line" => l})

  defp hook_call(full, name, l) do
    %{"type" => "call_node", "receiver" => named(full, l), "name" => name, "block" => nil, "line" => l,
      "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [%{"type" => "self_node", "line" => l}]}}
  end

  defp refs_local?(%{"type" => "local_variable_read_node", "name" => n}, n), do: true
  defp refs_local?(%{} = m, n), do: Enum.any?(Map.values(m), &refs_local?(&1, n))
  defp refs_local?(l, n) when is_list(l), do: Enum.any?(l, &refs_local?(&1, n))
  defp refs_local?(_, _), do: false

  # --- ActiveSupport::Concern, at compile time ---
  # `module M; extend ActiveSupport::Concern; included do … end; class_methods do … end`:
  # `include M` in a class runs, in its body, the included blocks of M's own
  # concern dependencies, then `class << self` with M's class methods
  # (class_methods / module ClassMethods), then M's included block

  defp concern?(stmts) do
    Enum.any?(stmts, fn
      %{"type" => "call_node", "receiver" => nil, "name" => "extend", "arguments" => %{"arguments" => [m]}} ->
        (RuBEAM.Compiler.Namespaces.path_name(m) || "") in ["ActiveSupport::Concern", "Concern", "::ActiveSupport::Concern"]

      _ ->
        false
    end)
  end

  # module full name -> bodies of its `module ClassMethods` and `class_methods do` (every reopening, in order)
  defp class_methods_bodies(%{"type" => t} = n, owner, acc) when t in ["class_node", "module_node"] do
    full = scoped(owner, RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || n["name"])
    stmts = (n["body"] && n["body"]["body"]) || []

    acc =
      Enum.reduce(stmts, acc, fn
        %{"type" => "module_node", "constant_path" => %{"type" => "constant_read_node", "name" => "ClassMethods"}} = m, acc ->
          Map.update(acc, full, [(m["body"] && m["body"]["body"]) || []], &(&1 ++ [(m["body"] && m["body"]["body"]) || []]))

        # (its constants are looked up from the concern, not from ClassMethods)
        %{"type" => "call_node", "receiver" => nil, "name" => "class_methods", "block" => %{"type" => "block_node"} = b}, acc ->
          block = {:block, (b["body"] && b["body"]["body"]) || []}
          Map.update(acc, full, [block], &(&1 ++ [block]))

        _, acc ->
          acc
      end)

    class_methods_bodies(stmts, full, acc)
  end

  defp class_methods_bodies(list, owner, acc) when is_list(list), do: Enum.reduce(list, acc, &class_methods_bodies(&1, owner, &2))
  defp class_methods_bodies(%{} = n, owner, acc), do: Enum.reduce(Map.values(n), acc, &class_methods_bodies(&1, owner, &2))
  defp class_methods_bodies(_, _owner, acc), do: acc

  # class full name -> its superclass as it's written, or nil
  defp written_supers(%{"type" => t} = n, owner, acc) when t in ["class_node", "module_node"] do
    full = scoped(owner, RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || n["name"])
    sup = n["superclass"] && RuBEAM.Compiler.Namespaces.path_name(n["superclass"])
    # (`class Chat < ::Chat` in a module: the one at the top, not itself)
    sup = if sup && RuBEAM.Compiler.Namespaces.rooted?(n["superclass"]), do: "::" <> sup, else: sup
    written_supers((n["body"] && n["body"]["body"]) || [], full, Map.update(acc, full, sup, &(&1 || sup)))
  end

  defp written_supers(list, owner, acc) when is_list(list), do: Enum.reduce(list, acc, &written_supers(&1, owner, &2))
  defp written_supers(%{} = n, owner, acc), do: Enum.reduce(Map.values(n), acc, &written_supers(&1, owner, &2))
  defp written_supers(_, _owner, acc), do: acc

  # a class' superclass, that one's, and so on: whose constants the class has too
  defp superclass_line(owner, seen \\ []) do
    table = Process.get({__MODULE__, :superclasses}, %{})

    with sup when is_binary(sup) <- table[owner],
         around = owner |> String.split("::") |> Enum.drop(-1) |> Enum.scan(&(&2 <> "::" <> &1)) |> Enum.reverse(),
         full when full != nil <- Enum.find(Enum.map(around, &(&1 <> "::" <> sup)) ++ [String.trim_leading(sup, "::")], &is_map_key(table, &1)),
         false <- full in seen do
      [full | superclass_line(full, [full | seen])]
    else
      _ -> []
    end
  end

  # a body that's joined with others, or put in the class: its bare `private`
  # is for its own methods
  defp own_visibility(stmts) do
    stmts
    |> mark_private()
    |> Enum.reject(&match?(%{"type" => "call_node", "receiver" => nil, "name" => v, "arguments" => nil, "block" => nil} when v in ["private", "protected", "public"], &1))
  end

  # a concern's class method: a later concern's version may `super` into it
  defp mark_cm(%{"type" => "def_node"} = d), do: Map.put(d, "__mixin_cm", true)
  defp mark_cm(st), do: st

  # `helper = NavigationHelper`, a constant under another name
  defp fold_const_locals([%{"type" => "local_variable_write_node", "name" => n, "value" => %{"type" => t} = v} | rest]) when t in ["constant_read_node", "constant_path_node"],
    do: rest |> Enum.map(&subst(&1, n, v)) |> fold_const_locals()

  defp fold_const_locals([st | rest]), do: [st | fold_const_locals(rest)]
  defp fold_const_locals([]), do: []

  defp base_to_self(%{"type" => "local_variable_read_node", "name" => n, "line" => l}, n), do: %{"type" => "self_node", "line" => l}

  defp base_to_self(%{"type" => "call_node", "receiver" => %{"type" => "local_variable_read_node", "name" => n}} = c, n),
    do: c |> Map.put("receiver", nil) |> base_to_self(n)

  defp base_to_self(%{} = n, base), do: Map.new(n, fn {k, v} -> {k, base_to_self(v, base)} end)
  defp base_to_self(l, base) when is_list(l), do: Enum.map(l, &base_to_self(&1, base))
  defp base_to_self(x, _), do: x

  defp concern_hooks(full, stmts, acc) do
    # `included do |base| … base.include X`: base is the class whose body this is
    block_body = fn c ->
      body = (c["block"]["body"] && c["block"]["body"]["body"]) || []

      case block_param_names(c["block"]["parameters"]) do
        [base] -> body |> fold_const_locals() |> Enum.map(&base_to_self(&1, base))
        _ -> body
      end
    end
    sclass = fn defs, l ->
      %{"type" => "singleton_class_node", "line" => l, "expression" => %{"type" => "self_node", "line" => l},
        "body" => %{"type" => "statements_node", "line" => l, "body" => defs}}
    end

    # `module ClassMethods` in every reopening of the concern (validates.rb
    # reopens Validations::ClassMethods): its methods resolve constants in
    # ClassMethods; nested classes and constants stay defined there, once
    cms =
      Enum.flat_map(Map.get(Process.get({__MODULE__, :class_methods}, %{}), full, []), fn
        {:block, body} ->
          body |> own_visibility() |> Enum.map(&mark_cm/1)

        body ->
          for st <- own_visibility(body), st["type"] not in ["class_node", "module_node", "constant_write_node"],
              do: st |> tag_clex(full <> "::ClassMethods") |> mark_cm()
      end)

    {incl, deps} =
      Enum.reduce(stmts, {[], []}, fn
        %{"type" => "call_node", "receiver" => nil, "name" => "included", "arguments" => nil, "block" => %{"type" => "block_node"}} = c, {i, d} ->
          {i ++ own_visibility(block_body.(c)), d}

        %{"type" => "call_node", "receiver" => nil, "name" => "include", "arguments" => %{"arguments" => mods}}, {i, d} ->
          {i, d ++ Enum.reverse(mods)}

        _, acc ->
          acc
      end)

    l = 0
    stmts = if(cms == [], do: [], else: [sclass.(redefined(cms), l)]) ++ incl
    entry = %{"concern" => true, "included_deps" => deps}
    entry = if stmts == [], do: entry, else: Map.put(entry, "included", stmts)
    Map.update(acc, full, entry, &Map.merge(&1, entry))
  end

  # `def x` twice in the one ClassMethods: the second takes the first's place, and its `super` is
  # what's above the module. (But for one that an alias in between keeps)
  defp redefined([%{"type" => "def_node", "name" => n} = d | rest]) do
    case Enum.split_while(rest, &(not match?(%{"type" => "def_node", "name" => ^n}, &1))) do
      {_, []} -> [d | redefined(rest)]
      {between, _} -> if Enum.any?(between, &aliases?(&1, n)), do: [d | redefined(rest)], else: redefined(rest)
    end
  end

  defp redefined([st | rest]), do: [st | redefined(rest)]
  defp redefined([]), do: []

  defp aliases?(%{"type" => "call_node", "name" => a, "arguments" => %{"arguments" => [_, old]}}, n) when a in ["alias_method", "alias_method_chain"], do: old["unescaped"] == n
  defp aliases?(%{"type" => "alias_method_node"} = st, n), do: inspect(st["old_name"]) =~ inspect(n)
  defp aliases?(%{"type" => "alias_node", "old_name" => old}, n), do: old == n
  defp aliases?(%{"type" => "def_node"}, _), do: false
  defp aliases?(_, _), do: false

  # statements of a module's hook spliced into an including class keep the
  # module's lexical scope for constants ("__clex"; defs: "__lex")
  defp tag_clex(st, full) do
    parts = String.split(full, "::")
    lex = for i <- length(parts)..1//-1, do: parts |> Enum.take(i) |> Enum.join("::")

    case st do
      %{"type" => "def_node"} -> Map.put_new(st, "__lex", lex)
      %{"type" => "singleton_class_node", "body" => %{"body" => b} = body} ->
        %{st | "body" => %{body | "body" => Enum.map(b, &tag_clex(&1, full))}}
      %{"type" => t} when t in ["class_node", "module_node"] -> st
      %{} -> Map.put(st, "__clex", lex)
      other -> other
    end
  end

  # the full name of the program's module an `include` names, or nil
  defp mixin_name(m, owner, clex) do
    with name when name != nil <- RuBEAM.Compiler.Namespaces.path_name(m) do
      known = Process.get({__MODULE__, :superclasses}, %{})
      scopes = if RuBEAM.Compiler.Namespaces.rooted?(m), do: [], else: clex ++ Enum.reverse(Enum.scan(String.split(owner, "::"), &(&2 <> "::" <> &1)))
      Enum.find(Enum.map(scopes, &(&1 <> "::" <> name)) ++ [name], &is_map_key(known, &1))
    end
  end

  # does the class or module have it, by the includes so far (its own, and those modules')?
  defp includes?(owner, full, had, seen) do
    owner not in seen and Enum.any?(had[owner] || [], &(&1 == full or includes?(&1, full, had, [owner | seen])))
  end

  defp own_included_hook?(full) do
    not concern_owner?(full) and MapSet.member?(Process.get({__MODULE__, :included_defs}, MapSet.new()), full)
  end

  # the modules with a `def self.included`
  defp included_defs(%{"type" => t} = n, owner, acc) when t in ["class_node", "module_node"] do
    full = scoped(owner, RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || n["name"])
    stmts = List.wrap((n["body"] && n["body"]["body"]) || [])
    hook? = fn d -> match?(%{"type" => "def_node", "name" => n} when n in ["included", "append_features"], d) end

    own? =
      Enum.any?(stmts, fn
        %{"type" => "singleton_class_node", "body" => %{"body" => b}} when is_list(b) -> Enum.any?(b, hook?)
        st -> hook?.(st)
      end)

    included_defs(stmts, full, if(own?, do: MapSet.put(acc, full), else: acc))
  end

  defp included_defs(l, owner, acc) when is_list(l), do: Enum.reduce(l, acc, &included_defs(&1, owner, &2))
  defp included_defs(%{"type" => "def_node"}, _, acc), do: acc
  defp included_defs(%{} = n, owner, acc), do: Enum.reduce(Map.values(n), acc, &included_defs(&1, owner, &2))
  defp included_defs(_, _, acc), do: acc

  defp concern_owner?(owner), do: get_in(Process.get({__MODULE__, :hooks}, %{}), [owner, "concern"]) == true

  # `extend M` / `include M` where M's hook class_evals the base: its statements
  # run in this body, right after
  defp hook_stmts(kind, mods, owner, seen, clex \\ []) do
    table = Process.get({__MODULE__, :hooks}, %{})

    Enum.flat_map(mods, fn m ->
      case RuBEAM.Compiler.Namespaces.path_name(m) do
        nil -> []
        name ->
          scopes = Enum.scan(String.split(owner, "::"), &(&2 <> "::" <> &1))
          # (an `include` spliced from another module's hook: looked up where it
          # was written first)
          candidates = Enum.map(clex ++ Enum.reverse(scopes), &(&1 <> "::" <> name))
          # (last, as in Ruby: a module of the superclass', and one at the top level.
          # The first there is, with a hook or none)
          known = Process.get({__MODULE__, :superclasses}, %{})
          find = fn names -> Enum.find(names, &(is_map_key(table, &1) or is_map_key(known, &1))) end

          case find.(candidates) || find.(Enum.map(superclass_line(owner), &(&1 <> "::" <> name)) ++ [name]) do
            full when not is_map_key(table, full) ->
              []

            full ->
              if MapSet.member?(seen, full) do
                []
              else
                seen = MapSet.put(seen, full)
                at = Process.get({__MODULE__, :at}, 0)
                {late, deps} = if(kind == "included", do: table[full]["included_deps"] || [], else: []) |> Enum.split_with(&is_map_key(&1, "__from"))
                deps = for(%{"__from" => from} = m <- late, from <= at, not MapSet.member?(seen, mixin_name(m, full, [])), do: late_include(m, full, seen)) ++ hook_stmts(kind, deps, full, seen)
                # (an include among them may lead back here: UrlHelper and
                # NavigationHelper include each other)
                deps ++
                  Enum.map(table[full][kind] || [], fn st ->
                    case tag_clex(st, full) do
                      %{"type" => "call_node", "name" => "include"} = inc -> Map.put(inc, "__expanded", {seen})
                      st -> st
                    end
                  end)
              end
          end
      end
    end)
  end

  # `include Concern if defined?(Concern)`, and the program has it: an include like the others, whose hook runs too
  defp sure_includes(%{"body" => stmts} = body, owner) when is_list(stmts) do
    there? = fn v ->
      name = RuBEAM.Compiler.Namespaces.path_name(v)
      classes = Process.get({__MODULE__, :hook_classes}, %{})
      name && Enum.any?([String.trim_leading(name, "::") | Enum.map(Enum.scan(String.split(owner, "::"), &(&2 <> "::" <> &1)), &(&1 <> "::" <> name))], &is_map_key(classes, &1))
    end

    include? = &match?(%{"type" => "call_node", "receiver" => nil, "name" => m} when m in ["include", "extend", "prepend"], &1)

    stmts =
      Enum.flat_map(stmts, fn
        %{"type" => "if_node", "subsequent" => nil, "statements" => %{"body" => [_ | _] = given},
          "predicate" => %{"type" => "defined_node", "value" => %{"type" => t} = v}} = st when t in ["constant_read_node", "constant_path_node"] ->
          if Enum.all?(given, include?) and there?.(v), do: given, else: [st]

        st ->
          [st]
      end)

    %{body | "body" => stmts}
  end

  defp sure_includes(body, _), do: body

  defp walk(%{"type" => t, "__at" => at} = n, owner) when t in ["class_node", "module_node"] do
    Process.put({__MODULE__, :at}, at)
    walk(Map.delete(n, "__at"), owner)
  end

  defp walk(%{"type" => t} = n, owner) when t in ["class_node", "module_node"] do
    inner = scoped(owner, RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || n["name"])
    body = if(t == "module_node", do: without_later(n["body"], inner, Process.get({__MODULE__, :hooks}, %{})), else: n["body"])
    body = body && body |> through_readers(last_name(n["constant_path"]) || n["name"]) |> sure_includes(inner) |> walk_body(inner)
    Map.put(n, "body", body)
  end



  # `define_method(name) { |a| body }` with a computed name (run at boot by a
  # class-level DSL): the block becomes the hidden instance method
  # `__dm_N(captured locals…, a)` of Object, and the call registers name ->
  # __dm_N with the captured values in the receiving class's dynamic table
  # (Runtime.define_method). Calls to `name` then dispatch to a compiled method.
  defp walk(%{"type" => "call_node", "name" => "define_method", "receiver" => r, "block" => %{"type" => "block_node"} = b,
              "arguments" => %{"arguments" => [name_node]}} = c, owner)
       when r == nil or :erlang.map_get("type", r) == "self_node" do
    case literal_name(name_node) do
      {:ok, _} ->
        walk_map(c, owner)

      _ ->
        dm_register("__define_method", %{"type" => "self_node", "line" => c["line"]}, name_node, b, c["line"], owner)
    end
  end

  # `mod.define_method(name) { … }`: the same for another class or module. (As an
  # ordinary block, its `self` would be the one it's written in: a call in it,
  # `update!(…)`, would go to the class whose method makes it.)
  defp walk(%{"type" => "call_node", "name" => "define_method", "receiver" => %{} = r, "block" => %{"type" => "block_node"} = b,
              "arguments" => %{"arguments" => [name_node]}} = c, owner),
    do: dm_register("__define_method", walk(r, owner), name_node, b, c["line"], owner)

  # `klass.define_singleton_method("before_#{cb}") do |*args, &block| … end`
  # (ActiveModel's define_model_callbacks): the same, registered in the
  # receiver's singleton table
  defp walk(%{"type" => "call_node", "name" => "define_singleton_method", "receiver" => r, "block" => %{"type" => "block_node"} = b,
              "arguments" => %{"arguments" => [name_node]}} = c, owner) do
    l = c["line"]
    dm_register("__define_singleton_method", walk(r || %{"type" => "self_node", "line" => l}, owner), name_node, b, l, owner)
  end

  # `define_method(:x, Kernel.instance_method(:y))`: x calls the core method y
  # (whatever the class defines as y)
  defp walk(%{"type" => "call_node", "name" => "define_method", "receiver" => nil, "block" => nil,
              "arguments" => %{"arguments" => [new, %{"type" => "call_node", "name" => "instance_method", "receiver" => %{"type" => rt},
                                                      "arguments" => %{"arguments" => [old]}}]}} = c, _owner)
       when rt in ["constant_read_node", "constant_path_node", "self_node"] do
    with {:ok, n} <- literal_name(new), {:ok, o} <- literal_name(old) do
      # the core method itself, whatever the class later overrides
      l = c["line"]
      d = "def #{n}(*args, &block) = __object_send(:#{inspect(o) |> String.trim("\"")}, *args, &block)"
      [def_node] = d |> RuBEAM.Parser.parse_string!("(define_method)") |> Map.fetch!("statements") |> Map.fetch!("body") |> reline(l)
      def_node
    else
      _ -> c
    end
  end

  # `class << self`: macros there define singleton methods; same owner for @@x
  defp walk(%{"type" => "singleton_class_node"} = n, owner) do
    outer = Process.put({__MODULE__, :in_singleton}, true)
    body = n["body"] && walk_body(n["body"], owner)
    Process.put({__MODULE__, :in_singleton}, outer)
    Map.put(n, "body", body)
  end

  # `(@@list ||= []) << a << b` -> `@@list ||= []; @@list << a << b`, and of `@@lists[:k] ||= []`
  defp walk(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => rt}, "block" => nil} = n, owner)
       when m in @adds and rt in ["call_node", "parentheses_node"] and not is_map_key(n, "__cv_local") and not is_map_key(n, "__chain") do
    base = RuBEAM.Mutation.added_to(n)

    place =
      with %{"type" => "parentheses_node", "body" => %{"body" => [w]}} <- base do
        case w do
          %{"type" => "class_variable_or_write_node", "name" => cv} ->
            {w, %{"type" => "class_variable_read_node", "name" => cv, "line" => w["line"]}}

          %{"type" => "index_or_write_node", "receiver" => %{"type" => "class_variable_read_node"} = r, "arguments" => %{"arguments" => [k]} = args} ->
            if RuBEAM.Mutation.plain_key?(k), do: {w, %{"type" => "call_node", "name" => "[]", "receiver" => r, "arguments" => args, "block" => nil, "line" => w["line"]}}

          _ ->
            nil
        end
      end

    case place do
      {w, read} ->
        walk(%{"type" => "parentheses_node", "line" => n["line"], "body" => %{"type" => "statements_node", "line" => n["line"], "body" => [w, replace_base(n, base, read)]}}, owner)

      _ ->
        case class_variable?(base) && RuBEAM.Mutation.chain_of_adds(n) do
          %{} = one_by_one -> walk(one_by_one, owner)
          _ -> walk(Map.put(n, "__chain", true), owner)
        end
    end
  end

  # `@@cache[a][b] ||= v` / `@@list[i] = x` / `@@log << x`: the class variable
  # is copied to a local, mutated there, and written back
  defp walk(%{"type" => t} = n, owner)
       when t in ["index_or_write_node", "index_and_write_node", "index_operator_write_node", "call_node"] and
              not is_map_key(n, "__cv_local") do
    case cvar_root(n) do
      {:ok, cv} ->
        l = n["line"]
        u = RuBEAM.Fresh.id(l)
        {tmp, res} = {"__cv#{u}", "__cvr#{u}"}
        rd = fn name -> %{"type" => "local_variable_read_node", "name" => name, "line" => l} end
        wr = fn name, val -> %{"type" => "local_variable_write_node", "name" => name, "value" => val, "line" => l} end
        # (`@@list << add(:x).size`, where add changes @@list too: the arguments first)
        {n, args} = if t == "call_node", do: RuBEAM.Mutation.in_turn(n, "__cva#{u}", l), else: {n, []}
        inner = n |> replace_cvar_root(cv, rd.(tmp)) |> Map.put("__cv_local", true)

        walk(%{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => args ++ [
          wr.(tmp, %{"type" => "class_variable_read_node", "name" => cv, "line" => l}),
          wr.(res, inner),
          %{"type" => "class_variable_write_node", "name" => cv, "value" => rd.(tmp), "line" => l},
          rd.(res)
        ]}}, owner)

      # not a class variable's: the remaining clauses (Thread.current[…], …)
      :error ->
        walk(Map.put(n, "__cv_local", true), owner)
    end
  end

  defp walk(%{"type" => "class_variable_read_node", "name" => v} = n, owner), do: get(owner, v, n["line"])

  defp walk(%{"type" => "class_variable_write_node", "name" => v} = n, owner),
    do: set(owner, v, walk(n["value"], owner), n["line"])

  defp walk(%{"type" => "class_variable_operator_write_node", "name" => v} = n, owner) do
    l = n["line"]
    set(owner, v, call(get(owner, v, l), n["binary_operator"], [walk(n["value"], owner)], l), l)
  end

  defp walk(%{"type" => t, "name" => v} = n, owner) when t in ["class_variable_or_write_node", "class_variable_and_write_node"] do
    l = n["line"]
    kind = if t == "class_variable_or_write_node", do: "or_node", else: "and_node"
    %{"type" => kind, "line" => l, "left" => get(owner, v, l), "right" => set(owner, v, walk(n["value"], owner), l)}
  end

  # `begin … rescue … retry end` -> a loop (every `retry` last in its branch)
  defp walk(%{"type" => "begin_node", "rescue_clause" => r} = b, owner) when r != nil do
    b = Map.new(b, fn {k, v} -> {k, walk(v, owner)} end)

    b = if has_retry?(b["rescue_clause"]), do: %{b | "rescue_clause" => hoist_retries(b["rescue_clause"])}, else: b

    if has_retry?(b["rescue_clause"]) and retry_tail?(b["rescue_clause"]) do
      l = b["line"]
      id = RuBEAM.Fresh.id(l)
      flag = "__retry_#{id}"
      res = "__res_#{id}"
      lw = fn name, v -> %{"type" => "local_variable_write_node", "name" => name, "value" => v, "line" => l} end
      lr = fn name -> %{"type" => "local_variable_read_node", "name" => name, "line" => l} end
      tru = %{"type" => "true_node", "line" => l}
      inner = %{b | "rescue_clause" => replace_retry(b["rescue_clause"], lw.(flag, tru))}

      loop = %{"type" => "while_node", "line" => l, "predicate" => lr.(flag),
               "statements" => %{"type" => "statements_node", "line" => l,
                                 "body" => [lw.(flag, %{"type" => "false_node", "line" => l}), lw.(res, inner)]}}

      %{"type" => "parentheses_node", "line" => l,
        "body" => %{"type" => "statements_node", "line" => l, "body" => [lw.(flag, tru), lw.(res, %{"type" => "nil_node", "line" => l}), loop, lr.(res)]}}
    else
      b
    end
  end

  # `Thread.current[:k]` / `Thread.current[:k] = v` / `||=`: a thread's locals
  # are its process's (the process dictionary); there's no object to mutate
  defp walk(%{"type" => "call_node", "name" => m, "receiver" => r} = c, owner) when m in ["[]", "thread_variable_get", "key?"] do
    case {thread_current?(r), args_of(c)} do
      {true, [k]} -> tl(if(m == "key?", do: "__tl_key?", else: "__tl_get"), [walk(k, owner)], c["line"])
      _ -> walk_map(c, owner)
    end
  end

  defp walk(%{"type" => "call_node", "name" => m, "receiver" => r} = c, owner) when m in ["[]=", "thread_variable_set"] do
    case {thread_current?(r), args_of(c)} do
      {true, [k, v]} -> tl("__tl_set", [walk(k, owner), walk(v, owner)], c["line"])
      _ -> walk_map(c, owner)
    end
  end

  defp walk(%{"type" => t, "receiver" => r} = n, owner) when t in ["index_or_write_node", "index_and_write_node"] do
    if thread_current?(r),
      do: walk(Map.merge(n, %{"type" => "index_operator_write_node", "binary_operator" => if(t == "index_or_write_node", do: "||", else: "&&")}), owner),
      else: walk_map(n, owner)
  end

  defp walk(%{"type" => "index_operator_write_node", "receiver" => r} = n, owner) do
    case {thread_current?(r), args_of(n)} do
      {true, [k]} ->
        l = n["line"]
        k = walk(k, owner)
        v = walk(n["value"], owner)
        get = tl("__tl_get", [k], l)

        case n["binary_operator"] do
          "||" -> %{"type" => "or_node", "line" => l, "left" => get, "right" => tl("__tl_set", [k, v], l)}
          "&&" -> %{"type" => "and_node", "line" => l, "left" => get, "right" => tl("__tl_set", [k, v], l)}
          op -> tl("__tl_set", [k, call(get, op, [v], l)], l)
        end

      _ ->
        walk_map(n, owner)
    end
  end

  defp walk(%{} = n, owner), do: walk_map(n, owner)
  defp walk(list, owner) when is_list(list), do: Enum.map(list, &walk(&1, owner))
  defp walk(other, _owner), do: other

  # a define_method block as the hidden method __dm_N (captured locals first),
  # and the call registering it under the computed name on `recv`
  defp dm_register(reg_name, recv, name_node, b, l, owner) do
    target = "__dm_#{RuBEAM.Fresh.id(l)}"
    bparams = b["parameters"] && b["parameters"]["parameters"]
    caps = free_locals(b)
    cap_params = Enum.map(caps, &%{"type" => "required_parameter_node", "name" => &1, "line" => l})
    empty = %{"type" => "parameters_node", "line" => l, "requireds" => [], "optionals" => [], "rest" => nil, "posts" => [],
              "keywords" => [], "keyword_rest" => nil, "block" => nil}
    params = Map.update!(Map.merge(empty, bparams || %{}), "requireds", &(cap_params ++ (&1 || [])))
    parts = String.split(owner, "::")
    lex = if owner == "Object", do: [], else: for(i <- length(parts)..1//-1, do: parts |> Enum.take(i) |> Enum.join("::"))

    d = %{"type" => "def_node", "name" => target, "line" => l, "receiver" => nil, "parameters" => params, "body" => b["body"], "__lex" => lex}
    Process.put({__MODULE__, :dm_defs}, [d |> RuBEAM.Desugar.posts() |> walk(owner) | Process.get({__MODULE__, :dm_defs}, [])])

    %{"type" => "call_node", "name" => reg_name, "line" => l, "block" => nil, "receiver" => recv,
      "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [
        walk(name_node, owner),
        %{"type" => "string_node", "unescaped" => target, "line" => l},
        %{"type" => "array_node", "line" => l, "elements" => Enum.map(caps, &%{"type" => "local_variable_read_node", "name" => &1, "line" => l})}
      ]}}
  end

  # Calls through a reader of the same class (`registrations[k] = v` with
  # `attr_reader :registrations`; `registry.register(…)` with a class-level
  # `attr_accessor :registry`): the receiver is the ivar, so the mutation is
  # the method's own (rebinding self) instead of a lost temporary's.
  defp through_readers(%{"type" => "statements_node", "body" => stmts} = b, cname) when is_list(stmts) do
    readers = fn list ->
      for %{"type" => "call_node", "receiver" => nil, "name" => k, "arguments" => %{"arguments" => args}} <- list,
          k in ~w(attr_reader attr_accessor),
          a <- args, {:ok, name} <- [literal_name(a)], into: MapSet.new(), do: name
    end

    # `private attr_reader :x` too
    unwrapped =
      Enum.flat_map(stmts, fn
        %{"type" => "call_node", "receiver" => nil, "name" => v, "arguments" => %{"arguments" => [%{"type" => "call_node"} = inner]}}
        when v in ~w(private protected public) -> [inner]
        st -> [st]
      end)

    # (not one a subclass overrides with a method: the call has to reach that.
    # Those changes go back through the reader.)
    inst = MapSet.difference(readers.(unwrapped), defined_below(cname))

    # memoizing readers (`def context_for_validation = @x ||= Ctx.new`): name -> the `||=`
    # (not one a subclass overrides either: Rails::Engine::Configuration#root=
    # writes `paths.path = …`, and Application::Configuration's `paths` adds
    # its own paths to the engine's)
    below = defined_in_subclasses(cname)

    memo =
      for st <- unwrapped,
          %{"type" => "def_node", "receiver" => nil, "parameters" => nil, "name" => name, "body" => body} <- (if st["type"] == "def_node", do: [st], else: []),
          not MapSet.member?(below, name),
          %{"type" => "instance_variable_or_write_node"} = w <- [memo_body(body)],
          into: %{}, do: {name, w}

    Process.put({__MODULE__, :memo_readers}, memo)

    sing =
      for(%{"type" => "singleton_class_node", "expression" => %{"type" => "self_node"}, "body" => %{"body" => sb}} <- stmts, is_list(sb), do: sb)
      |> Enum.concat()
      |> readers.()

    if MapSet.size(inst) == 0 and MapSet.size(sing) == 0 and memo == %{} do
      b
    else
      %{b | "body" => Enum.map(stmts, &reader_defs(&1, inst, sing))}
    end
  end

  defp through_readers(other, _), do: other

  # every class's and module's (by last name) parameterless methods, the
  # modules it includes, and its subclasses
  defp class_defs(ast) do
    nodes = collect(ast, fn %{"type" => t} = n when t in ["class_node", "module_node"] -> n; _ -> nil end)

    Enum.reduce(nodes, {%{}, %{}}, fn n, {defs, below} ->
      name = last_name(n["constant_path"]) || n["name"]
      stmts = case n["body"] do %{"body" => b} when is_list(b) -> Enum.flat_map(b, &unwrap_visibility/1); _ -> [] end
      own = for %{"type" => "def_node", "receiver" => nil, "name" => m, "parameters" => nil} <- stmts, do: m
      mods = for %{"type" => "call_node", "receiver" => nil, "name" => "include", "arguments" => %{"arguments" => as}} <- stmts, a <- as, m = last_name(a), do: m
      defs = Map.update(defs, name, {MapSet.new(own), mods}, fn {o, ms} -> {MapSet.union(o, MapSet.new(own)), mods ++ ms} end)
      below = if s = last_name(n["superclass"]), do: Map.update(below, s, [name], &[name | &1]), else: below
      {defs, below}
    end)
  end

  defp unwrap_visibility(%{"type" => "call_node", "receiver" => nil, "name" => v, "arguments" => %{"arguments" => [%{"type" => "def_node"} = d]}})
       when v in ~w(private protected public), do: [d]

  defp unwrap_visibility(st), do: [st]

  defp last_name(%{"type" => t, "name" => n}) when t in ["constant_read_node", "constant_path_node"], do: n
  defp last_name(_), do: nil

  # methods of the class itself and of everything that inherits from it
  defp defined_below(cname) do
    {defs, below} = Process.get({__MODULE__, :class_defs}, {%{}, %{}})
    below |> descend([cname], MapSet.new()) |> Enum.reduce(MapSet.new(), fn c, acc ->
      {own, mods} = Map.get(defs, c, {MapSet.new(), []})
      mods = if c == cname, do: [], else: mods
      Enum.reduce(mods, MapSet.union(acc, own), fn m, acc -> MapSet.union(acc, elem(Map.get(defs, m, {MapSet.new(), []}), 0)) end)
    end)
  end

  # (the subclasses' own methods and their modules', not the class's. Classes
  # are known here by their last name, and Rails has three `Configuration`s,
  # each a subclass of the one before: a method defined more than once under
  # the class's name may be a subclass's override too)
  defp defined_in_subclasses(cname) do
    {defs, below} = Process.get({__MODULE__, :class_defs}, {%{}, %{}})

    subs =
      below |> descend([cname], MapSet.new()) |> MapSet.delete(cname) |> Enum.reduce(MapSet.new(), fn c, acc ->
        {own, mods} = Map.get(defs, c, {MapSet.new(), []})
        Enum.reduce(mods, MapSet.union(acc, own), fn m, acc -> MapSet.union(acc, elem(Map.get(defs, m, {MapSet.new(), []}), 0)) end)
      end)

    twice = for {{^cname, m}, n} <- Process.get({__MODULE__, :def_counts}, %{}), n > 1, into: MapSet.new(), do: m
    MapSet.union(subs, twice)
  end

  # {class's last name, method} -> how many class bodies define it
  defp def_counts(ast) do
    nodes = collect(ast, fn %{"type" => t} = n when t in ["class_node", "module_node"] -> n; _ -> nil end)

    Enum.reduce(nodes, %{}, fn n, acc ->
      name = last_name(n["constant_path"]) || n["name"]
      stmts = case n["body"] do %{"body" => b} when is_list(b) -> Enum.flat_map(b, &unwrap_visibility/1); _ -> [] end
      own = for %{"type" => "def_node", "receiver" => nil, "name" => m, "parameters" => nil} <- stmts, uniq: true, do: m
      Enum.reduce(own, acc, fn m, acc -> Map.update(acc, {name, m}, 1, &(&1 + 1)) end)
    end)
  end

  defp descend(_below, [], seen), do: seen

  defp descend(below, [c | rest], seen),
    do: if(c in seen, do: descend(below, rest, seen), else: descend(below, Map.get(below, c, []) ++ rest, MapSet.put(seen, c)))

  defp reader_defs(%{"type" => "def_node", "receiver" => nil} = d, inst, _sing), do: %{d | "body" => mut_recv(d["body"], inst)}
  defp reader_defs(%{"type" => "def_node", "receiver" => %{"type" => "self_node"}} = d, _inst, sing), do: class_level(fn -> %{d | "body" => mut_recv(d["body"], sing)} end)

  defp reader_defs(%{"type" => "singleton_class_node", "body" => %{"body" => sb} = body} = sc, _inst, sing) when is_list(sb),
    do: class_level(fn -> %{sc | "body" => %{body | "body" => Enum.map(sb, &reader_defs(&1, sing, sing))}} end)

  defp reader_defs(%{"type" => "call_node", "receiver" => nil, "name" => v, "arguments" => %{"arguments" => [%{"type" => "def_node"} = d]} = a} = c, inst, sing)
       when v in ~w(private protected public),
       do: %{c | "arguments" => %{a | "arguments" => [reader_defs(d, inst, sing)]}}

  defp reader_defs(st, _, _), do: st

  # (in a class method, `styles[k] = v` is the class's own `styles`, not the instances' `@styles ||= …`)
  defp class_level(f) do
    memo = Process.put({__MODULE__, :memo_readers}, %{})
    r = f.()
    Process.put({__MODULE__, :memo_readers}, memo)
    r
  end

  @index_writes ~w(index_or_write_node index_and_write_node index_operator_write_node)

  defp mut_recv(%{"type" => t} = n, _attrs) when t in ~w(def_node class_node module_node singleton_class_node), do: n

  # (`own << a << b`: the whole chain after `@own ||= []`)
  defp mut_recv(%{"type" => "call_node", "name" => m, "block" => nil, "receiver" => %{"type" => "call_node", "name" => m2, "block" => nil}} = n, attrs)
       when m in @adds and m2 in @adds do
    with %{"type" => "call_node", "receiver" => nil, "name" => a, "arguments" => nil, "block" => nil, "line" => l} = base <- RuBEAM.Mutation.added_to(n),
         %{} = w <- Process.get({__MODULE__, :memo_readers}, %{})[a] do
      read = %{"type" => "instance_variable_read_node", "name" => w["name"], "line" => l}
      %{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => [w, chain_on(n, base, read, attrs)]}}
    else
      _ -> Map.new(n, fn {k, v} -> {k, mut_recv(v, attrs)} end)
    end
  end

  defp mut_recv(%{"type" => t, "receiver" => %{"type" => "call_node", "receiver" => nil, "name" => a, "arguments" => nil, "block" => nil} = r} = n, attrs)
       when t == "call_node" or t in @index_writes do
    n = Map.new(n, fn {k, v} -> {k, if(k == "receiver", do: v, else: mut_recv(v, attrs))} end)

    memo = Process.get({__MODULE__, :memo_readers}, %{})

    cond do
      MapSet.member?(attrs, a) ->
        %{n | "receiver" => %{"type" => "instance_variable_read_node", "name" => "@" <> a, "line" => r["line"]}}

      # through a memoizing reader: `(@x ||= Ctx.new; @x.context = c)`
      (w = memo[a]) && (t in @index_writes or RuBEAM.Mutation.mutator?(n["name"])) ->
        l = r["line"]
        %{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => [
          w, %{n | "receiver" => %{"type" => "instance_variable_read_node", "name" => w["name"], "line" => l}}]}}

      true ->
        n
    end
  end

  defp mut_recv(%{} = n, attrs), do: Map.new(n, fn {k, v} -> {k, mut_recv(v, attrs)} end)
  defp mut_recv(l, attrs) when is_list(l), do: Enum.map(l, &mut_recv(&1, attrs))
  defp mut_recv(x, _), do: x

  defp chain_on(base, base, read, _), do: read
  defp chain_on(n, base, read, attrs), do: Map.new(n, fn {"receiver", r} -> {"receiver", chain_on(r, base, read, attrs)}; {k, v} -> {k, mut_recv(v, attrs)} end)

  defp memo_body(%{"type" => "statements_node", "body" => [st]}), do: memo_body(st)
  defp memo_body(%{"type" => "parentheses_node", "body" => b}), do: memo_body(b)
  defp memo_body(%{"type" => "instance_variable_or_write_node"} = w), do: w
  defp memo_body(_), do: nil

  defp walk_body(%{"type" => "statements_node", "body" => stmts} = b, owner) do
    # `LOGGER_METHODS = %w[…]` (optionally .freeze): known to the unroller below
    lits =
      for %{"type" => "constant_write_node", "name" => c, "value" => v} <- stmts,
          # (an empty one is there to be filled)
          els = literal_array(v), els not in [nil, []], into: %{}, do: {c, els}

    Process.put({__MODULE__, :lits, owner}, Map.merge(Process.get({__MODULE__, :lits, owner}, %{}), lits))
    stmts = mark_private(stmts)
    %{b | "body" => Enum.flat_map(stmts, fn st -> (body_stmt(st, owner) ++ walk(back_writer(st), owner)) |> keep_private(st) |> keep_clex(st) end)}
  end

  defp walk_body(other, owner), do: walk(other, owner)

  # private and protected methods marked as such ("__private" => :private or
  # :protected), on the def, attr_* or define_method that makes them. (`private
  # :x` of a method from elsewhere, an accessor's writer alone: the compiler's
  # class_stmt reads those.)
  @doc false
  @attrs ~w(attr_reader attr_writer attr_accessor)
  def mark_private(stmts) do
    # name (`self.x` for a class method) -> its last visibility and where it's given
    named =
      for {%{"type" => "call_node", "receiver" => nil, "name" => v, "arguments" => %{"arguments" => as}}, i} <- Enum.with_index(stmts),
          {kind, pre} <- List.wrap(named_visibility(v)),
          %{"type" => t} = a when t in ["symbol_node", "string_node"] <- as, into: %{}, do: {pre <> (a["unescaped"] || a["value"]), {i, kind}}

    given = fn name, i, default ->
      case named do
        %{^name => {at, kind}} when at > i -> kind
        _ -> default
      end
    end

    mark = fn st, kind -> if(kind == :public, do: st, else: Map.put(st, "__private", kind)) end

    {out, _} =
      stmts
      |> Enum.with_index()
      |> Enum.flat_map_reduce(:public, fn
        {%{"type" => "def_node", "receiver" => nil, "name" => n} = d, i}, vis ->
          {[mark.(d, given.(n, i, vis))], vis}

        {%{"type" => "def_node", "receiver" => %{"type" => "self_node"}, "name" => n} = d, i}, vis ->
          {[mark.(d, given.("self." <> n, i, :public))], vis}

        {%{"type" => "call_node", "receiver" => nil, "name" => k, "arguments" => %{"arguments" => as} = args} = c, i}, vis when k in @attrs ->
          kinds =
            for a <- as do
              n = a["unescaped"] || a["value"] || ""
              r = given.(n, i, vis)
              w = given.(n <> "=", i, vis)

              case k do
                "attr_reader" -> r
                "attr_writer" -> w
                _ -> if(r == w, do: r, else: vis)
              end
            end

          if Enum.uniq(kinds) in [[], [:public]],
            do: {[c], vis},
            else: {Enum.zip_with(as, kinds, fn a, kind -> mark.(%{c | "arguments" => %{args | "arguments" => [a]}}, kind) end), vis}

        {%{"type" => "call_node", "receiver" => nil, "name" => "define_method"} = c, _}, vis ->
          {[mark.(c, vis)], vis}

        {%{"type" => "call_node", "receiver" => nil, "name" => v, "arguments" => nil, "block" => nil} = c, _}, _ when v in ["private", "protected", "public"] ->
          {[c], String.to_atom(v)}

        # (`private define_method(:x) { … }`: as one of its own, marked)
        {%{"type" => "call_node", "receiver" => nil, "name" => v,
           "arguments" => %{"arguments" => [%{"type" => "call_node", "receiver" => nil, "name" => "define_method"} = dm]}}, _}, vis
        when v in ["private", "protected", "public"] ->
          {[mark.(dm, String.to_atom(v))], vis}

        {%{"type" => "call_node", "receiver" => nil, "name" => v, "arguments" => %{"arguments" => as} = args} = c, _}, vis
        when v in ["private", "protected", "public", "private_class_method"] ->
          {kind, _} = named_visibility(v)

          as =
            Enum.map(as, fn
              %{"type" => "def_node"} = d when kind == :public -> Map.put(d, "__public", true)
              %{"type" => "def_node"} = d -> mark.(d, kind)
              %{"type" => "call_node", "receiver" => nil, "name" => k} = a when k in @attrs -> mark.(a, kind)
              a -> a
            end)

          # (`private def x`: the method, marked, for what puts a class's methods together)
          if as != [] and Enum.all?(as, &(&1["type"] == "def_node")),
            do: {as, vis},
            else: {[%{c | "arguments" => %{args | "arguments" => as}}], vis}

        {st, _}, vis ->
          {[st], vis}
      end)

    out
  end

  defp named_visibility(v) when v in ["private", "protected", "public"], do: {String.to_atom(v), ""}
  defp named_visibility("private_class_method"), do: {:private, "self."}
  defp named_visibility("public_class_method"), do: {:public, "self."}
  defp named_visibility(_), do: nil

  # what a marked macro (`attr_writer`, `define_method`) became is marked too
  defp keep_private(out, %{"__private" => kind}) do
    Enum.map(out, fn
      %{"type" => "def_node"} = d -> Map.put_new(d, "__private", kind)
      %{"type" => "call_node", "receiver" => nil, "name" => k} = c when k in @attrs -> Map.put_new(c, "__private", kind)
      st -> st
    end)
  end

  defp keep_private(out, _), do: out

  # `def cache = @cache[Process.pid]` is a reader of one element: a mutation of
  # what it returned (`cache[k] = v`) goes back there, through a hidden writer
  # (see Runtime.write_through)
  defp back_writer(%{"type" => "call_node", "receiver" => nil, "name" => vis, "arguments" => %{"arguments" => [%{"type" => "def_node"} = d]}})
       when vis in ["private", "protected", "public"],
       do: back_writer(d)

  defp back_writer(%{"type" => "def_node", "receiver" => nil, "parameters" => nil, "name" => name, "line" => l,
                     "body" => %{"body" => [%{"type" => "call_node", "name" => "[]", "block" => nil, "receiver" => %{"type" => "instance_variable_read_node"},
                                              "arguments" => %{"arguments" => [key]} = args} = read]} = body} = d) do
    if RuBEAM.Mutation.plain_key?(key) and Regex.match?(~r/\A[a-z_]\w*\z/, name) do
      val = %{"type" => "local_variable_read_node", "name" => "__v", "line" => l}
      write = %{read | "name" => "[]=", "arguments" => %{args | "arguments" => [key, val]}}
      ps = %{"type" => "parameters_node", "line" => l, "optionals" => [], "rest" => nil, "posts" => [], "keywords" => [], "keyword_rest" => nil,
             "block" => nil, "requireds" => [%{"type" => "required_parameter_node", "name" => "__v", "line" => l}]}

      [%{d | "name" => "__back_#{name}=", "parameters" => ps, "body" => %{body | "body" => [write]}}]
    else
      []
    end
  end

  # `def subscribers = @@subscribers ||= []`, for the instances or the class
  # (ActiveSupport::Subscriber's `subscribers << subscriber`)
  defp back_writer(%{"type" => "def_node", "parameters" => nil, "name" => name, "line" => l,
                     "body" => %{"body" => [%{"type" => t, "name" => cv}]} = body} = d)
       when t in ["class_variable_read_node", "class_variable_or_write_node"] do
    if Regex.match?(~r/\A[a-z_]\w*\z/, name) do
      write = %{"type" => "class_variable_write_node", "name" => cv, "line" => l, "value" => %{"type" => "local_variable_read_node", "name" => "__v", "line" => l}}
      ps = %{"type" => "parameters_node", "line" => l, "optionals" => [], "rest" => nil, "posts" => [], "keywords" => [], "keyword_rest" => nil,
             "block" => nil, "requireds" => [%{"type" => "required_parameter_node", "name" => "__v", "line" => l}]}

      [%{d | "name" => "__back_#{name}=", "parameters" => ps, "body" => %{body | "body" => [write]}}]
    else
      []
    end
  end

  defp back_writer(_), do: []

  # a macro call spliced from a concern (tagged "__clex"): what it generates
  # resolves constants there too
  defp keep_clex(out, %{"__clex" => lex}) do
    Enum.map(out, fn
      %{"type" => "def_node"} = d -> Map.put_new(d, "__lex", lex)
      %{"type" => "singleton_class_node", "body" => %{"body" => b} = body} = sc ->
        %{sc | "body" => %{body | "body" => keep_clex(b, %{"__clex" => lex})}}
      %{"type" => t} = st when t not in ["class_node", "module_node"] -> Map.put_new(st, "__clex", lex)
      other -> other
    end)
  end

  defp keep_clex(out, _), do: out

  # a class/module body statement: macros expand into several

  # `attr_accessor(*PROPERTIES)`, `delegate(*METHODS, to: :x)` with a literal-list
  # constant: its elements spliced in
  defp body_stmt(%{"type" => "call_node", "receiver" => nil, "name" => name,
                   "arguments" => %{"arguments" => [%{"type" => "splat_node"} | _] = args} = a} = c, owner)
       when name != "each" do
    spliced =
      Enum.flat_map(args, fn
        %{"type" => "splat_node", "expression" => e} = sp ->
          case const_lits(e, owner) do
            els when is_list(els) -> els
            _ -> [sp]
          end

        arg ->
          [arg]
      end)

    if spliced == args, do: body_stmt_plain(c, owner), else: body_stmt(%{c | "arguments" => %{a | "arguments" => spliced}}, owner)
  end

  # `abstract :render_payload, :completion_url` (ruby_llm's), where the class or one above it has
  # `def self.abstract(*names) = names.each { |name| define_method(name) { … } }`: the methods it makes
  defp body_stmt(%{"type" => "call_node", "receiver" => nil, "block" => nil, "name" => name, "arguments" => %{"arguments" => [_ | _] = args}} = c, owner) do
    macros = Process.get({__MODULE__, :def_macros}, %{})
    made = Enum.find_value([owner | superclass_line(owner)], &(macros[&1] || %{})[name])

    case if(is_tuple(made), do: made, else: mixed_in(name, owner)) do
      [_ | _] = mixins ->
        Enum.flat_map(mixins, &body_stmt(&1, owner)) ++ body_stmt_plain(c, owner)

      {var, body} ->
        if Enum.all?(args, &(&1["type"] == "symbol_node")),
          do: args |> unroll(var, body) |> Enum.flat_map(&body_stmt(&1, owner)),
          else: body_stmt_plain(c, owner)

      _ ->
        body_stmt_plain(c, owner)
    end
  end

  defp body_stmt(%{"type" => "call_node", "receiver" => nil, "name" => name} = c, owner) do
    case mixed_in(name, owner) do
      [_ | _] = mixins -> Enum.flat_map(mixins, &body_stmt(&1, owner)) ++ body_stmt_plain(c, owner)
      _ -> body_stmt_plain(c, owner)
    end
  end

  defp body_stmt(c, owner), do: body_stmt_plain(c, owner)

  # `acts_as_list` in a class, where a class method `def acts_as_list; include Listed; … end` is given to
  # it by a gem: Ruby includes the module as the method runs, which is too late for a compiled class. So
  # its modules are included by the class's body, just before the call, which finds them there.
  # {methods: %{name => [{the class or module, :own | :instance, its mixins}]}, extended: %{class or module => [modules]},
  #  made: the names given to define_method and define_singleton_method, or in a text that's evaluated,
  #  open: the classes whose body makes class methods by computed names, or that answer any name, and modules that give such,
  #  named: {class or module, :object or :class, a name of `methods` that its body has as a literal} (`make "audited"`, `alias_method :audited, :x`)}
  defp mixing(ast) do
    methods = ast |> class_side_defs("Object", :every, []) |> Enum.group_by(&elem(&1, 0), &Tuple.delete_at(&1, 0))
    methods = Map.filter(methods, fn {_, defs} -> Enum.any?(defs, &(elem(&1, 2) not in [[], :unclear])) end)
    Process.put({__MODULE__, :making}, if(methods == %{}, do: %{}, else: making(ast, %{})))

    if methods == %{},
      do: %{methods: %{}, extended: %{}, made: MapSet.new(), open: MapSet.new(), named: MapSet.new()},
      else: %{methods: methods, extended: given_to(ast, "Object", %{}), made: made_names(ast, MapSet.new()), open: open_classes(ast, "Object", MapSet.new()),
              named: literals(ast, "Object", [:object, :class], methods, MapSet.new())}
  end

  @makers ~w(alias_method define_method define_singleton_method attr_reader attr_writer attr_accessor attr delegate def_delegator def_delegators class_attribute
             mattr_accessor cattr_accessor mattr_reader cattr_reader scope singleton_class)

  # the methods that make others, or may: `def self.make(n) = define_singleton_method(n) { … }`
  defp making(%{"type" => "def_node", "name" => n, "body" => b}, acc), do: if(makes?(b), do: Map.put(acc, n, true), else: acc)
  defp making(%{} = n, acc), do: Enum.reduce(Map.values(n), acc, &making/2)
  defp making(l, acc) when is_list(l), do: Enum.reduce(l, acc, &making/2)
  defp making(_, acc), do: acc

  defp makes?(%{"type" => "call_node", "name" => n}) when n in @makers or n in ~w(class_eval module_eval instance_eval class_exec instance_exec eval send public_send __send__), do: true
  defp makes?(%{} = n), do: Enum.any?(Map.values(n), &makes?/1)
  defp makes?(l) when is_list(l), do: Enum.any?(l, &makes?/1)
  defp makes?(_), do: false

  @object_makers ~w(alias_method define_method attr_reader attr_writer attr_accessor attr delegate def_delegator def_delegators)

  # (side: whose methods those made there are, the class's objects' or its own. Both where a block may run on either)
  defp literals(%{"type" => t} = n, owner, _, methods, acc) when t in ["class_node", "module_node"],
    do: literals(List.wrap((n["body"] && n["body"]["body"]) || []), scoped(owner, RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || n["name"]), [:object], methods, acc)

  defp literals(%{"type" => "singleton_class_node", "body" => b}, owner, _, methods, acc), do: literals(b, owner, [:class], methods, acc)
  defp literals(%{"type" => "def_node"}, _, _, _, acc), do: acc

  defp literals(%{"new_name" => %{"unescaped" => x}}, owner, sides, methods, acc),
    do: if(is_map_key(methods, x), do: for(s <- sides, into: acc, do: {owner, s, x}), else: acc)

  # (what's given to a method that may make one of that name)
  defp literals(%{"type" => "call_node", "name" => n, "arguments" => %{"arguments" => args}} = c, owner, sides, methods, acc) do
    sides_of = if n in @object_makers and c["receiver"] == nil, do: sides, else: [:object, :class]

    acc =
      if n in @makers or is_map_key(Process.get({__MODULE__, :making}, %{}), n),
        do: for(%{"type" => t, "unescaped" => x} when t in ["symbol_node", "string_node"] <- args, is_map_key(methods, x), s <- sides_of, into: acc, do: {owner, s, x}),
        else: acc

    literals([c["receiver"], args, c["block"]], owner, sides, methods, acc)
  end

  defp literals(%{"type" => "block_node"} = n, owner, _, methods, acc), do: Enum.reduce(Map.values(n), acc, &literals(&1, owner, [:object, :class], methods, &2))
  defp literals(%{} = n, owner, sides, methods, acc), do: Enum.reduce(Map.values(n), acc, &literals(&1, owner, sides, methods, &2))
  defp literals(l, owner, sides, methods, acc) when is_list(l), do: Enum.reduce(l, acc, &literals(&1, owner, sides, methods, &2))
  defp literals(_, _, _, _, acc), do: acc

  defp open_classes(%{"type" => t} = n, owner, acc) when t in ["class_node", "module_node"] do
    full = scoped(owner, RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || n["name"])
    stmts = List.wrap((n["body"] && n["body"]["body"]) || [])
    open_classes(stmts, full, if(Enum.any?(stmts, &opens?(&1, if(t == "class_node", do: :object, else: :class))), do: MapSet.put(acc, full), else: acc))
  end

  defp open_classes(%{"type" => "def_node"}, _, acc), do: acc
  defp open_classes(%{} = n, owner, acc), do: Enum.reduce(Map.values(n), acc, &open_classes(&1, owner, &2))
  defp open_classes(l, owner, acc) when is_list(l), do: Enum.reduce(l, acc, &open_classes(&1, owner, &2))
  defp open_classes(_, _, acc), do: acc

  # (side: whose methods a `define_method` there makes)
  defp opens?(%{"type" => "singleton_class_node", "body" => b}, _), do: opens?(b, :class)
  defp opens?(%{"type" => "def_node", "name" => n} = d, side), do: n == "method_missing" and (side == :class or d["receiver"] != nil)
  defp opens?(%{"type" => t}, _) when t in ["class_node", "module_node"], do: false

  defp opens?(%{"type" => "call_node", "name" => n, "arguments" => %{"arguments" => [name | _]}} = c, side) when n in ["define_method", "define_singleton_method"] do
    (name["type"] != "symbol_node" and (side == :class or n == "define_singleton_method" or match?(%{"name" => "singleton_class"}, c["receiver"]))) or opens?(c["block"], side)
  end

  defp opens?(%{} = n, side), do: Enum.any?(Map.values(n), &opens?(&1, side))
  defp opens?(l, side) when is_list(l), do: Enum.any?(l, &opens?(&1, side))
  defp opens?(_, _), do: false

  defp made_names(%{"type" => "call_node", "name" => n, "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => name} | _]}} = c, acc)
       when n in ["define_method", "define_singleton_method"],
       do: c |> Map.delete("name") |> made_names(MapSet.put(acc, name))

  # (`class_eval("def audited; …")`)
  defp made_names(%{"type" => "string_node", "unescaped" => text}, acc) when is_binary(text) do
    if String.contains?(text, "def "),
      do: for([name] <- Regex.scan(~r/\bdef\s+(?:self\.)?(\w+[?!]?)/, text, capture: :all_but_first), into: acc, do: name),
      else: acc
  end

  defp made_names(%{} = n, acc), do: Enum.reduce(Map.values(n), acc, &made_names/2)
  defp made_names(l, acc) when is_list(l), do: Enum.reduce(l, acc, &made_names/2)
  defp made_names(_, acc), do: acc

  # every method a class may have as a class method: its own, and those of modules
  @every_class ~w(Module Class Object Kernel BasicObject)
  defp class_side_defs(%{"type" => t} = n, owner, _, acc) when t in ["class_node", "module_node"] do
    full = scoped(owner, RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || n["name"])
    # (an instance method of Module is every class's)
    kind = if full in @every_class, do: :every, else: if(t == "module_node", do: :instance, else: :none)
    class_side_defs((n["body"] && n["body"]["body"]) || [], full, kind, acc)
  end

  defp class_side_defs(%{"type" => "singleton_class_node", "body" => %{"body" => b}}, owner, _, acc), do: class_side_defs(b, owner, :own, acc)

  defp class_side_defs(%{"type" => "call_node", "name" => "class_methods", "receiver" => nil, "block" => %{"body" => %{"body" => b}}}, owner, _, acc),
    do: class_side_defs(b, owner, :instance, acc)

  defp class_side_defs(%{"type" => "def_node", "name" => name} = d, owner, kind, acc) do
    kind = if match?(%{"type" => "self_node"}, d["receiver"]), do: :own, else: if(d["receiver"] == nil, do: kind, else: :none)
    if kind == :none, do: acc, else: [{name, owner, kind, its_mixins(d, owner)} | acc]
  end

  defp class_side_defs(l, owner, kind, acc) when is_list(l), do: Enum.reduce(l, acc, &class_side_defs(&1, owner, kind, &2))
  defp class_side_defs(%{"type" => "statements_node", "body" => b}, owner, kind, acc), do: class_side_defs(b, owner, kind, acc)
  defp class_side_defs(%{"statements" => %{} = s}, owner, kind, acc), do: class_side_defs(s, owner, kind, acc)
  defp class_side_defs(_, _, _, acc), do: acc

  # The modules a method always mixes in, by name. What it does before that a module's hook could ask for
  # (`@options = options; include Listed`) makes them :unclear, unless the hooks only mix in and define
  defp its_mixins(%{"body" => %{"type" => "statements_node", "body" => stmts}}, owner) do
    {_, found} = Enum.reduce(stmts, {[], []}, fn st, {before, found} ->
      case mixins_of(st) do
        [] -> {[st | before], found}
        ms -> {before, found ++ Enum.map(ms, &{tag_clex(&1, owner), before})}
      end
    end)

    # (a `return` before it, or a question whether it's there: `return if include?(Listed)`, `self < Listed`)
    clear? = fn {m, before} ->
      not Enum.any?(before, &(returns?(&1) or names_mixin?(&1, m))) and
        (Enum.all?(before, &(&1["type"] == "local_variable_write_node")) or quiet_hook?(m, owner))
    end

    if Enum.all?(found, clear?), do: Enum.map(found, &elem(&1, 0)), else: :unclear
  end

  defp its_mixins(_, _), do: []

  defp returns?(%{"type" => "return_node"}), do: true
  defp returns?(%{"type" => t}) when t in ["def_node", "lambda_node"], do: false
  defp returns?(%{} = n), do: Enum.any?(Map.values(n), &returns?/1)
  defp returns?(l) when is_list(l), do: Enum.any?(l, &returns?/1)
  defp returns?(_), do: false

  defp names_mixin?(st, %{"arguments" => %{"arguments" => mods}}), do: Enum.any?(mods, &names_const?(st, RuBEAM.Compiler.Namespaces.path_name(&1)))

  defp names_const?(%{"type" => t} = n, name) when t in ["constant_read_node", "constant_path_node"], do: RuBEAM.Compiler.Namespaces.path_name(n) == name
  defp names_const?(%{} = n, name), do: Enum.any?(Map.values(n), &names_const?(&1, name))
  defp names_const?(l, name) when is_list(l), do: Enum.any?(l, &names_const?(&1, name))
  defp names_const?(_, _), do: false

  defp mixins_of(%{"type" => "call_node", "name" => k, "block" => nil, "arguments" => %{"arguments" => [_ | _] = mods}} = c) when k in ["include", "extend"] do
    if (c["receiver"] == nil or c["receiver"]["type"] == "self_node") and Enum.all?(mods, &(&1["type"] in ["constant_read_node", "constant_path_node"])),
      do: [%{c | "receiver" => nil}],
      else: []
  end

  # `include Listed unless include?(Listed)`, `… included_modules.include?(Listed)`
  defp mixins_of(%{"type" => "unless_node", "predicate" => %{"type" => "call_node", "name" => "include?", "receiver" => r, "arguments" => %{"arguments" => [m]}}, "statements" => %{"body" => stmts}}) do
    # (with something else in it, which runs the first time only: the module would be there already)
    if (r == nil or r["type"] == "self_node" or r["name"] == "included_modules") and Enum.all?(stmts, &(mixins_of(&1) != [])),
      do: Enum.flat_map(stmts, &mixins_of/1) |> Enum.filter(&match?([one] when one != nil, for(a <- &1["arguments"]["arguments"], do: RuBEAM.Compiler.Namespaces.path_name(a) == RuBEAM.Compiler.Namespaces.path_name(m) || nil))) |> Enum.map(&Map.put(&1, "__once", true)),
      else: []
  end

  defp mixins_of(_), do: []

  defp quiet_hook?(%{"name" => k, "arguments" => %{"arguments" => mods}} = c, owner, seen \\ []) do
    table = Process.get({__MODULE__, :hooks}, %{})

    Enum.all?(mods, fn m ->
      full = mixin_name(m, owner, c["__clex"] || []) || ""

      if full in seen do
        true
      else
        entry = table[full] || %{}
        seen = [full | seen]
        inside = &quiet_hook?(%{"name" => "include", "arguments" => %{"arguments" => [&1]}, "__clex" => &1["__clex"]}, full, seen)

        # (and those of the concerns it includes itself)
        Enum.all?(entry[if(k == "extend", do: "extended", else: "included")] || [], fn
          %{"type" => t} when t in ["def_node", "alias_method_node"] -> true
          %{"type" => "call_node", "name" => n, "receiver" => nil, "arguments" => %{"arguments" => [_ | _]}} = st when n in ~w(include extend) -> quiet_hook?(st, full, seen)
          _ -> false
        end) and (k == "extend" or Enum.all?(entry["included_deps"] || [], inside))
      end
    end)
  end

  # what each class and module extends itself with, and includes
  defp given_to(%{"type" => t} = n, owner, acc) when t in ["class_node", "module_node"] do
    full = scoped(owner, RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || n["name"])
    stmts = List.wrap((n["body"] && n["body"]["body"]) || [])

    acc =
      Enum.reduce(stmts, acc, fn
        %{"type" => "call_node", "receiver" => nil, "name" => k, "arguments" => %{"arguments" => mods}} = c, acc when k in ["include", "extend"] ->
          names = for m <- mods, name = mixin_name(m, full, c["__clex"] || []), do: name
          Map.update(acc, {full, k}, names, &(Enum.reverse(names) ++ &1))

        _, acc ->
          acc
      end)

    given_to(stmts, full, acc)
  end

  defp given_to(l, owner, acc) when is_list(l), do: Enum.reduce(l, acc, &given_to(&1, owner, &2))
  defp given_to(%{"type" => "def_node"}, _, acc), do: acc
  defp given_to(%{} = n, owner, acc), do: Enum.reduce(Map.values(n), acc, &given_to(&1, owner, &2))
  defp given_to(_, _, acc), do: acc

  # the mixins of the class method `name` as owner has it, that it hasn't yet; nil when it isn't one, or it
  # can't be told which of several it is
  defp mixed_in(name, owner) do
    %{methods: methods, extended: extended, made: made, open: open, named: named} =
      Process.get({__MODULE__, :mixing}, %{methods: %{}, extended: %{}, made: MapSet.new(), open: MapSet.new(), named: MapSet.new()})

    with [_ | _] = defs <- methods[name] do
      line = [owner | superclass_line(owner)]
      own = fn c -> Enum.find_value(defs, fn {^c, :own, ms} -> ms; _ -> nil end) end
      extends = fn c -> Enum.find_value(extended[{c, "extend"}] || [], &instance_def(&1, defs, extended, [])) end
      given = fn c -> given_modules(extended[{c, "extend"}] || [], extended, []) end
      # (a class, or a module that it's extended with, that may have made a method of this name in another way)
      own_way = fn c -> if({c, :class, name} in named or Enum.any?(given.(c), &({&1, :object, name} in named)), do: :unclear) end

      mixins =
        Enum.find_value(line, &(own.(&1) || own_way.(&1) || extends.(&1))) ||
          Enum.find_value(defs, fn {_, :every, ms} -> ms; _ -> nil end) ||
          case defs |> Enum.map(&elem(&1, 2)) |> Enum.uniq() do
            # (given to the class in a way that isn't seen here: a gem's load hook. But not where it's
            # Ruby's own method, or one made as the program runs)
            [one] -> if(RuBEAM.MethodTables.class?(name) or RuBEAM.MethodTables.object?(name) or name in made or Enum.any?(line, &(&1 in open or Enum.any?(given.(&1), fn m -> m in open end))), do: :unclear, else: one)
            _ -> :unclear
          end

      if is_list(mixins) do
        had = Process.get({__MODULE__, :included}, %{})

        Enum.reject(mixins, fn %{"name" => k, "arguments" => %{"arguments" => mods}} = c ->
          # (its `def self.included` is run again, as in body_stmt_plain, unless the method asks first)
          k == "include" and
            Enum.all?(mods, fn m ->
              full = mixin_name(m, owner, c["__clex"] || [])
              full != nil and (is_map_key(c, "__once") or not own_included_hook?(full)) and Enum.any?(line, &includes?(&1, full, had, []))
            end)
        end)
      end
    end
  end

  # modules, with those that they include
  defp given_modules(ms, extended, seen), do: Enum.reduce(ms, seen, &(if &1 in &2, do: &2, else: given_modules(extended[{&1, "include"}] || [], extended, [&1 | &2])))

  defp instance_def(m, defs, extended, seen) do
    if m not in seen,
      do: Enum.find_value(defs, fn {^m, :instance, ms} -> ms; _ -> nil end) || Enum.find_value(extended[{m, "include"}] || [], &instance_def(&1, defs, extended, [m | seen]))
  end

  # each class's own class methods: {variable, body} for one that only defines a method for each name it's given
  defp def_macros(%{"type" => t} = n, owner, acc) when t in ["class_node", "module_node"] do
    full = scoped(owner, RuBEAM.Compiler.Namespaces.path_name(n["constant_path"]) || n["name"])
    stmts = (n["body"] && n["body"]["body"]) || []

    own =
      Enum.flat_map(List.wrap(stmts), fn
        %{"type" => "def_node", "receiver" => %{"type" => "self_node"}} = d -> [{d["name"], def_macro(d) || :other}]
        %{"type" => "singleton_class_node", "body" => %{"body" => b}} when is_list(b) -> for %{"type" => "def_node"} = d <- b, do: {d["name"], def_macro(d) || :other}
        _ -> []
      end)

    def_macros(stmts, full, if(own == [], do: acc, else: Map.update(acc, full, Map.new(own), &Map.merge(&1, Map.new(own)))))
  end

  defp def_macros(l, owner, acc) when is_list(l), do: Enum.reduce(l, acc, &def_macros(&1, owner, &2))
  defp def_macros(%{"type" => "def_node"}, _, acc), do: acc
  defp def_macros(%{} = n, owner, acc), do: Enum.reduce(Map.values(n), acc, &def_macros(&1, owner, &2))
  defp def_macros(_, _, acc), do: acc

  defp def_macro(%{"parameters" => %{"rest" => %{"name" => names}} = ps,
                   "body" => %{"body" => [%{"type" => "call_node", "name" => "each", "receiver" => %{"type" => "local_variable_read_node", "name" => names},
                                            "block" => %{"type" => "block_node", "parameters" => bp, "body" => %{"body" => [%{"type" => "call_node", "name" => "define_method", "receiver" => nil}]} = body}}]}})
       when names != nil do
    with [var] <- block_param_names(bp),
         true <- Enum.all?(~w(requireds optionals posts keywords), &(ps[&1] in [nil, []])) and ps["block"] == nil and ps["keyword_rest"] == nil,
         do: {var, body},
         else: (_ -> nil)
  end

  defp def_macro(_), do: nil

  # (`module A; NAMES = […]; module B; NAMES.each …`: the enclosing ones' too)
  defp lexical_lits(k, owner) do
    Process.get({__MODULE__, :lits, owner}, %{})[k] ||
      case owner |> String.split("::") |> Enum.drop(-1) do
        [] -> nil
        outer -> outer |> Enum.join("::") |> then(&lexical_lits(k, &1))
      end
  end

  defp const_lits(%{"type" => "constant_read_node", "name" => k}, owner), do: Process.get({__MODULE__, :lits, owner}, %{})[k]

  defp const_lits(%{"type" => "constant_path_node", "parent" => %{"type" => pt} = parent, "name" => k}, _owner)
       when pt in ["constant_read_node", "constant_path_node"],
       do: Process.get({__MODULE__, :path_lits}, %{})[(parent["name"] || "") <> "::" <> k]

  defp const_lits(_, _), do: nil

  defp body_stmt_plain(%{"type" => "call_node", "receiver" => nil, "name" => m} = c, owner)
       when m in @readers or m in @writers or m in @accessors or m in @thread do
    case macro_args(c) do
      {:ok, syms, opts} -> Enum.flat_map(syms, &attr_defs(m, &1, opts, c, owner))
      :error -> [walk(c, owner)]
    end
  end

  defp body_stmt_plain(%{"type" => "call_node", "receiver" => nil, "name" => "delegate"} = c, owner) do
    case macro_args(c, true) do
      {:ok, syms, opts} -> delegate_defs(syms, opts, c, owner)
      :error -> [walk(c, owner)]
    end
  end

  # ActiveSupport's own `Delegation.generate(self, [:to_f, …], to: :@value, …)`
  defp body_stmt_plain(%{"type" => "call_node", "name" => "generate", "receiver" => %{"type" => rt} = r} = c, owner)
       when rt in ["constant_read_node", "constant_path_node"] do
    with name when name in ["Delegation", "ActiveSupport::Delegation", "::ActiveSupport::Delegation"] <-
           RuBEAM.Compiler.Namespaces.path_name(r),
         [%{"type" => "self_node"}, %{"type" => "array_node", "elements" => els}, %{"type" => "keyword_hash_node"} = kw] <-
           (c["arguments"] && c["arguments"]["arguments"]) || [],
         syms when is_list(syms) <- literal_strings(els) do
      delegate_defs(syms, kw_opts([kw]), c, owner)
    else
      _ -> [walk(c, owner)]
    end
  end

  # `undef_method(:to_json) if method_defined?(:to_json)`
  defp body_stmt_plain(%{"type" => "if_node", "subsequent" => nil, "predicate" => %{"type" => "call_node", "receiver" => nil, "name" => "method_defined?"},
                         "statements" => %{"body" => [%{"type" => "call_node", "receiver" => nil, "name" => "undef_method"} = c]} = b} = n, owner) do
    case body_stmt_plain(c, owner) do
      [%{"type" => "undef_node"} = u] -> [%{n | "statements" => %{b | "body" => [u]}}]
      _ -> [walk(n, owner)]
    end
  end

  # `undef_method :a, :b` is `undef a, b`
  defp body_stmt_plain(%{"type" => "call_node", "receiver" => nil, "name" => "undef_method"} = c, owner) do
    case macro_args(c, true) do
      {:ok, syms, _} ->
        [%{"type" => "undef_node", "line" => c["line"], "names" => for(n <- syms, do: %{"type" => "symbol_node", "unescaped" => n, "line" => c["line"]})}]

      :error ->
        [walk(c, owner)]
    end
  end

  # hooks: `def self.append_features(base); super; base.extend(ClassMethods); end`
  # is an `included` hook; the `super` (Module's own include/extend/inherit
  # behaviour) is what the compiler does statically anyway
  defp body_stmt_plain(%{"type" => "def_node", "receiver" => %{"type" => "self_node"}, "name" => h} = d, owner)
       when h in ~w(append_features included extended inherited prepended extend_object) do
    name = if h == "append_features", do: "included", else: h
    # (but above an `inherited` there may be the superclass's, or a module's the class extends)
    stmts = (d["body"] && d["body"]["body"]) || []
    stmts = if h == "inherited", do: stmts, else: Enum.reject(stmts, &(&1["type"] in ["super_node", "forwarding_super_node"]))
    def_ = &walk(%{d | "name" => &1, "body" => %{"type" => "statements_node", "body" => &2, "line" => d["line"]}}, owner)

    rest =
      case d["parameters"] do
        %{"requireds" => [%{"name" => base}]} when name in ["included", "extended"] ->
          for {:rest, n, sts} <- hook_parts(%{d | "name" => name}, base, owner), do: def_.(n, sts)

        _ ->
          []
      end

    [def_.(name, stmts) | rest]
  end

  # `class_attribute :x, default: v`: inheritable class-level state. Each class
  # keeps its own value boxed in class-level @__ca_x (so nil can be set); the
  # reader walks up the superclasses to the defining one, then the default
  # (RT.class_attr: reading each class's box through a call to its
  # `__ca_x_box` cost a method lookup per class).
  defp body_stmt_plain(%{"type" => "call_node", "receiver" => nil, "name" => "class_attribute"} = c, owner) do
    case macro_args(c) do
      {:ok, names, opts} ->
        off? = fn k -> match?(%{"type" => "false_node"}, opts[k]) end
        inst_reader? = not off?.("instance_reader") and not off?.("instance_accessor")
        inst_writer? = not off?.("instance_writer") and not off?.("instance_accessor")
        pred? = not off?.("instance_predicate")
        top = owner |> String.split("::") |> List.last()

        src =
          Enum.map_join(names, "\n", fn n ->
            box = "@__ca_#{n}"

            """
            def self.__ca_#{n}_box = #{box}
            def self.#{n}
              b = __rubeam_ca(self, :#{box}, "#{owner}")
              return b[0] if b
              CA_DEFAULT__
            end
            def self.#{n}=(value)
              #{box} = [value]
              value
            end
            """ <>
              if(pred?, do: "def self.#{n}? = !!#{n}\n", else: "") <>
              if(inst_reader?, do: "def #{n} = (#{box} ? #{box}[0] : self.class.#{n})\n", else: "") <>
              if(inst_reader? and pred?, do: "def #{n}? = !!#{n}\n", else: "") <>
              if(inst_writer?, do: "def #{n}=(value)\n  #{box} = [value]\n  value\nend\n", else: "")
          end)

        _ = top
        default = opts["default"] || %{"type" => "nil_node", "line" => c["line"]}
        src |> generated(c["line"], owner) |> replace_const("CA_DEFAULT__", default)

      :error ->
        [walk(c, owner)]
    end
  end

  # `attr_writer :x` in a class: `def x=(value) = @x = value` (attr_reader and
  # attr_accessor are compiled directly)
  defp body_stmt_plain(%{"type" => "call_node", "receiver" => nil, "name" => "attr_writer", "arguments" => %{"arguments" => args}} = c, owner) do
    case literal_strings(args) do
      names when is_list(names) ->
        names
        |> Enum.map(&"def #{&1}=(value)\n  @#{&1} = value\nend")
        |> Enum.join("\n")
        |> generated(c["line"], owner)

      _ ->
        [walk(c, owner)]
    end
  end

  # ActionCable's `identified_by :current_user`: the accessors it would add as it
  # runs are declared here (it still runs, for the list)
  defp body_stmt_plain(%{"type" => "call_node", "receiver" => nil, "name" => "identified_by", "arguments" => %{"arguments" => args}} = c, owner) do
    case literal_strings(args) do
      names when is_list(names) -> [walk(%{c | "name" => "attr_accessor"}, owner), walk(c, owner)]
      _ -> [walk(c, owner)]
    end
  end

  # ActiveSupport's `attr_internal :foo`: accessors over `@_foo` (the default
  # attr_internal_naming_format)
  defp body_stmt_plain(%{"type" => "call_node", "receiver" => nil, "name" => m, "arguments" => %{"arguments" => args}} = c, owner)
       when m in ~w(attr_internal attr_internal_accessor attr_internal_reader attr_internal_writer) do
    case literal_strings(args) do
      names when is_list(names) ->
        names
        |> Enum.flat_map(fn n ->
          r = "def #{n}\n  @_#{n}\nend"
          w = "def #{n}=(value)\n  @_#{n} = value\nend"

          case m do
            "attr_internal_reader" -> [r]
            "attr_internal_writer" -> [w]
            _ -> [r, w]
          end
        end)
        |> Enum.join("\n")
        |> generated(c["line"], owner)

      _ ->
        [walk(c, owner)]
    end
  end

  # `raise "include Dirty before Timestamp" if self < Timestamp` in a class
  # body checks the order of includes; they're all known at compile time here,
  # so the check would always fire
  defp body_stmt_plain(%{"type" => "if_node", "subsequent" => nil,
                         "predicate" => %{"type" => "call_node", "name" => "<", "receiver" => %{"type" => "self_node"}},
                         "statements" => %{"body" => [%{"type" => "call_node", "receiver" => nil, "name" => "raise"}]}}, _owner),
       do: []

  # the Concern DSL itself, applied where the module is included (see concern_hooks)
  defp body_stmt_plain(%{"type" => "call_node", "receiver" => nil, "name" => n, "block" => %{"type" => "block_node"}} = c, owner)
       when n in ["included", "class_methods", "prepended"] do
    if concern_owner?(owner) and (n == "class_methods" or c["arguments"] == nil), do: [], else: body_stmt2(c, owner)
  end

  # `include M` where a superclass has M already: Ruby leaves it out. The superclass's own
  # methods would come after M's again, and a concern's `included` block would run twice
  # (noticed's `include ActiveSupport::Callbacks` emptied the callbacks its jobs inherit).
  # (A `def self.included` is run each time, so with one it stays)
  defp body_stmt_plain(%{"type" => "call_node", "receiver" => nil, "name" => "include", "block" => nil, "arguments" => %{"arguments" => [m]}} = c, owner)
       when not is_map_key(c, "__seen_include") do
    c = Map.put(c, "__seen_include", true)
    full = mixin_name(m, owner, c["__clex"] || [])
    had = Process.get({__MODULE__, :included}, %{})

    cond do
      full == nil ->
        body_stmt_plain(c, owner)

      Enum.any?(superclass_line(owner), &includes?(&1, full, had, [])) ->
        # (the hook alone: Namespaces leaves the methods where they are)
        if own_included_hook?(full), do: body_stmt_plain(Map.put(c, "__there", true), owner), else: []

      true ->
        Process.put({__MODULE__, :included}, Map.update(had, owner, [full], &[full | &1]))
        body_stmt_plain(c, owner)
    end
  end

  # `include A, B` is `include B; include A`: B's hook runs first, and A comes
  # before B among the ancestors
  defp body_stmt_plain(%{"type" => "call_node", "receiver" => nil, "name" => k, "block" => nil, "arguments" => %{"arguments" => [_, _ | _] = mods} = args} = c, owner)
       when k in ["extend", "include"],
       do: mods |> Enum.reverse() |> Enum.flat_map(&body_stmt_plain(%{c | "arguments" => %{args | "arguments" => [&1]}}, owner))

  defp body_stmt_plain(%{"type" => "call_node", "receiver" => nil, "name" => k, "arguments" => %{"arguments" => mods}} = c, owner)
       when k in ["extend", "include"] do
    concern_ext = k == "extend" and match?([_], mods) and
      (RuBEAM.Compiler.Namespaces.path_name(hd(mods)) || "") in ["ActiveSupport::Concern", "Concern", "::ActiveSupport::Concern"]

    kind = if k == "extend", do: "extended", else: "included"

    # a concern including a concern: the hooks run in the eventual base
    stmts = if k == "include" and concern_owner?(owner), do: [], else: hook_stmts(kind, mods, owner, elem(c["__expanded"] || {MapSet.new()}, 0), c["__clex"] || [])

    # a concern's `extend ClassMethods` (after its `class_methods do`): those
    # methods on the concern itself too, as they're given to includers
    own_cms =
      k == "extend" and match?([%{"type" => "constant_read_node", "name" => "ClassMethods"}], mods) and concern_owner?(owner) &&
        Enum.find(get_in(Process.get({__MODULE__, :hooks}, %{}), [owner, "included"]) || [], &(&1["type"] == "singleton_class_node"))

    cond do
      concern_ext -> []
      own_cms -> [walk(own_cms, owner)]
      stmts == [] -> [walk(c, owner)]
      true ->
        # (a concern's own dependencies come before it, so it's ahead of them)
        {late, stmts} = Enum.split_with(stmts, &is_map_key(&1, "__late"))
        given = &Enum.flat_map(&1, fn st -> st |> body_stmt(owner) |> keep_clex(st) end)
        given.(late) ++ [walk(c, owner) | given.(stmts)]
    end
  end

  # `config.autoload_paths += %w[…]` in a class's body: the setter, with the sum
  defp body_stmt_plain(%{"type" => "call_operator_write_node", "receiver" => %{"type" => "call_node", "receiver" => nil, "arguments" => nil, "block" => nil} = r} = n, owner) do
    l = n["line"]
    call = fn recv, name, args -> %{"type" => "call_node", "receiver" => recv, "name" => name, "block" => nil, "line" => l,
                                    "arguments" => args && %{"type" => "arguments_node", "line" => l, "arguments" => args}} end
    sum = call.(call.(r, n["read_name"], nil), n["binary_operator"] || n["operator"], [n["value"]])
    body_stmt(call.(r, n["write_name"], [sum]), owner)
  end

  defp body_stmt_plain(st, owner), do: body_stmt2(st, owner)

  # (seen: the two may include each other)
  defp late_include(m, full, seen) do
    %{"type" => "call_node", "receiver" => nil, "name" => "include", "block" => nil, "line" => m["line"], "__late" => true, "__expanded" => {seen},
      "arguments" => %{"type" => "arguments_node", "line" => m["line"], "arguments" => [Map.delete(m, "__from")]}}
    |> tag_clex(full)
  end

  defp delegate_defs(syms, opts, c, owner) do
    # (a constant is looked up where the delegate is: `to: MimeNegotiation`)
    to =
      case opts["to"] do
        %{"type" => t} = k when t in ["constant_read_node", "constant_path_node"] ->
          case RuBEAM.Compiler.Namespaces.path_name(k) do
            nil -> :error
            n -> {:ok, n}
          end

        k ->
          literal_name(k)
      end

    with {:ok, target} <- to do
      prefix =
        case opts["prefix"] do
          %{"type" => "true_node"} -> String.trim_leading(target, "@") <> "_"
          nil -> ""
          p -> case literal_name(p) do
                 {:ok, n} -> n <> "_"
                 _ -> ""
               end
        end

      allow_nil = match?(%{"type" => "true_node"}, opts["allow_nil"])
      recv = if target == "class", do: "self.class", else: target

      src =
        Enum.map_join(syms, "\n", fn m ->
          name = prefix <> m

          cond do
            String.ends_with?(m, "=") and m not in ["==", "!=", "<=", ">=", "==="] ->
              # (no parentheses around a plain one: the change goes back to it)
              to = if Regex.match?(~r/\A[@\w.]+\z/, recv), do: recv, else: "(#{recv})"
              "def #{name}(v)\n  #{to}.#{String.trim_trailing(m, "=")} = v\nend"

            allow_nil ->
              "def #{name}(...)\n  __t = #{recv}\n  __t.nil? ? nil : #{send_src("__t", m)}\nend"

            # (a class's, to its instance, with a hidden writer, so a change to
            # what it returns goes back to the instance, and the instance to the
            # class: `config.eager_load = false` where `class << self; delegate
            # :config, to: :instance`, Rails::Railtie; see Runtime.write_through.
            # Only there: elsewhere a delegated reader's target seldom has a
            # writer, `delegate :model_name, to: :class`)
            Process.get({__MODULE__, :in_singleton}) == true and Regex.match?(~r/\A[a-z_]\w*\z/, m) and Regex.match?(~r/\A@?[a-z_]\w*\z/, recv) ->
              "def #{name}(...)\n  #{send_src(recv, m)}\nend\n" <>
                "def __back_#{name}=(v)\n  #{recv}.#{m} = v\nend"

            true ->
              "def #{name}(...)\n  #{send_src(recv, m)}\nend"
          end
        end)

      generated(src, c["line"], owner)
    else
      _ -> [walk(c, owner)]
    end
  end

  defp kw_opts(kw) do
    for %{"elements" => els} <- kw, %{"key" => %{"type" => "symbol_node"} = k, "value" => v} <- els, into: %{},
        do: {k["value"] || k["unescaped"], v}
  end

  defp body_stmt2(%{"type" => "call_node", "receiver" => nil, "name" => "delegate_missing_to"} = c, owner) do
    case literal_name(hd((c["arguments"] && c["arguments"]["arguments"]) || [nil])) do
      {:ok, target} ->
        recv = if target == "class", do: "self.class", else: target
        options = for %{"type" => "keyword_hash_node", "elements" => es} <- c["arguments"]["arguments"], %{"key" => %{"unescaped" => k}, "value" => v} <- es, do: {k, v["type"]}
        allow_nil = if {"allow_nil", "true_node"} in options, do: "elsif target.nil?\n    nil"

        generated(
          """
          def method_missing(name, *args, **kw, &blk)
            target = #{recv}
            if target.respond_to?(name)
              target.public_send(name, *args, **kw, &blk)
            #{allow_nil}
            else
              raise NoMethodError.new("undefined method '\#{name}' for an instance of \#{self.class}", name)
            end
          end
          def respond_to_missing?(name, include_private = false) = #{recv}.respond_to?(name, include_private)
          """,
          c["line"],
          owner
        )

      _ ->
        [walk(c, owner)]
    end
  end

  # `A, B = v` in a class/module body (the parser's temporaries are locals,
  # which a namespace body doesn't have): through a hidden constant
  defp body_stmt2(%{"type" => "parentheses_node", "body" => %{"body" => [%{"type" => "multi_write_node", "rest" => nil} = w | sets]}} = p, owner)
       when sets != [] do
    consts = for %{"type" => "constant_write_node", "name" => c, "value" => %{"name" => tmp}} <- sets, do: {tmp, c}

    if length(consts) == length(sets) and length(consts) == length(w["lefts"]) do
      l = p["line"]
      hidden = "MLHS__#{RuBEAM.Fresh.id(l)}"
      read = %{"type" => "constant_read_node", "name" => hidden, "line" => l}

      writes =
        w["lefts"]
        |> Enum.with_index()
        |> Enum.map(fn {%{"name" => tmp}, i} ->
          {_, c} = List.keyfind(consts, tmp, 0)
          %{"type" => "constant_write_node", "name" => c, "line" => l,
            "value" => call(read, "[]", [%{"type" => "integer_node", "value" => i, "line" => l}], l)}
        end)

      Enum.flat_map([%{"type" => "constant_write_node", "name" => hidden, "line" => l, "value" => call(%{"type" => "call_node", "name" => "Array", "receiver" => nil, "block" => nil, "line" => l, "arguments" => %{"type" => "arguments_node", "arguments" => [w["value"]], "line" => l}}, "to_a", [], l)} | writes], &body_stmt(&1, owner))
    else
      [walk(p, owner)]
    end
  end

  # `ruby2_keywords def x(*args)`: the def (it was dropped with the hint)
  defp body_stmt2(%{"type" => "call_node", "receiver" => nil, "name" => m, "arguments" => %{"arguments" => [%{"type" => "def_node"} = d]}}, owner)
       when m in ~w(silence_redefinition_of_method ruby2_keywords),
       do: body_stmt(d, owner)

  # CRuby warning suppression around redefinitions: redefinition is ordered
  # at compile time here (see Namespaces.aliases), nothing to silence
  defp body_stmt2(%{"type" => "call_node", "receiver" => nil, "name" => m}, _owner)
       when m in ~w(silence_redefinition_of_method ruby2_keywords),
       do: []

  # `UnexpectedError = Class.new(Exception) { … }`: `class UnexpectedError < Exception; …; end`
  defp body_stmt2(%{"type" => "constant_write_node"} = w, owner) do
    case class_new(w, owner) do
      nil -> [walk(w, owner)]
      cls -> [walk(cls, owner)]
    end
  end

  # `singleton_class.attr_accessor :x` (also alias_method, attr_reader…, private):
  # `class << self; attr_accessor :x; end`
  defp body_stmt2(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => "call_node", "name" => "singleton_class", "receiver" => nil, "arguments" => nil}} = c, owner)
       when m in ~w(attr_accessor attr_reader attr_writer alias_method private public protected) do
    l = c["line"]
    sc = %{"type" => "singleton_class_node", "line" => l, "expression" => %{"type" => "self_node", "line" => l},
           "body" => %{"type" => "statements_node", "line" => l, "body" => [%{c | "receiver" => nil}]}}
    [walk(sc, owner)]
  end

  # `singleton_class.prepend M`
  defp body_stmt2(%{"type" => "call_node", "name" => m, "block" => nil, "arguments" => %{"arguments" => [_ | _]},
                    "receiver" => %{"type" => "call_node", "name" => "singleton_class", "receiver" => nil, "arguments" => nil}} = c, owner)
       when m in ["include", "prepend"] do
    if singleton_mixin?(c), do: [walk(singleton_body(%{c | "receiver" => nil}), owner)], else: [walk(c, owner)]
  end

  # the blank-slate idiom `instance_methods.each { |m| undef_method m unless … }`:
  # core methods stay (they can't be removed per class); method_missing still
  # gets everything else
  defp body_stmt2(%{"type" => "call_node", "name" => "each", "receiver" => %{"type" => "call_node", "name" => "instance_methods", "receiver" => nil},
                   "block" => %{"type" => "block_node"} = blk}, _owner) do
    if mentions_call?(blk, "undef_method"), do: [], else: [blk]
  end

  # a feature probe in a class body: `begin; probe; def x … end; rescue; def x … end; end`
  # takes the main branch's definitions (the probe's features are provided)
  defp body_stmt2(%{"type" => "begin_node", "rescue_clause" => r, "statements" => %{"body" => main}} = b, owner) when r != nil do
    defs = Enum.filter(main, &(&1["type"] in ["def_node", "alias_method_node", "constant_write_node"]))

    # (constants alone: it runs as it's written, Namespaces.own_consts)
    if Enum.all?(defs, &(&1["type"] == "constant_write_node")), do: [walk(b, owner)], else: Enum.flat_map(defs, &body_stmt(&1, owner))
  end

  # `Context::PROPERTIES.each do |name| delegate name, to: :context end`: the
  # constant a literal list in another class (`Context` and `PROPERTIES` as
  # written: the last segment of its class and its name)
  defp body_stmt2(%{"type" => "call_node", "name" => "each",
                    "receiver" => %{"type" => "constant_path_node", "parent" => %{"type" => pt} = parent, "name" => k},
                    "block" => %{"type" => "block_node"}} = c, owner)
       when pt in ["constant_read_node", "constant_path_node"] do
    key = (parent["name"] || "") <> "::" <> k

    case Process.get({__MODULE__, :path_lits}, %{})[key] do
      els when is_list(els) -> body_stmt2(%{c | "receiver" => %{"type" => "array_node", "elements" => els, "line" => c["line"]}}, owner)
      _ -> [walk(c, owner)]
    end
  end

  # `LOGGER_METHODS.each do |m| … end` with the constant a literal list in this body
  defp body_stmt2(%{"type" => "call_node", "name" => "each", "receiver" => %{"type" => "constant_read_node", "name" => k},
                   "block" => %{"type" => "block_node"}} = c, owner) do
    case lexical_lits(k, owner) do
      nil -> [walk(c, owner)]
      els -> body_stmt2(%{c | "receiver" => %{"type" => "array_node", "elements" => els, "line" => c["line"]}}, owner)
    end
  end

  # `%w{Join Union}.each { |name| const_set name, Class.new(Binary) }` (Arel):
  # a class per name
  defp body_stmt2(%{"type" => "call_node", "name" => "each", "receiver" => %{"type" => "array_node", "elements" => els},
                    "block" => %{"type" => "block_node", "parameters" => bp,
                                 "body" => %{"body" => [%{"type" => "call_node", "receiver" => nil, "name" => "const_set",
                                                          "arguments" => %{"arguments" => [%{"type" => "local_variable_read_node", "name" => var},
                                                                                           %{"type" => "call_node", "name" => "new", "receiver" => %{"type" => "constant_read_node", "name" => "Class"}} = new]}}]}}} = c, owner)
       when is_list(els) do
    with [^var] <- block_param_names(bp),
         names when is_list(names) <- literal_strings(els),
         sup <- (case new["arguments"] do
                   %{"arguments" => [s]} -> s
                   nil -> nil
                   _ -> :error
                 end),
         true <- sup != :error and (new["block"] == nil or match?(%{"parameters" => nil}, new["block"])) do
      l = c["line"]

      Enum.flat_map(names, fn name ->
        body = (new["block"] && new["block"]["body"]) || %{"type" => "statements_node", "body" => [], "line" => l}

        body_stmt(%{"type" => "class_node", "name" => name, "line" => l, "superclass" => sup,
                    "constant_path" => %{"type" => "constant_read_node", "name" => name, "line" => l}, "body" => body}, owner)
      end)
    else
      _ -> [walk(c, owner)]
    end
  end

  # `%w(a b).each do |m| define_method("#{m}!") { … } end`: a loop over a
  # literal list unrolled, each define_method with the name it computes
  defp body_stmt2(%{"type" => "call_node", "name" => "each", "receiver" => %{"type" => "array_node", "elements" => els},
                   "block" => %{"type" => "block_node", "parameters" => bp, "body" => body}} = c, owner)
       when is_list(els) do
    with [var] <- block_param_names(bp),
         true <- definitional?(body),
         true <- literal_strings(els) != nil,
         vals = Enum.map(els, &literal_value/1),
         stmts when is_list(stmts) <- unroll(vals, var, body) do
      Enum.flat_map(stmts, &body_stmt(&1, owner))
    else
      _ -> [walk(c, owner)]
    end
  end

  # (`redefine_singleton_method(:x) { … }`, ActiveSupport's: `def self.x`)
  defp body_stmt2(%{"type" => "call_node", "receiver" => nil, "name" => m, "block" => %{"type" => "block_node"} = b} = c, owner)
       when m in ["define_method", "redefine_method", "define_singleton_method", "redefine_singleton_method"] do
    recv = if String.contains?(m, "singleton"), do: %{"type" => "self_node", "line" => c["line"]}

    case (c["arguments"] && c["arguments"]["arguments"]) || [] do
      [name_node] ->
        case literal_name(name_node) do
          {:ok, name} ->
            [walk(RuBEAM.Desugar.posts(
                  %{"type" => "def_node", "name" => name, "line" => c["line"], "receiver" => recv,
                    "parameters" => b["parameters"] && b["parameters"]["parameters"], "body" => b["body"],
                    # (locals of the class body, see Namespaces.locals_to_consts)
                    "__captures" => free_locals(b)}), owner)]

          _ ->
            [walk(c, owner)]
        end

      _ ->
        [walk(c, owner)]
    end
  end

  # `if respond_to?(:class_attribute)`: ActiveSupport is loaded, as these macros are
  defp body_stmt2(%{"type" => "if_node", "predicate" => %{"type" => "call_node", "name" => "respond_to?", "receiver" => nil,
                                                          "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => m}]}}} = n, owner)
       when m in ["class_attribute", "mattr_accessor", "cattr_accessor", "delegate"],
       do: Enum.flat_map((n["statements"] && n["statements"]["body"]) || [], &body_stmt(&1, owner))

  # `if CONDITION; class_attribute :x, default: v; end`: which methods a class has
  # is known when compiling, so it has x either way; the condition decides, when
  # the body runs, whether it's given its value
  defp body_stmt2(%{"type" => t, "predicate" => _, "statements" => %{"body" => stmts} = b} = n, owner) when t in ["if_node", "unless_node"] do
    attribute? = &match?(%{"type" => "call_node", "receiver" => nil, "name" => "class_attribute", "block" => nil}, &1)

    with true <- Enum.any?(stmts, attribute?),
         false <- is_map_key(n, "__attributes") do
      {stmts, declared} =
        Enum.flat_map_reduce(stmts, [], fn st, declared ->
          with true <- attribute?.(st), {:ok, names, opts} <- macro_args(st) do
            l = st["line"]
            hash = fn els -> %{"type" => "keyword_hash_node", "line" => l, "elements" => els} end
            sym = &%{"type" => "symbol_node", "unescaped" => &1, "line" => l}
            others = for {k, v} <- opts, k != "default", do: %{"type" => "assoc_node", "key" => sym.(k), "value" => v, "line" => l}
            args = Enum.map(names, sym) ++ if(others == [], do: [], else: [hash.(others)])

            sets =
              for name <- names, v = opts["default"], v != nil do
                %{"type" => "call_node", "receiver" => %{"type" => "self_node", "line" => l}, "name" => name <> "=", "block" => nil, "line" => l,
                  "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [v]}}
              end

            {sets, declared ++ [%{st | "arguments" => %{st["arguments"] | "arguments" => args}}]}
          else
            _ -> {[st], declared}
          end
        end)

      Enum.flat_map(declared, &body_stmt(&1, owner)) ++ body_stmt2(n |> Map.put("__attributes", true) |> Map.put("statements", %{b | "body" => stmts}), owner)
    else
      _ -> [walk(n, owner)]
    end
  end

  # `class_eval <<-RUBY … RUBY` whose source is a literal (after unrolling):
  # parsed here, its definitions spliced into the body
  defp body_stmt2(%{"type" => "call_node", "receiver" => r, "name" => m} = c, owner)
       when m in ["class_eval", "module_eval", "class_exec", "module_exec"] and (r == nil or :erlang.map_get("type", r) == "self_node") do
    case (c["arguments"] && c["arguments"]["arguments"]) || [] do
      [%{"type" => "string_node", "unescaped" => src} | _] ->
        src
        |> RuBEAM.Parser.parse_string!("(class_eval)")
        |> Map.fetch!("statements")
        |> Map.fetch!("body")
        |> RuBEAM.Ruby2Keywords.statements()
        |> reline(c["line"])
        |> Enum.flat_map(&body_stmt(&1, owner))

      _ ->
        [walk(c, owner)]
    end
  end

  defp body_stmt2(st, owner), do: [walk(st, owner)]

  # a loop body that only defines methods (anything else runs at load time)
  @defining ~w(define_method class_eval module_eval alias_method attr_reader attr_writer attr_accessor delegate
               private public protected undef_method remove_method)
  defp definitional?(%{"body" => stmts}) when is_list(stmts) and stmts != [] do
    Enum.all?(stmts, fn
      %{"type" => t} when t in ["def_node", "alias_method_node", "alias_node", "undef_node"] -> true
      # `name = "#{m}_x"`, folded into what follows
      %{"type" => "local_variable_write_node", "value" => %{"type" => t}} -> t in ["interpolated_string_node", "interpolated_symbol_node", "string_node", "symbol_node"]
      %{"type" => "call_node", "receiver" => nil, "name" => n} -> n in @defining
      # `if m.respond_to?(m)` around definitions: decided per value when unrolled
      %{"type" => t, "predicate" => %{"type" => "call_node", "name" => "respond_to?"}, "statements" => st} = n
      when t in ["if_node", "unless_node"] ->
        definitional?(st) and (n["subsequent"] == nil and n["else_clause"] == nil)

      _ -> false
    end)
  end

  defp definitional?(_), do: false

  defp replace_const(%{"type" => "constant_read_node", "name" => n}, n, v), do: v
  defp replace_const(%{} = m, n, v), do: Map.new(m, fn {k, x} -> {k, replace_const(x, n, v)} end)
  defp replace_const(l, n, v) when is_list(l), do: Enum.map(l, &replace_const(&1, n, v))
  defp replace_const(x, _, _), do: x

  defp replace_base(base, base, new), do: new
  defp replace_base(n, base, new), do: %{n | "receiver" => replace_base(n["receiver"], base, new)}

  # the class variable at the root of a mutation's receiver chain
  defp cvar_root(%{"type" => "call_node", "name" => m} = n) do
    if m in ["[]=", "<<", "push", "concat", "delete", "merge!", "update", "store", "clear", "unshift", "pop", "shift", "append", "prepend", "insert"] or
         (String.ends_with?(m, "!") and m != "!"),
       do: cvar_chain(n["receiver"]),
       else: :error
  end

  defp cvar_root(%{"receiver" => r}), do: cvar_chain(r)

  defp cvar_chain(%{"type" => "class_variable_read_node", "name" => cv}), do: {:ok, cv}
  defp cvar_chain(%{"type" => "call_node", "name" => "[]", "receiver" => r}), do: cvar_chain(r)
  defp cvar_chain(_), do: :error

  defp class_variable?(%{"type" => "class_variable_read_node"}), do: true
  defp class_variable?(%{"type" => "call_node", "name" => "[]", "receiver" => r}), do: class_variable?(r)
  defp class_variable?(_), do: false

  defp replace_cvar_root(%{"type" => "class_variable_read_node", "name" => cv}, cv, local), do: local
  defp replace_cvar_root(%{"receiver" => r} = n, cv, local), do: %{n | "receiver" => replace_cvar_root(r, cv, local)}
  defp replace_cvar_root(n, _, _), do: n

  defp mentions_call?(%{"type" => "call_node", "name" => n}, n), do: true
  defp mentions_call?(%{} = m, n), do: Enum.any?(Map.values(m), &mentions_call?(&1, n))
  defp mentions_call?(l, n) when is_list(l), do: Enum.any?(l, &mentions_call?(&1, n))
  defp mentions_call?(_, _), do: false

  defp literal_array(%{"type" => "call_node", "name" => "freeze", "receiver" => r, "arguments" => nil}), do: literal_array(r)
  defp literal_array(%{"type" => "array_node", "elements" => els}) when is_list(els) do
    if Enum.all?(els, &(&1["type"] in ["string_node", "symbol_node"])), do: els
  end
  defp literal_array(_), do: nil

  # literal-list constants of every class: "Class::NAME" (the class's last
  # segment) -> elements; :ambiguous when two classes so named disagree
  defp path_lits(%{"type" => t, "body" => body} = n, _owner, acc) when t in ["class_node", "module_node"] do
    owner = n["constant_path"] && (n["constant_path"]["name"] || "")
    path_lits(body, owner, acc)
  end

  defp path_lits(%{"type" => "constant_write_node", "name" => c, "value" => v}, owner, acc) do
    case literal_array(v) do
      nil -> acc
      els -> Map.update(acc, owner <> "::" <> c, els, fn old -> if old == els, do: old, else: :ambiguous end)
    end
  end

  defp path_lits(%{"type" => "def_node"}, _owner, acc), do: acc
  defp path_lits(%{} = n, owner, acc), do: Enum.reduce(n, acc, fn {_, v}, acc -> path_lits(v, owner, acc) end)
  defp path_lits(l, owner, acc) when is_list(l), do: Enum.reduce(l, acc, &path_lits(&1, owner, &2))
  defp path_lits(_, _, acc), do: acc

  defp block_param_names(%{"parameters" => %{"requireds" => reqs}}), do: for(%{"name" => n} <- reqs, do: n)
  defp block_param_names(_), do: []

  defp literal_strings(els) do
    vals = for e <- els, do: (case literal_name(e) do {:ok, v} -> v; _ -> nil end)
    if Enum.all?(vals, &is_binary/1), do: vals
  end

  # a loop variable's value: a symbol stays one
  defp literal_value(e) do
    {:ok, text} = literal_name(e)
    %{"type" => if(e["type"] == "symbol_node", do: "symbol_node", else: "string_node"), "unescaped" => text}
  end

  # one copy of the body per value, the variable replaced by it;
  # "#{m}!" interpolations fold to plain strings
  defp unroll(vals, var, body) do
    stmts = (body && body["body"]) || []
    Enum.flat_map(vals, fn v -> stmts |> Enum.map(&subst(&1, var, v)) |> fold_names() |> Enum.flat_map(&fold_respond_to/1) end)
  end

  defp fold_names([%{"type" => "local_variable_write_node", "name" => n, "value" => %{"type" => t} = v} | rest]) when t in ["string_node", "symbol_node"],
    do: rest |> Enum.map(&subst(&1, n, v)) |> fold_names()

  defp fold_names([st | rest]), do: [st | fold_names(rest)]
  defp fold_names([]), do: []

  # `"capitalize".respond_to?("capitalize")` after substitution: a String method?
  defp fold_respond_to(%{"type" => t, "predicate" => %{"type" => "call_node", "name" => "respond_to?",
                          "receiver" => %{"type" => "string_node"}, "arguments" => %{"arguments" => [arg]}}} = n)
       when t in ["if_node", "unless_node"] do
    case literal_name(arg) do
      {:ok, m} ->
        yes = RuBEAM.MethodTables.responds?("String", m) == true
        if (t == "if_node") == yes, do: (n["statements"] && n["statements"]["body"]) || [], else: []

      _ ->
        [n]
    end
  end

  defp fold_respond_to(st), do: [st]

  defp subst(%{"type" => "local_variable_read_node", "name" => n} = r, n, v), do: Map.put(v, "line", r["line"])

  defp subst(%{"type" => t, "parts" => parts} = s, var, v) when t in ["interpolated_string_node", "interpolated_symbol_node"] do
    parts = Enum.map(parts, &subst(&1, var, v))

    folded =
      Enum.map(parts, fn
        %{"type" => "string_node", "unescaped" => t} -> t
        %{"type" => "embedded_statements_node", "statements" => %{"body" => [%{"type" => lit, "unescaped" => t}]}} when lit in ["string_node", "symbol_node"] -> t
        _ -> nil
      end)

    if Enum.all?(folded, &is_binary/1),
      do: %{"type" => if(t == "interpolated_string_node", do: "string_node", else: "symbol_node"), "unescaped" => Enum.join(folded), "line" => s["line"]},
      else: %{s | "parts" => parts}
  end

  # `m.to_s.delete("_")`, of a name known now
  defp subst(%{"type" => "call_node", "receiver" => %{} = r, "name" => m, "block" => nil} = n, var, v) when m in ["to_s", "delete"] do
    n = n |> Map.delete("type") |> subst(var, v) |> Map.put("type", "call_node")
    known = if n["receiver"] != r, do: n["receiver"]

    case {known, m, (n["arguments"] || %{})["arguments"]} do
      {%{"type" => t, "unescaped" => s}, "to_s", nil} when t in ["symbol_node", "string_node"] and is_binary(s) ->
        %{"type" => "string_node", "unescaped" => s, "line" => n["line"]}

      # (a letter alone: `delete("a-z")` is a range)
      {%{"type" => "string_node", "unescaped" => s}, "delete", [%{"type" => "string_node", "unescaped" => <<_>> = x}]} when x != "^" ->
        %{"type" => "string_node", "unescaped" => String.replace(s, x, ""), "line" => n["line"]}

      _ ->
        n
    end
  end

  defp subst(%{} = n, var, v), do: Map.new(n, fn {k, x} -> {k, subst(x, var, v)} end)
  defp subst(list, var, v) when is_list(list), do: Enum.map(list, &subst(&1, var, v))
  defp subst(x, _var, _v), do: x

  defp send_src(recv, m) do
    if Regex.match?(~r/\A[a-zA-Z_]\w*[?!]?\z/, m),
      do: "#{recv}.#{m}(...)",
      else: "#{recv}.public_send(:#{inspect(m)}, ...)"
  end

  # generated definitions, parsed and placed at the macro's line
  defp generated(src, line, owner) do
    src
    |> RuBEAM.Parser.parse_string!("(delegate)")
    |> Map.fetch!("statements")
    |> Map.fetch!("body")
    |> reline(line)
    |> Enum.map(&walk(&1, owner))
  end

  defp reline(%{} = n, l), do: Map.new(n, fn {"line", _} -> {"line", l}; {k, v} -> {k, reline(v, l)} end)
  defp reline(list, l) when is_list(list), do: Enum.map(list, &reline(&1, l))
  defp reline(x, _), do: x

  # :foo / "foo" / :"A::B" / :@ivar
  defp literal_name(%{"type" => "symbol_node"} = s), do: {:ok, s["value"] || s["unescaped"]}
  defp literal_name(%{"type" => "string_node"} = s), do: {:ok, s["unescaped"] || s["content"]}
  defp literal_name(_), do: :error

  defp macro_args(c, strings? \\ false) do
    args = (c["arguments"] && c["arguments"]["arguments"]) || []
    {kw, pos} = Enum.split_with(args, &(&1["type"] == "keyword_hash_node"))

    syms =
      for %{"type" => t} = s <- pos, t == "symbol_node" or (strings? and t == "string_node"),
          do: s["value"] || s["unescaped"]

    if length(syms) == length(pos) and syms != [] and Enum.all?(syms, &is_binary/1) do
      opts =
        for %{"elements" => els} <- kw, %{"key" => %{"type" => "symbol_node"} = k, "value" => v} <- els, into: %{},
            do: {k["value"] || k["unescaped"], v}

      {:ok, syms, opts}
    else
      :error
    end
  end

  defp attr_defs(m, sym, opts, c, owner) do
    l = c["line"]
    thread? = m in @thread
    reader? = String.ends_with?(m, "_reader") or String.ends_with?(m, "_accessor")
    writer? = String.ends_with?(m, "_writer") or String.ends_with?(m, "_accessor")
    off? = fn k -> match?(%{"type" => "false_node"}, opts[k]) end
    inst_reader? = not off?.("instance_reader") and not off?.("instance_accessor")
    inst_writer? = not off?.("instance_writer") and not off?.("instance_accessor")
    var = "@@" <> sym

    {getq, setq} =
      if thread?,
        do: {fn -> tget(owner, sym, l) end, fn val -> tset(owner, sym, val, l) end},
        # (Rails sets it here, to nil without a default: subclasses share it. See Compiler.cvar_class)
        else: {fn -> get(owner, var, l) end, fn val -> owner |> set(var, val, l) |> Map.put("__declared", true) end}

    default =
      cond do
        opts["default"] -> walk(opts["default"], owner)
        c["block"] && c["block"]["body"] -> walk(c["block"]["body"], owner)
        true -> nil
      end

    init =
      cond do
        thread? and default -> [set(owner, "@@__thread_default_" <> sym, default, l)]
        default -> [setq.(default)]
        true -> []
      end

    val = %{"type" => "local_variable_read_node", "name" => "val", "line" => l}

    reader = fn self? -> defn(sym, self?, [], [getq.()], l) end
    writer = fn self? -> defn(sym <> "=", self?, ["val"], [setq.(val)], l) end

    # a reader without a writer gets a hidden one, so that a change to what it
    # returns goes back (`config.deterministic_key = k` where `mattr_reader
    # :config`, ActiveRecord::Encryption; see Runtime.write_through)
    back = fn self? -> defn("__back_" <> sym <> "=", self?, ["val"], [setq.(val)], l) end

    init ++
      if(reader?, do: [reader.(true)] ++ if(inst_reader?, do: [reader.(false)], else: []), else: []) ++
      if(writer?, do: [writer.(true)] ++ if(inst_writer?, do: [writer.(false)], else: []), else: []) ++
      if(reader? and not writer?, do: [back.(true)] ++ if(inst_reader?, do: [back.(false)], else: []), else: [])
  end

  defp defn(name, self?, params, body, l) do
    %{
      "type" => "def_node",
      "name" => name,
      "line" => l,
      "receiver" => if(self?, do: %{"type" => "self_node", "line" => l}),
      "parameters" =>
        if(params == [],
          do: nil,
          else: %{"type" => "parameters_node", "line" => l, "requireds" => for(p <- params, do: %{"type" => "required_parameter_node", "name" => p, "line" => l}),
                  "optionals" => [], "rest" => nil, "posts" => [], "keywords" => [], "keyword_rest" => nil, "block" => nil}),
      "body" => %{"type" => "statements_node", "line" => l, "body" => body}
    }
  end

  # retry in the rescue clauses (not in nested begin/def/blocks)
  defp has_retry?(%{"type" => "retry_node"}), do: true
  defp has_retry?(%{"type" => t}) when t in ~w(begin_node def_node block_node lambda_node), do: false
  defp has_retry?(%{} = n), do: Enum.any?(Map.values(n), &has_retry?/1)
  defp has_retry?(l) when is_list(l), do: Enum.any?(l, &has_retry?/1)
  defp has_retry?(_), do: false

  # every retry is the last statement of its branch
  defp retry_tail?(nil), do: true

  defp retry_tail?(%{"type" => "rescue_node"} = r),
    do: stmts_tail?(r["statements"]) and retry_tail?(r["subsequent"])

  defp stmts_tail?(nil), do: true

  defp stmts_tail?(%{"body" => stmts}) do
    {init, last} = Enum.split(stmts, -1)
    not Enum.any?(init, &has_retry?/1) and Enum.all?(last, &tail_ok?/1)
  end

  defp tail_ok?(%{"type" => "retry_node"}), do: true
  defp tail_ok?(%{"type" => t} = n) when t in ["if_node", "unless_node"],
    do: not has_retry?(n["predicate"]) and stmts_tail?(n["statements"]) and else_tail?(n["subsequent"] || n["else_clause"])
  defp tail_ok?(n), do: not has_retry?(n)

  defp else_tail?(nil), do: true
  defp else_tail?(%{"type" => "else_node"} = e), do: stmts_tail?(e["statements"])
  defp else_tail?(%{"type" => t} = n) when t in ["if_node", "unless_node"], do: tail_ok?(n)
  defp else_tail?(%{"body" => _} = s), do: stmts_tail?(s)
  defp else_tail?(_), do: false

  # `retry if c; rest` -> `if c then retry else rest end`, so retry ends its branch
  defp hoist_retries(nil), do: nil

  defp hoist_retries(%{"type" => "rescue_node"} = r),
    do: %{r | "statements" => hoist_stmts(r["statements"]), "subsequent" => hoist_retries(r["subsequent"])}

  defp hoist_stmts(%{"body" => stmts} = s), do: %{s | "body" => hoist_list(stmts)}
  defp hoist_stmts(other), do: other

  defp hoist_list([%{"type" => t} = cond | rest]) when t in ["if_node", "unless_node"] and rest != [] do
    branch = cond["statements"]
    other = cond["subsequent"] || cond["else_clause"]

    if other == nil and branch != nil and stmts_tail?(branch) and has_retry?(branch) do
      l = cond["line"]
      rest_s = %{"type" => "statements_node", "line" => l, "body" => hoist_list(rest)}
      key = if t == "if_node", do: "subsequent", else: "else_clause"
      [Map.put(cond, key, %{"type" => "else_node", "line" => l, "statements" => rest_s})]
    else
      [cond | hoist_list(rest)]
    end
  end

  defp hoist_list([st | rest]), do: [st | hoist_list(rest)]
  defp hoist_list([]), do: []

  defp replace_retry(%{"type" => "retry_node"}, with), do: with
  defp replace_retry(%{"type" => t} = n, _with) when t in ~w(begin_node def_node block_node lambda_node), do: n
  defp replace_retry(%{} = n, with), do: Map.new(n, fn {k, v} -> {k, replace_retry(v, with)} end)
  defp replace_retry(l, with) when is_list(l), do: Enum.map(l, &replace_retry(&1, with))
  defp replace_retry(x, _), do: x

  defp walk_map(n, owner), do: Map.new(n, fn {k, v} -> {k, walk(v, owner)} end)

  defp thread_current?(%{"type" => "call_node", "name" => "current", "arguments" => nil,
                         "receiver" => %{"type" => t} = r}) when t in ["constant_read_node", "constant_path_node"],
    do: RuBEAM.Compiler.Namespaces.path_name(r) in ["Thread", "::Thread", "Fiber", "::Fiber"]

  defp thread_current?(_), do: false

  defp args_of(n), do: (n["arguments"] && n["arguments"]["arguments"]) || []

  defp tl(name, args, l),
    do: call(%{"type" => "constant_read_node", "name" => "Thread", "line" => l}, name, args, l)

  defp scoped("Object", name), do: name
  defp scoped(owner, name), do: owner <> "::" <> name

  defp get(owner, v, l), do: %{"type" => "__cvar_get", "owner" => owner, "name" => v, "line" => l}
  defp set(owner, v, val, l), do: %{"type" => "__cvar_set", "owner" => owner, "name" => v, "value" => val, "line" => l}

  # per-process (thread) attribute, falling back to its default
  defp tget(owner, sym, l), do: %{"type" => "__tvar_get", "owner" => owner, "name" => sym, "line" => l}
  defp tset(owner, sym, val, l), do: %{"type" => "__tvar_set", "owner" => owner, "name" => sym, "value" => val, "line" => l}

  defp call(recv, name, args, l) do
    %{"type" => "call_node", "receiver" => recv, "name" => name, "line" => l, "block" => nil, "safe_navigation" => false,
      "arguments" => %{"type" => "arguments_node", "arguments" => args, "line" => l}}
  end
end
