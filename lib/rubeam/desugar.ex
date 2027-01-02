defmodule RuBEAM.Desugar do
  @moduledoc """
  Source-level rewrites applied before either backend sees the program.

    * `loop do ... end` -> `while true ... end` (so `break`/`next` and
      rebinding outer locals work exactly like a while loop)
    * `each_with_object(memo) { |x, acc| }` -> `reduce(memo) { |acc, x| ...; acc }`
  """

  # core methods that change their receiver and always return it (names a
  # record or a user class would use for something else are left out: `update`;
  # `<<` chains the compiler already writes back)
  @adds RuBEAM.Mutation.adds()
  @returns_self ~w(map! collect! sort! sort_by! shuffle! reverse! rotate! concat push append unshift prepend
                   keep_if delete_if merge! transform_values! transform_keys!)

  # {variable, the calls on it bottom-up} for `v.m1.m2` where each m returns v
  defp self_chain(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => t} = r} = c) when m in @returns_self do
    cond do
      t in ["local_variable_read_node", "instance_variable_read_node"] -> {r, [c]}
      t == "call_node" -> with {base, calls} <- self_chain(r), do: {base, calls ++ [c]}
      true -> nil
    end
  end

  defp self_chain(_), do: nil

  @doc "run/1 of a whole program: whether it has a `using` of its own, and the modules that refine, are known first"
  def program(ast) do
    Process.put({__MODULE__, :using}, using(ast, {nil, :top}, %{own: [], refining: MapSet.new(), classes: %{}}))
    renamed = renamed(ast, [], %{})
    Process.put({__MODULE__, :renamed}, renamed)
    ractors = for {{:ractor, scope}, _} <- renamed, into: MapSet.new(), do: scope
    ast = if :class in (Process.get({__MODULE__, :using}).own), do: in_classes(ast, nil), else: ast
    ast = if Enum.any?(renamed, fn {k, _} -> is_binary(k) end), do: resolved(ast, [], modules(ast, [], MapSet.new())), else: ast
    run(if(MapSet.size(ractors) == 0, do: ast, else: own_ractors(ast, [], ractors, MapSet.member?(ractors, []))))
  end

  # the calls of `using` in a class or a module: whose
  defp in_classes(%{"type" => "call_node", "name" => "using", "receiver" => nil} = n, class), do: if(class, do: Map.put(n, "__in_class", class), else: n)
  defp in_classes(%{"type" => t, "name" => name, "body" => b} = n, _) when t in ["class_node", "module_node"], do: %{n | "body" => in_classes(b, name || "?")}
  # (Ruby's can't be called in a method)
  defp in_classes(%{"type" => "def_node"} = n, _), do: Map.new(n, fn {k, v} -> {k, in_classes(v, :method)} end)
  defp in_classes(%{} = n, class), do: Map.new(n, fn {k, v} -> {k, in_classes(v, class)} end)
  defp in_classes(l, class) when is_list(l), do: Enum.map(l, &in_classes(&1, class))
  defp in_classes(x, _), do: x

  # Whether `using` in the body of this class can be a method of the program's: the class's own, one of a class above it,
  # or a mixed in module's (any, where some module has a `using`: `extend` may be in an `included` hook). By the last
  # part of the names.
  defp own_using?(class, classes, seen \\ []) do
    case not Enum.member?(seen, class) and classes do
      %{^class => c} ->
        c.own or (c.mixes and Enum.any?(classes, fn {_, c} -> c.offers end)) or Enum.any?(c.above, &own_using?(&1, classes, [class | seen]))

      _ ->
        false
    end
  end

  # `Shop::MAX` in Outer, which has a Shop of its own, is Outer::Shop's: its full name, for `renamed`
  defp resolved(%{"type" => "constant_path_node", "parent" => p} = n, scopes, modules) when p != nil do
    with name when is_binary(name) <- RuBEAM.Compiler.Namespaces.path_name(n), false <- String.starts_with?(name, "::"),
         [first | _] = String.split(name, "::"), scope when scope != nil <- Enum.find(scopes, &MapSet.member?(modules, &1 <> "::" <> first)),
         do: Map.put(n, "__full", scope <> "::" <> name),
         else: (_ -> %{n | "parent" => resolved(p, scopes, modules)})
  end

  defp resolved(%{"type" => t, "constant_path" => c, "body" => b} = n, scopes, modules) when t in ["class_node", "module_node"],
    do: %{n | "body" => resolved(b, [inner(scopes, c) | scopes], modules)}

  defp resolved(%{} = n, scopes, modules), do: Map.new(n, fn {k, v} -> {k, resolved(v, scopes, modules)} end)
  defp resolved(l, scopes, modules) when is_list(l), do: Enum.map(l, &resolved(&1, scopes, modules))
  defp resolved(x, _, _), do: x

  defp modules(%{"type" => t, "constant_path" => c, "body" => b}, scopes, acc) when t in ["class_node", "module_node"] do
    full = inner(scopes, c)
    modules(b, [full | scopes], MapSet.put(acc, full))
  end

  defp modules(%{} = n, scopes, acc), do: Enum.reduce(Map.values(n), acc, &modules(&1, scopes, &2))
  defp modules(l, scopes, acc) when is_list(l), do: Enum.reduce(l, acc, &modules(&1, scopes, &2))
  defp modules(_, _, acc), do: acc

  defp inner(scopes, c) do
    case {RuBEAM.Compiler.Namespaces.path_name(c) || "?", scopes} do
      {"::" <> name, _} -> name
      {name, []} -> name
      {name, [outer | _]} -> outer <> "::" <> name
    end
  end

  # (a program's own Outer::Ractor is what the name means in Outer)
  defp own_ractors(%{"type" => "constant_read_node", "name" => "Ractor"} = n, _, _, own?), do: if(own?, do: Map.put(n, "__own", true), else: n)

  # (Frozen took it for Ruby's, and what it returned for frozen)
  defp own_ractors(%{"__was" => was}, path, all, true), do: own_ractors(was, path, all, true)

  defp own_ractors(%{"type" => t, "constant_path" => c} = n, path, all, own?) when t in ["class_node", "module_node"] do
    path = path ++ [RuBEAM.Compiler.Namespaces.path_name(c) || "?"]
    Map.update!(n, "body", &own_ractors(&1, path, all, own? or MapSet.member?(all, path)))
  end

  defp own_ractors(%{} = n, path, all, own?), do: Map.new(n, fn {k, v} -> {k, own_ractors(v, path, all, own?)} end)
  defp own_ractors(l, path, all, own?) when is_list(l), do: Enum.map(l, &own_ractors(&1, path, all, own?))
  defp own_ractors(x, _, _, _), do: x

  # Active Support's `deprecate_constant :DATE_FORMATS, "ActiveSupport::TimeFormats::DEPRECATED_LIST", deprecator: …`:
  # "Time::DATE_FORMATS" => the other one's name. And {:ractor, scope} for each that has a Ractor of its own
  defp renamed(%{"type" => t, "constant_path" => c, "body" => b}, path, acc) when t in ["class_node", "module_node"] do
    name = RuBEAM.Compiler.Namespaces.path_name(c) || "?"
    renamed(b, path ++ [name], if(name == "Ractor", do: Map.put(acc, {:ractor, path}, true), else: acc))
  end

  defp renamed(%{"type" => "def_node"}, _, acc), do: acc
  defp renamed(%{"type" => "call_node", "name" => "deprecate_constant"} = c, path, acc) do
    case replaced(c) do
      {old, new} -> Map.put(acc, Enum.map_join(path ++ [old], "::", &String.trim_leading(&1, "::")), new)
      nil -> acc
    end
  end

  defp renamed(%{} = n, path, acc), do: Enum.reduce(Map.values(n), acc, &renamed(&1, path, &2))
  defp renamed(l, path, acc) when is_list(l), do: Enum.reduce(l, acc, &renamed(&1, path, &2))
  defp renamed(_, _, acc), do: acc

  # (Ruby's own takes names only, and has no `deprecator:`)
  defp replaced(%{"receiver" => nil, "arguments" => %{"arguments" => [%{"type" => t, "unescaped" => old}, %{"type" => "string_node", "unescaped" => new}, %{"type" => "keyword_hash_node", "elements" => kws}]}})
       when t in ["symbol_node", "string_node"],
       do: if(Enum.any?(kws, &match?(%{"key" => %{"unescaped" => "deprecator"}}, &1)), do: {old, String.trim_leading(new, "::")})

  defp replaced(_), do: nil

  # (own: whose methods named `using` the program has. :top, one that any code can call, or :class, a class's or a
  # module's. classes: what own_using? asks of each)
  defp using(%{"type" => "def_node", "name" => "using"} = d, {name, at}, acc) do
    case at do
      :top -> %{acc | own: [:top | acc.own]}
      # (an object's method, which a class's body can't call, but its methods can)
      :class_body when :erlang.map_get("receiver", d) == nil -> %{acc | own: [:class | acc.own]}
      :module when :erlang.map_get("receiver", d) == nil -> %{class_fact(acc, name, %{own: true, offers: true}) | own: [:class | acc.own]}
      _ -> %{class_fact(acc, name, %{own: true}) | own: [:class | acc.own]}
    end
  end

  defp using(%{"type" => "def_node"}, _, acc), do: acc
  defp using(%{"type" => "call_node", "name" => "refine", "receiver" => nil}, {name, _}, acc), do: %{acc | refining: MapSet.put(acc.refining, name)}
  defp using(%{"type" => "call_node", "name" => m, "receiver" => nil} = n, {name, at} = place, acc) when m in ["include", "extend", "prepend"] and at != :top,
    do: using(Map.values(n), place, class_fact(acc, name, %{mixes: true}))

  defp using(%{"type" => "module_node", "name" => name, "body" => b}, _, acc), do: using(b, {name, :module}, class_fact(acc, name, %{}))

  defp using(%{"type" => "class_node", "name" => name, "body" => b} = c, _, acc) do
    up = RuBEAM.Compiler.Namespaces.path_name(c["superclass"])
    using(b, {name, :class_body}, class_fact(acc, name, if(up, do: %{above: [up |> String.split("::") |> List.last()]}, else: %{})))
  end

  defp using(%{"type" => "singleton_class_node", "body" => b}, {name, _}, acc), do: using(b, {name, :singleton}, acc)
  defp using(%{} = n, at, acc), do: Enum.reduce(Map.values(n), acc, &using(&1, at, &2))
  defp using(l, at, acc) when is_list(l), do: Enum.reduce(l, acc, &using(&1, at, &2))
  defp using(_, _, acc), do: acc

  defp class_fact(acc, name, facts) do
    c = Map.get(acc.classes, name, %{own: false, offers: false, mixes: false, above: []})
    %{acc | classes: Map.put(acc.classes, name, Map.merge(c, facts, fn :above, a, b -> a ++ b; _, _, v -> v end))}
  end

  # what may have `x.y = v` as its value (see setter_value)
  @holds_setter ~w(call_node or_node and_node parentheses_node if_node unless_node)

  # `Ractor.current == Ractor.main` (is this the main one?): there's no Ractor here but the
  # one that all code runs in, and `defined?(Ractor)` is nil. (Only the two compared: a
  # program may have a Ractor of its own)
  def run(%{"type" => "call_node", "name" => op, "line" => l,
            "receiver" => %{"type" => "call_node", "name" => a, "receiver" => %{"type" => "constant_read_node", "name" => "Ractor"} = r, "arguments" => nil, "block" => nil},
            "arguments" => %{"arguments" => [%{"type" => "call_node", "name" => b, "receiver" => %{"type" => "constant_read_node", "name" => "Ractor"}, "arguments" => nil, "block" => nil}]}})
      when op in ["==", "!=", "equal?"] and {a, b} in [{"current", "main"}, {"main", "current"}] and not is_map_key(r, "__own"),
      do: %{"type" => if(op == "!=", do: "false_node", else: "true_node"), "line" => l}

  def run(%{"__was" => _} = n), do: n |> Map.delete("__was") |> run()

  # `Ractor.make_shareable(x)`, which some gems call without asking for a Ractor
  # (ViewComponent): any process may read any value here, so what's left of it is that x is frozen
  def run(%{"type" => "call_node", "name" => "make_shareable", "block" => nil, "receiver" => %{"type" => "constant_read_node", "name" => "Ractor"} = r,
            "arguments" => %{"arguments" => [%{"type" => t} = x]}} = n)
      when t not in ["splat_node", "keyword_hash_node", "block_argument_node"] and not is_map_key(r, "__own"),
      do: run(%{n | "name" => "freeze", "receiver" => x, "arguments" => nil})

  # `(lookup_context).formats = v` (what `delegate :formats=` is written as): the
  # receiver without its parentheses, so that the change goes back to it
  def run(%{"type" => "call_node", "receiver" => %{"type" => "parentheses_node", "body" => %{"body" => [%{"type" => rt} = r]}}} = n)
      when rt in ["call_node", "local_variable_read_node", "instance_variable_read_node", "self_node", "constant_read_node", "constant_path_node"],
      do: run(%{n | "receiver" => r})

  # `module_eval { … const_set(:TABLE, table).freeze }`, `const_set :A, 1` in a
  # class's body: `TABLE = table`, so that the program's code finds the constant
  def run(%{"type" => t, "body" => %{"type" => "statements_node", "body" => stmts} = b} = c) when t in ["class_node", "module_node"] and not is_map_key(c, "__consts") do
    run(%{c | "body" => %{b | "body" => Enum.flat_map(stmts, &own_body/1)}} |> Map.put("__consts", true))
  end

  # `xs.map { |x| x.y = v }`: the block's value is v (see setter_value). Not where
  # nobody reads it, or where Lower takes the block's statements as they're
  # written: these, and macros (`included do … end`: no receiver)
  @unread ~w(each each_with_index each_pair each_with_object times tap configure class_eval module_eval class_exec
             instance_eval instance_exec new on_load)

  def run(%{"type" => "call_node", "name" => n, "receiver" => r, "block" => %{"type" => "block_node", "body" => %{} = body} = b} = c)
      when not is_map_key(b, "__tail") do
    body = if r != nil and n not in @unread, do: body |> chunk_tail() |> setter_tail(), else: chunk_tail(body)
    run(%{c | "block" => %{b | "body" => body} |> Map.put("__tail", true)})
  end

  # `__method__` and `__callee__`: the method's name (an alias's copy gets its
  # own `__callee__`, see Namespaces.aliases)
  # (nobody reads what a hook returns, and Lower reads a hook's statements as
  # they were written: `klass.x = v` at its end must stay one)
  def run(%{"type" => "def_node", "name" => n, "receiver" => %{"type" => "self_node"}} = d)
      when not is_map_key(d, "__named") and n in ~w(included extended inherited prepended append_features extend_object),
      do: run(d |> Map.put("__named", true) |> Map.update!("body", &own_name(&1, n)))

  def run(%{"type" => "def_node", "name" => n} = d) when not is_map_key(d, "__named"),
    do: run(d |> Map.put("__named", true) |> Map.update!("body", &(&1 |> own_name(n) |> setter_tail())))

  # `conn.query_cache ||= v` -> `conn.query_cache || (conn.query_cache = v)`
  # (and `&&=`), for a receiver that's safe to evaluate twice (a variable, or a
  # reader: `relation.lock_value ||= v`)
  def run(%{"type" => t, "receiver" => %{"type" => rt} = r, "read_name" => rn, "write_name" => wn, "value" => v} = n)
      when t in ["call_or_write_node", "call_and_write_node"] and
             (rt in ["local_variable_read_node", "self_node", "instance_variable_read_node", "constant_read_node", "constant_path_node"] or
                (rt == "call_node" and :erlang.map_get("receiver", r) == nil and :erlang.map_get("arguments", r) == nil and
                   :erlang.map_get("block", r) == nil)) do
    l = n["line"]
    read = %{"type" => "call_node", "receiver" => r, "name" => rn, "arguments" => nil, "block" => nil, "line" => l}

    write = %{"type" => "call_node", "receiver" => r, "name" => wn, "block" => nil, "line" => l,
              "arguments" => %{"type" => "arguments_node", "arguments" => [v], "line" => l}}

    run(%{"type" => if(t == "call_or_write_node", do: "or_node", else: "and_node"), "left" => read, "right" => setter_value(write), "line" => l})
  end

  # `xs.each_slice(2).with_index { … }`, `3.times.each { … }`: the value is what
  # each_slice was called on (`(xs.each_slice(2).with_index { … }; xs)`), as an
  # enumerator here is an array of what the method would yield. Not where the
  # value is thrown away, nor with a `break` in the block, whose value it may be.
  def run(%{"type" => "call_node", "name" => n, "block" => %{}} = c)
      when n in ["with_index", "each_with_index", "each", "each_slice", "each_cons", "each_entry"] and not is_map_key(c, "__own_value") do
    c = Map.put(c, "__own_value", true)

    # (`xs.each_with_index { … }` is the array already)
    chain = if n in ["each_slice", "each_cons", "each_entry"], do: c, else: c["receiver"]

    # (`&` alone: a block that may not be there, and has no name to ask)
    own? = break?(c["block"]) or match?(%{"type" => "block_argument_node", "expression" => nil}, c["block"])

    case not own? && iterated(chain) do
      {over, how, call} ->
        l = c["line"]

        call = if chain == c, do: call, else: &%{c | "receiver" => call.(&1)}

        {before, over, call} =
          if over["type"] in ["local_variable_read_node", "instance_variable_read_node", "self_node", "integer_node"] do
            {[], over, call.(over)}
          else
            t = "__over_#{RuBEAM.Fresh.id(l)}"
            read = %{"type" => "local_variable_read_node", "name" => t, "line" => l}
            {[%{"type" => "local_variable_write_node", "name" => t, "value" => over, "line" => l}], read, call.(read)}
          end

        run(%{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => before ++ over(how, call, over, l)}})

      _ ->
        run(c)
    end
  end

  # `yield source = self.source.dup` -> `source = …; yield source`: the variable
  # is there after the call, with what the block changed of it
  def run(%{"type" => "yield_node", "arguments" => %{"arguments" => [%{"type" => "local_variable_write_node", "name" => v} = w | rest]} = a} = n) do
    l = n["line"]
    y = %{n | "arguments" => %{a | "arguments" => [%{"type" => "local_variable_read_node", "name" => v, "line" => l} | rest]}}
    run(%{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => [w, y]}})
  end

  # `self.select_values |= fields` -> `self.select_values = select_values | fields`,
  # for the same receivers: the setter's write then reaches self (the general
  # path stored the value back into a temporary)
  def run(%{"type" => "call_operator_write_node", "receiver" => %{"type" => rt} = r, "read_name" => rn, "write_name" => wn,
            "binary_operator" => op, "value" => v} = n)
      when is_binary(op) and rt in ["local_variable_read_node", "self_node", "instance_variable_read_node"] do
    l = n["line"]
    read = %{"type" => "call_node", "receiver" => r, "name" => rn, "arguments" => nil, "block" => nil, "line" => l}
    calc = %{"type" => "call_node", "receiver" => read, "name" => op, "block" => nil, "line" => l,
             "arguments" => %{"type" => "arguments_node", "arguments" => [v], "line" => l}}

    run(%{"type" => "call_node", "receiver" => r, "name" => wn, "block" => nil, "line" => l,
          "arguments" => %{"type" => "arguments_node", "arguments" => [calc], "line" => l}})
  end

  # `(h[k] ||= []) << x` -> `h[k] ||= []; h[k] << x`: the element is read again
  # through the variable, so the change goes back into h (the value `||=`
  # returned is a copy). For a variable or Thread.current.
  def run(%{"type" => "call_node", "line" => l,
            "receiver" => %{"type" => "parentheses_node",
                            "body" => %{"body" => [%{"type" => "index_or_write_node", "receiver" => r, "arguments" => %{"arguments" => [k]} = args} = orw]}}} = n)
      when is_map(r) and is_map(k) do
    elem = fn args -> %{"type" => "call_node", "name" => "[]", "receiver" => r, "arguments" => args, "block" => nil, "line" => l} end

    cond do
      # `((@h ||= {})[k] ||= []) << x`: the variable first
      or_written(r) != nil ->
        {before, r} = or_written(r)
        run(in_order(before ++ [put_in(n, ["receiver", "body", "body"], [%{orw | "receiver" => r}])], l))

      not indexed?(r) ->
        Map.new(n, fn {k, v} -> {k, run(v)} end)

      RuBEAM.Mutation.plain_key?(k) ->
        run(%{"type" => "parentheses_node", "line" => l,
              "body" => %{"type" => "statements_node", "line" => l, "body" => [orw, Map.put(n, "receiver", elem.(args))]}})

      # `(h[key_of(x)] ||= []) << x`: the key is computed once
      k["type"] not in ["splat_node", "keyword_hash_node", "block_argument_node"] ->
        var = "__index_key_#{l}"
        args = %{args | "arguments" => [%{"type" => "local_variable_read_node", "name" => var, "depth" => 0, "line" => l}]}

        run(%{"type" => "parentheses_node", "line" => l,
              "body" => %{"type" => "statements_node", "line" => l,
                          "body" => [%{"type" => "local_variable_write_node", "name" => var, "depth" => 0, "value" => k, "line" => l},
                                     %{orw | "arguments" => args}, Map.put(n, "receiver", elem.(args))]}})

      true ->
        Map.new(n, fn {k, v} -> {k, run(v)} end)
    end
  end

  # `xs.map!.with_index { |x, i| … }`: what `xs.map.with_index { … }` gives replaces what's in xs
  def run(%{"type" => "call_node", "name" => wi, "block" => %{}, "line" => l,
            "receiver" => %{"type" => "call_node", "name" => bang, "receiver" => %{} = r, "arguments" => nil, "block" => nil} = inner} = n)
      when wi in ["with_index", "each_with_index"] and bang in ["map!", "collect!", "sort_by!", "select!", "filter!", "keep_if", "reject!", "delete_if"] do
    plain = case bang do "keep_if" -> "select"; "delete_if" -> "reject"; b -> String.trim_trailing(b, "!") end

    new = %{n | "receiver" => %{inner | "name" => plain}}

    # (of a value nothing else holds, that's all there is to it)
    run(if steady?(r),
      do: %{"type" => "call_node", "name" => "replace", "receiver" => r, "block" => nil, "line" => l,
            "arguments" => %{"type" => "arguments_node", "arguments" => [new], "line" => l}},
      else: new)
  end

  # `list.push(1) << 2 << 3`: one chain, for the compiler (Mutation.chain_of_adds)
  def run(%{"type" => "call_node", "name" => m, "block" => nil, "receiver" => %{"type" => "call_node", "name" => m2, "block" => nil}} = n)
      when m in @adds and m2 in @adds and not is_map_key(n, "__adds") do
    base = RuBEAM.Mutation.added_to(n)

    cond do
      # `(h[k] ||= []) << a << b` -> `h[k] ||= []; h[k] << a << b`
      or_written(base) != nil ->
        {before, place} = or_written(base)
        run(in_order(before ++ [on_place(n, base, place)], n["line"]))

      # (`x.items[0]`: whether items can be asked for again, the compiler knows)
      RuBEAM.Mutation.place?(base, &(base["name"] == "[]" and &1["arguments"] == nil and &1["block"] == nil and &1["safe_navigation"] != true)) ->
        chain_parts(n, base)

      true ->
        run(Map.put(n, "__adds", true))
    end
  end

  # `order_args.map! { … }.flatten!`: the first call returns its receiver, so the
  # second changes it too: `(order_args.map! { … }; order_args.flatten!)`. A whole
  # chain at once (`a.push(1).push(2).push(3)`), so no call lands on a temporary.
  def run(%{"type" => "call_node", "name" => outer, "receiver" => %{"type" => "call_node", "name" => rm} = recv} = n) when rm in @returns_self do
    case self_chain(recv) do
      {base, [_ | _] = calls} ->
        if RuBEAM.Mutation.mutator?(outer) do
          l = n["line"]
          body = Enum.map(calls ++ [n], &%{&1 | "receiver" => base})
          run(%{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => body}})
        else
          Map.new(n, fn {k, v} -> {k, run(v)} end)
        end

      _ ->
        Map.new(n, fn {k, v} -> {k, run(v)} end)
    end
  end

  # `refine Array do def dclone … end end` (rexml): methods a core class doesn't have are
  # defined on it, for all the program. Other refinements are left, and don't compile: a
  # method the class has would change everywhere. (Not said here: it may be in a branch not taken.)
  def run(%{"type" => "call_node", "name" => "refine", "receiver" => nil, "arguments" => %{"arguments" => [%{"type" => "constant_read_node", "name" => c}]},
            "block" => %{"type" => "block_node", "parameters" => nil, "body" => %{"body" => [_ | _] = body}}, "line" => l} = n)
      when not is_map_key(n, "__kept") do
    has = if c == "Object", do: &RuBEAM.MethodTables.public_object?/1, else: &(RuBEAM.MethodTables.responds?(c, &1) != false)

    if Enum.all?(body, &(match?(%{"type" => "def_node", "receiver" => nil}, &1) and not has.(&1["name"]))),
      do: run(%{n | "name" => "class_eval", "receiver" => %{"type" => "constant_path_node", "parent" => nil, "name" => c, "line" => l}, "arguments" => nil}),
      else: run(Map.put(n, "__kept", true))
  end

  # `deprecate_constant "Old", "New::Path", deprecator: …` (Active Support's, which answers const_missing): Old is the
  # other one's name still, without the warning. `Time::DATE_FORMATS[:x] = …` is a change of the other one
  def run(%{"type" => "call_node", "name" => "deprecate_constant", "receiver" => nil, "line" => l} = c) do
    case replaced(c) do
      {old, new} -> RuBEAM.Parser.parse_string!("#{old} = ::#{new}", "deprecate_constant")["statements"]["body"] |> hd() |> at_line(l)
      nil -> Map.new(c, fn {k, v} -> {k, run(v)} end)
    end
  end

  def run(%{"type" => "constant_path_node", "parent" => p, "line" => l} = n) do
    renamed = Process.get({__MODULE__, :renamed}, %{})
    name = renamed != %{} && (n["__full"] || RuBEAM.Compiler.Namespaces.path_name(n))

    case name && renamed[String.trim_leading(name, "::")] do
      new when is_binary(new) -> RuBEAM.Parser.parse_string!("::#{new}", "deprecate_constant")["statements"]["body"] |> hd() |> at_line(l)
      _ -> %{n | "parent" => run(p)}
    end
  end

  def run(%{"type" => "call_node", "name" => "using", "receiver" => nil, "block" => nil, "line" => l,
            "arguments" => %{"arguments" => [%{"type" => t} = m]}} = n) when t in ["constant_read_node", "constant_path_node"] do
    # (not a call of the program's own `def using`, unless it names a module that refines)
    %{own: own, refining: refining, classes: classes} = Process.get({__MODULE__, :using}, %{own: [], refining: MapSet.new(), classes: %{}})
    own? = :top in own or (:class in own and (n["__in_class"] == :method or own_using?(n["__in_class"], classes)))

    if own? and (n["__in_class"] == :method or not MapSet.member?(refining, m["name"])),
      do: Map.new(n, fn {k, v} -> {k, run(v)} end),
      else: %{"type" => "nil_node", "line" => l}
  end

  # `singleton_class.class_eval do … end` (no block parameters): `class << self … end`
  def run(%{"type" => "call_node", "name" => ce, "arguments" => nil,
            "receiver" => %{"type" => "call_node", "name" => "singleton_class", "receiver" => r, "arguments" => nil},
            "block" => %{"type" => "block_node", "parameters" => nil, "body" => body}} = n)
      when ce in ["class_eval", "class_exec", "instance_eval"] and (r == nil or :erlang.map_get("type", r) == "self_node") do
    l = n["line"]
    body = body || %{"type" => "statements_node", "body" => [], "line" => l}
    run(%{"type" => "singleton_class_node", "expression" => %{"type" => "self_node", "line" => l}, "body" => body, "line" => l})
  end

  # `mod.singleton_class.instance_eval do define_method(:x) { … } end` (Rails'
  # isolate_namespace): a class and its singleton class are the same value here,
  # so the methods defined name whose they are
  def run(%{"type" => "call_node", "name" => ce, "arguments" => nil,
            "receiver" => %{"type" => "call_node", "name" => "singleton_class", "receiver" => %{"type" => t} = on, "arguments" => nil} = sc,
            "block" => %{"type" => "block_node", "parameters" => nil, "body" => %{} = body} = b} = n)
      when ce in ["class_eval", "class_exec", "instance_eval"] and t in ["local_variable_read_node", "constant_read_node", "constant_path_node", "instance_variable_read_node"],
      do: %{n | "receiver" => run(sc), "block" => %{b | "body" => run(singleton_defs(body, on))}}

  # `mod.singleton_class.class_eval "def x …"`: code for mod's own methods
  def run(%{"type" => "call_node", "name" => ce, "block" => nil, "arguments" => %{"arguments" => [_ | _]},
            "receiver" => %{"type" => "call_node", "name" => "singleton_class", "receiver" => %{} = on, "arguments" => nil}} = n)
      when ce in ["class_eval", "module_eval"],
      do: run(singleton_code(n, on))

  # `singleton_class.attr_accessor :a`, `singleton_class.delegate …`: the same in
  # `class << self`
  def run(%{"type" => "call_node", "name" => m, "block" => nil, "arguments" => %{"arguments" => [%{"type" => "symbol_node"} | _]},
            "receiver" => %{"type" => "call_node", "name" => "singleton_class", "receiver" => nil, "arguments" => nil}} = n)
      when m in ["attr_accessor", "attr_reader", "attr_writer", "delegate"] do
    l = n["line"]
    run(%{"type" => "singleton_class_node", "expression" => %{"type" => "self_node", "line" => l}, "line" => l,
          "body" => %{"type" => "statements_node", "body" => [%{n | "receiver" => nil}], "line" => l}})
  end

  # `keys.each_with_object(found) { |k, h| h[k] = … }` whose value isn't used, for
  # what it does to `found`: `found = keys.each_with_object(found) { … }`
  def run(%{"type" => "statements_node", "body" => [_, _ | _] = body} = s) when not is_map_key(s, "__memos") do
    {last, before} = List.pop_at(body, -1)

    before =
      Enum.map(before, fn
        %{"type" => "call_node", "name" => "each_with_object", "receiver" => %{}, "block" => %{"type" => "block_node"}, "line" => l,
          "arguments" => %{"arguments" => [%{"type" => "local_variable_read_node", "name" => n}]}} = c ->
          %{"type" => "local_variable_write_node", "name" => n, "line" => l, "value" => c}

        # (its value isn't used: see iterated)
        %{"type" => "call_node", "block" => %{}} = c ->
          Map.put(c, "__own_value", true)

        n ->
          n
      end)

    run(s |> Map.put("__memos", true) |> Map.put("body", before ++ [last]))
  end

  # `names = singleton_class.attr_accessor :a, :b` and later `*names` in the same
  # module body: the method names themselves
  def run(%{"type" => "statements_node", "body" => [_ | _] = body} = s) when not is_map_key(s, "__acc") do
    s = Map.put(s, "__acc", true)

    case Enum.split_while(body, &(accessor_names(&1) == nil and macro_list(&1, body) == nil)) do
      {_, []} ->
        run(s)

      {before, [%{"value" => %{"type" => "array_node", "elements" => syms}} = w | rest]} ->
        run(%{s | "body" => before ++ splice(rest, w["name"], syms)})

      {before, [w | rest]} ->
        syms = Enum.map(accessor_names(w), &%{"type" => "symbol_node", "unescaped" => &1, "line" => w["line"]})
        run(%{s | "body" => before ++ [w["value"] | splice(rest, w["name"], syms)]})
    end
  end

  # `Regexp.last_match` is `$~`, `Regexp.last_match(1)` is `$~ && $~[1]`
  def run(%{"type" => "call_node", "name" => "last_match", "receiver" => %{"type" => t, "name" => "Regexp"}} = n)
      when t in ["constant_read_node", "constant_path_node"] do
    last = %{"type" => "global_variable_read_node", "name" => "$~", "line" => n["line"]}

    if n["arguments"],
      do: %{"type" => "and_node", "line" => n["line"], "left" => last, "right" => run(%{n | "name" => "[]", "receiver" => last})},
      else: last
  end

  # `xs.map(&:name)`: marked for the compiler, which makes a block of it (see
  # Compiler.sym_block). Only for the methods that just call it: another may keep
  # it, and ask it things a Symbol's Proc answers differently.
  @sym_each ~w(map collect flat_map filter_map each select filter reject find detect any? all? none? partition group_by sort_by min_by max_by
               sum count to_h index_by each_with_index take_while drop_while uniq find_index delete_if keep_if)
  def run(%{"type" => "call_node", "name" => m, "receiver" => %{}, "block" => %{"type" => "block_argument_node", "expression" => %{"type" => "symbol_node"}} = b} = n)
      when m in @sym_each and not is_map_key(b, "__each"),
      do: run(%{n | "block" => Map.put(b, "__each", true)})

  # `xs.each.with_object(memo) { … }`
  def run(%{"type" => "call_node", "name" => "with_object", "receiver" => %{"type" => "call_node"}, "block" => %{"type" => "block_node"}} = n),
    do: run(%{n | "name" => "each_with_object"})

  # `send :include, X` on self (globalid's load hook): `include X`
  def run(%{"type" => "call_node", "receiver" => nil, "name" => s, "block" => nil,
            "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => name}, _ | _] = [_ | mods]} = args} = n)
      when s in ["send", "__send__"] and name in ["include", "extend", "prepend"],
      do: run(%{n | "name" => name, "arguments" => %{args | "arguments" => mods}})

  # `binding.local_variable_get(:if)` (a keyword parameter named like a
  # keyword): the local itself
  def run(%{"type" => "call_node", "name" => "local_variable_get", "block" => nil,
            "receiver" => %{"type" => "call_node", "name" => "binding", "receiver" => nil, "arguments" => nil},
            "arguments" => %{"arguments" => [%{"type" => "symbol_node"} = sym]}} = n),
      do: %{"type" => "local_variable_read_node", "name" => sym["unescaped"] || sym["value"], "line" => n["line"]}

  # `self::OPTION_NAMES = […]` in a class body (where it's legal): `OPTION_NAMES = […]`
  def run(%{"type" => "constant_path_write_node", "target" => %{"parent" => %{"type" => "self_node"}, "name" => name}, "value" => v} = n),
    do: run(%{"type" => "constant_write_node", "name" => name, "value" => v, "line" => n["line"]})

  # `for x in xs; break if …; end`: a `while` over the elements (without `break` or `next`
  # it's a fold, which is faster). Its value is xs, or what a break gives.
  def run(%{"type" => "for_node", "index" => %{"type" => "local_variable_target_node", "name" => x}, "collection" => coll, "statements" => body, "line" => l} = n) do
    if jumps?(body) do
      [all, els, i, done, got] = for k <- ~w(all els i done got), do: "__for_#{k}#{RuBEAM.Fresh.id(l)}"

      %{"statements" => %{"body" => [set | rest]}} =
        RuBEAM.Parser.parse_string!("""
        #{all} = nil
        #{els} = #{all}.to_a
        #{i} = 0
        #{done} = false
        #{got} = nil
        while #{i} < #{els}.length || (#{done} = true; false)
          #{x} = #{els}[#{i}]
          #{i} += 1
        end
        #{done} ? #{all} : #{got}
        """, "for")

      {before, [loop, value]} = Enum.split(rest, -2)
      loop = put_in(loop, ["statements", "body"], loop["statements"]["body"] ++ break_with(body["body"], got))
      relined = fn ns -> Enum.map(ns, &at_line(&1, l)) end
      [set] = relined.([set])
      stmts = [%{set | "value" => coll}] ++ relined.(before) ++ [%{loop | "line" => l}] ++ relined.([value])
      run(%{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => stmts}})
    else
      Map.new(n, fn {k, v} -> {k, run(v)} end)
    end
  end

  # `begin … end while x`: `first = true; while first || x; first = false; …; end`
  # (a `next` in it goes on to x, so x can't be a `break unless x` at the end)
  def run(%{"type" => t, "begin_modifier" => true, "predicate" => pred, "statements" => body, "line" => l} = n) when t in ["while_node", "until_node"] do
    name = "__first#{RuBEAM.Fresh.id(l)}"
    first = %{"type" => "local_variable_read_node", "name" => name, "line" => l}
    set = fn v -> %{"type" => "local_variable_write_node", "name" => name, "value" => %{"type" => v, "line" => l}, "line" => l} end
    pred = run(pred)

    pred =
      if t == "while_node",
        do: %{"type" => "or_node", "left" => first, "right" => pred, "line" => l},
        else: %{"type" => "and_node", "left" => %{"type" => "call_node", "name" => "!", "receiver" => first, "arguments" => nil, "block" => nil, "line" => l}, "right" => pred, "line" => l}

    %{"body" => stmts} = body = run(body)
    loop = %{Map.delete(n, "begin_modifier") | "predicate" => pred, "statements" => %{body | "body" => [set.("false_node") | stmts]}}
    %{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => [set.("true_node"), loop]}}
  end

  def run(%{"type" => "call_node", "receiver" => nil, "name" => "loop", "arguments" => nil,
            "block" => %{"type" => "block_node", "parameters" => nil, "body" => body}} = n) do
    %{"type" => "while_node", "line" => n["line"], "predicate" => %{"type" => "true_node", "line" => n["line"]},
      "statements" => run(body) || %{"type" => "statements_node", "body" => [], "line" => n["line"]}}
  end

  # `xs.each_with_object(memo) { |x, acc| body }` -> `xs.reduce(memo) { |acc, x| body; acc }`:
  # with value semantics the memo is threaded through the block instead of shared.
  # A bare `next` in the body skips the element, so it becomes `next acc`.
  def run(%{"type" => "call_node", "name" => "each_with_object", "receiver" => recv,
            "arguments" => %{"arguments" => [_memo]} = args,
            "block" => %{"type" => "block_node", "parameters" => %{"parameters" => %{"requireds" => [x, %{"type" => "required_parameter_node", "name" => acc} = accp]} = pn} = bp} = blk} = n)
      when recv != nil do
    if pn["optionals"] in [nil, []] and pn["rest"] == nil and pn["posts"] in [nil, []] do
      l = n["line"]
      acc_read = memo_parts(blk["body"], acc, %{"type" => "local_variable_read_node", "name" => acc, "line" => l}, l)
      body = next_with(blk["body"], acc_read)
      body_stmts = case body do
        nil -> []
        %{"type" => "statements_node", "body" => b} -> b
        other -> [other]
      end

      blk = %{blk | "parameters" => %{bp | "parameters" => %{pn | "requireds" => [accp, x]}},
                    "body" => %{"type" => "statements_node", "line" => l, "body" => body_stmts ++ [acc_read]}}

      run(%{n | "name" => "reduce", "arguments" => args, "block" => blk})
    else
      Map.new(n, fn {k, v} -> {k, run(v)} end)
    end
  end

  # `xs.each_with_object(memo).with_index { |(x, acc), i| }` (Rails' grouped
  # calculations) -> `xs.each_with_index.each_with_object(memo) { |(x, i), acc| }`
  # (the parser made `(x, acc)` a parameter of its own, `x, acc = pair` first in the block)
  def run(%{"type" => "call_node", "name" => wi,
            "receiver" => %{"type" => "call_node", "name" => ewo, "receiver" => recv, "block" => nil, "arguments" => %{"arguments" => [_memo]}} = each,
            "block" => %{"type" => "block_node",
                         "parameters" => %{"parameters" => %{"requireds" => [%{"name" => pair} = pairp, %{"name" => i} = ip]} = pn} = bp,
                         "body" => %{"body" => [%{"type" => "multi_write_node", "lefts" => [x, %{"type" => "local_variable_target_node", "name" => acc} = target],
                                                  "rest" => nil, "value" => %{"name" => pair}} = split | stmts]} = body} = blk} = n)
      when wi in ["with_index", "each_with_index"] and ewo in ["each_with_object", "with_object"] and recv != nil do
    l = n["line"]
    call = fn r, name, args -> %{"type" => "call_node", "name" => name, "receiver" => r, "arguments" => args, "block" => nil, "line" => l} end
    indexed = if n["arguments"] == nil, do: call.(recv, "each_with_index", nil), else: recv |> call.("each", nil) |> call.("with_index", n["arguments"]) |> call.("to_a", nil)
    split = %{split | "lefts" => [x, %{target | "name" => i}]}
    pn = Map.merge(pn, %{"requireds" => [pairp, %{ip | "name" => acc}], "__destructure" => [split]})
    blk = %{blk | "parameters" => %{bp | "parameters" => pn}, "body" => %{body | "body" => [split | stmts]}}
    run(%{each | "name" => "each_with_object", "receiver" => indexed, "block" => blk})
  end

  # `xs.each_slice(2) { |a, b| ... }` -> `xs.each_slice(2).to_a.each { |a, b| ... }`
  # (and each_cons, each_entry): `each` compiles to a loop that can rebind outer
  # variables the block mutates.
  def run(%{"type" => "call_node", "name" => n, "receiver" => recv, "block" => %{"type" => "block_node"} = blk} = c)
      when n in ["each_slice", "each_cons", "each_entry"] and recv != nil do
    line = c["line"]
    enum = %{c | "block" => nil, "receiver" => run(recv)}
    arr = %{"type" => "call_node", "name" => "to_a", "receiver" => enum, "arguments" => nil, "block" => nil, "line" => line}
    %{"type" => "call_node", "name" => "each", "receiver" => arr, "arguments" => nil, "block" => run(blk), "line" => line}
  end

  # `h[a][b] ||= v` -> `h[a][b] || (h[a][b] = v)` (and &&=, op=) when the
  # receiver is itself an index: the assignment then goes through the index
  # chain, which rebinds h (keys must be side-effect free: they're read twice)
  # The same for a bare reader (`options[k] ||= v`), and for `x[k] &&= v`.
  def run(%{"type" => t, "receiver" => %{"type" => rt} = r} = n)
      when (t in ["index_or_write_node", "index_and_write_node", "index_operator_write_node"] and rt == "call_node" and
              (:erlang.map_get("name", r) == "[]" or
                 (:erlang.map_get("receiver", r) == nil and :erlang.map_get("arguments", r) == nil and :erlang.map_get("block", r) == nil))) or
             (t == "index_and_write_node" and rt in ["local_variable_read_node", "instance_variable_read_node"]) do
    args = (n["arguments"] && n["arguments"]["arguments"]) || []

    bare? = rt == "call_node" and r["name"] != "[]"
    plain_args? = Enum.all?(args, &(&1["type"] not in ["splat_node", "keyword_hash_node", "block_argument_node"]))

    if plain_args? and not Enum.all?(args, &pure?/1) and (bare? or pure?(r)) do
      # the key is worked out once: `options[node.name.to_sym] ||= v`
      l = n["line"]

      {writes, reads} =
        args
        |> Enum.map(fn a ->
          if pure?(a) do
            {nil, a}
          else
            t = "__key_#{RuBEAM.Fresh.id(l)}"
            {%{"type" => "local_variable_write_node", "name" => t, "value" => a, "line" => l}, %{"type" => "local_variable_read_node", "name" => t, "line" => l}}
          end
        end)
        |> Enum.unzip()

      body = Enum.reject(writes, &is_nil/1) ++ [put_in(n, ["arguments", "arguments"], reads)]
      run(%{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "body" => body, "line" => l}})
    else
    if Enum.all?(if(bare?, do: args, else: [r | args]), &pure?/1) do
      l = n["line"]
      read = %{"type" => "call_node", "name" => "[]", "receiver" => r, "block" => nil, "line" => l,
               "arguments" => %{"type" => "arguments_node", "arguments" => args, "line" => l}}
      set = fn v -> %{"type" => "call_node", "name" => "[]=", "receiver" => r, "block" => nil, "line" => l,
                      "arguments" => %{"type" => "arguments_node", "arguments" => args ++ [v], "line" => l}} end

      case t do
        "index_or_write_node" -> %{"type" => "or_node", "line" => l, "left" => read, "right" => Map.put(set.(n["value"]), "__memo_in", true)}
        "index_and_write_node" -> %{"type" => "and_node", "line" => l, "left" => read, "right" => set.(n["value"])}
        _ ->
          op = n["binary_operator"] || String.trim_trailing(n["operator"] || "", "=")
          set.(%{"type" => "call_node", "name" => op, "receiver" => read, "block" => nil, "line" => l,
                 "arguments" => %{"type" => "arguments_node", "arguments" => [n["value"]], "line" => l}})
      end
      |> run()
    else
      Map.new(n, fn {k, v} -> {k, run(v)} end)
    end
    end
  end

  # `request.env[k] ||= v`, through a reader of a reader of self
  def run(%{"type" => t, "receiver" => %{"type" => "call_node", "name" => m, "arguments" => nil, "block" => nil, "receiver" => %{"type" => "call_node", "receiver" => nil, "arguments" => nil, "block" => nil}} = r} = n)
      when t in ["index_or_write_node", "index_and_write_node", "index_operator_write_node"] and m not in ~w(pop shift next succ) do
    args = (n["arguments"] && n["arguments"]["arguments"]) || []

    if Enum.all?(args, &pure?/1) do
      l = n["line"]
      index = fn name, args -> %{"type" => "call_node", "name" => name, "receiver" => r, "block" => nil, "line" => l, "arguments" => %{"type" => "arguments_node", "arguments" => args, "line" => l}} end
      read = index.("[]", args)
      set = fn v -> index.("[]=", args ++ [v]) end

      case t do
        "index_or_write_node" -> %{"type" => "or_node", "line" => l, "left" => read, "right" => set.(n["value"])}
        "index_and_write_node" -> %{"type" => "and_node", "line" => l, "left" => read, "right" => set.(n["value"])}
        _ ->
          op = n["binary_operator"] || String.trim_trailing(n["operator"] || "", "=")
          set.(%{"type" => "call_node", "name" => op, "receiver" => read, "block" => nil, "line" => l, "arguments" => %{"type" => "arguments_node", "arguments" => [n["value"]], "line" => l}})
      end
      |> run()
    else
      Map.new(n, fn {k, v} -> {k, run(v)} end)
    end
  end

  # `(@cache ||= {})[k] = v`, `(@list ||= []) << x`: the receiver is the
  # variable just written, so the call goes through the variable (which a
  # mutation then rebinds): `(@cache ||= {}; @cache[k] = v)`
  def run(%{"type" => t, "receiver" => %{"type" => "parentheses_node", "body" => %{"body" => [%{"type" => wt, "name" => var} = w]}}} = n)
      when t in ["call_node", "index_or_write_node", "index_and_write_node", "index_operator_write_node"] and
             wt in ["instance_variable_or_write_node", "local_variable_or_write_node", "instance_variable_write_node", "local_variable_write_node"] do
    l = n["line"]
    read_t = if String.starts_with?(wt, "instance"), do: "instance_variable_read_node", else: "local_variable_read_node"
    read = %{"type" => read_t, "name" => var, "line" => l}
    read = if read_t == "local_variable_read_node", do: Map.put(read, "depth", w["depth"] || 0), else: read

    run(%{"type" => "parentheses_node", "line" => l,
          "body" => %{"type" => "statements_node", "line" => l, "body" => [w, %{n | "receiver" => read}]}})
  end

  # a bare `public_send(:name=, v)` is a call on self that may update it: with
  # the receiver explicit it takes the mutating path (self rebound)
  def run(%{"type" => "call_node", "receiver" => nil, "name" => n, "arguments" => %{"arguments" => [_ | _]}} = c)
      when n in ["send", "public_send", "__send__"] do
    run(%{c | "receiver" => %{"type" => "self_node", "line" => c["line"]}})
  end

  # `require_relative "adapters/#{name}"` in a method, which the loader couldn't
  # follow: relative to this file, which the runtime doesn't know
  def run(%{"type" => "call_node", "receiver" => nil, "name" => "require_relative", "arguments" => %{"arguments" => [name]} = args} = c) do
    c =
      case RuBEAM.Loader.decode_line(c["line"]) do
        {file, _} when is_binary(file) ->
          dir = %{"type" => "string_node", "unescaped" => file |> Path.expand() |> Path.dirname(), "line" => c["line"]}
          %{c | "arguments" => %{args | "arguments" => [name, dir]}}

        _ ->
          c
      end

    Map.new(c, fn {k, v} -> {k, run(v)} end)
  end

  # `def attribute(name, default: (no_default = true))`: a default that
  # assigns other locals. The parameter defaults to a sentinel and the body
  # starts by evaluating the default when it was used, so those locals are in
  # the method's scope (nil when the argument was given)
  def run(%{"type" => "def_node", "parameters" => %{} = ps} = d)
      when is_map_key(ps, "optionals") and not is_map_key(d, "__defaults_hoisted") do
    l = d["line"]
    opts = ps["optionals"] || []
    kws = ps["keywords"] || []

    writes = fn v -> local_writes(v, []) end
    hoist? = Enum.any?(opts ++ kws, fn p -> p["value"] != nil and writes.(p["value"]) != [] end)

    if hoist? do
      sentinel = %{"type" => "call_node", "name" => "__rubeam_undef", "receiver" => nil, "arguments" => nil, "block" => nil, "line" => l}

      {params, pre} =
        Enum.map_reduce(opts ++ kws, [], fn p, pre ->
          if p["value"] != nil and writes.(p["value"]) != [] do
            n = p["name"]
            rd = %{"type" => "local_variable_read_node", "name" => n, "line" => l}
            test = %{"type" => "call_node", "name" => "__rubeam_undef?", "receiver" => nil, "line" => l, "block" => nil,
                     "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [rd]}}
            nils = for w <- writes.(p["value"]), do: %{"type" => "local_variable_write_node", "name" => w, "line" => l, "value" => %{"type" => "nil_node", "line" => l}}
            assign = %{"type" => "if_node", "line" => l, "predicate" => test, "subsequent" => nil,
                       "statements" => %{"type" => "statements_node", "line" => l,
                                         "body" => [%{"type" => "local_variable_write_node", "name" => n, "line" => l, "value" => p["value"]}]}}
            {%{p | "value" => sentinel}, pre ++ nils ++ [assign]}
          else
            {p, pre}
          end
        end)

      {opts2, kws2} = Enum.split(params, length(opts))
      body = %{"type" => "statements_node", "line" => l, "body" => pre ++ ((d["body"] && d["body"]["body"]) || [])}
      run(Map.put(%{d | "parameters" => %{ps | "optionals" => opts2, "keywords" => kws2}, "body" => body}, "__defaults_hoisted", true))
    else
      run(Map.put(d, "__defaults_hoisted", true))
    end
  end

  # `def m(a, *r, x)`: parameters after the splat come off its end
  def run(%{"type" => "def_node", "parameters" => %{"posts" => [_ | _] = posts} = ps} = d) do
    l = d["line"]
    rest = ps["rest"]
    rname = (rest && rest["name"]) || "__rest_#{RuBEAM.Fresh.id(l)}"
    rd = %{"type" => "local_variable_read_node", "name" => rname, "line" => l}

    pops =
      posts
      |> Enum.reverse()
      |> Enum.map(fn %{"name" => n} ->
        %{"type" => "local_variable_write_node", "name" => n, "line" => l,
          "value" => %{"type" => "call_node", "name" => "pop", "receiver" => rd, "arguments" => nil, "block" => nil, "line" => l}}
      end)

    # (the names, for a bare `super` passing them all on)
    rest = %{"type" => "rest_parameter_node", "name" => rname, "line" => l, "__posts" => Enum.map(posts, & &1["name"])}
    body = %{"type" => "statements_node", "line" => l, "body" => pops ++ ((d["body"] && d["body"]["body"]) || [])}
    run(%{d | "parameters" => %{ps | "posts" => [], "rest" => rest} |> Map.put("__posts", Enum.map(ps["posts"], & &1["name"])), "body" => body})
  end

  # `each { |a, *r, x| … }`: `*r, x = r` at the top of the block (Ruby fills
  # both the same way). A block with only a splat gets a lone Array whole, so
  # with nothing before the splat it's spread here. Not for blocks that check
  # how many arguments they get, nor with defaults, which such a block fills last.
  def run(%{"type" => t, "block" => %{"type" => "block_node", "parameters" => %{"parameters" => %{"posts" => [_ | _] = posts, "optionals" => []} = ps} = bp} = blk} = c)
      when t in ["call_node", "super_node", "forwarding_super_node"] and
             not (t == "call_node" and :erlang.map_get("name", c) in ["lambda", "define_method", "define_singleton_method"]) do
    l = blk["line"]
    rname = (ps["rest"] && ps["rest"]["name"]) || "__rest_#{RuBEAM.Fresh.id(l)}"
    rd = %{"type" => "local_variable_read_node", "name" => rname, "line" => l}
    target = &%{"type" => "local_variable_target_node", "name" => &1, "line" => l}
    call = fn recv, name, args ->
      %{"type" => "call_node", "name" => name, "receiver" => recv, "block" => nil, "line" => l,
        "arguments" => args && %{"type" => "arguments_node", "line" => l, "arguments" => args}}
    end
    int = &%{"type" => "integer_node", "value" => &1, "line" => l}

    spread =
      if ps["requireds"] == [] do
        lone = %{"type" => "and_node", "line" => l,
                 "left" => call.(call.(rd, "size", nil), "==", [int.(1)]),
                 "right" => call.(call.(rd, "first", nil), "is_a?", [%{"type" => "constant_read_node", "name" => "Array", "line" => l}])}

        [%{"type" => "if_node", "line" => l, "predicate" => lone, "subsequent" => nil,
           "statements" => %{"type" => "statements_node", "line" => l,
                             "body" => [%{"type" => "local_variable_write_node", "name" => rname, "line" => l, "value" => call.(rd, "first", nil)}]}}]
      else
        []
      end

    take = %{"type" => "multi_write_node", "line" => l, "lefts" => Enum.map(posts, &target.(&1["name"])), "rights" => [], "value" => rd,
             "rest" => %{"type" => "splat_node", "line" => l, "expression" => target.(rname)}, "after_rest" => length(posts)}

    rest = %{"type" => "rest_parameter_node", "name" => rname, "line" => l}
    body = %{"type" => "statements_node", "line" => l, "body" => spread ++ [take | (blk["body"] && blk["body"]["body"]) || []]}
    run(%{c | "block" => %{blk | "parameters" => %{bp | "parameters" => %{ps | "posts" => [], "rest" => rest}}, "body" => body}})
  end

  # `::Kernel::raise …`, `Kernel.block_given?` (BasicObject classes like
  # Builder's): the plain Kernel call, so block_given? sees the method's block
  def run(%{"type" => "call_node", "name" => n, "receiver" => %{"type" => t, "name" => "Kernel"} = r} = c)
      when n in ~w(raise fail warn system exit abort at_exit srand block_given? loop lambda proc format sprintf puts print p pp catch throw sleep rand Integer Float String Array Hash Rational) and
             (t == "constant_read_node" or (t == "constant_path_node" and :erlang.map_get("parent", r) == nil)),
      do: run(%{c | "receiver" => nil})

  # ActiveSupport's `x.try { upcase }`: a block without parameters runs with
  # self = x (try checks block.arity, which compiled blocks don't keep)
  def run(%{"type" => "call_node", "name" => n, "receiver" => r, "arguments" => nil,
            "block" => %{"type" => "block_node", "parameters" => nil, "body" => body} = blk} = c)
      when n in ["try", "try!"] and r != nil do
    l = c["line"]
    rd = %{"type" => "local_variable_read_node", "name" => "__try_self", "line" => l, "depth" => 0}

    inner = %{"type" => "call_node", "name" => "instance_eval", "receiver" => rd, "arguments" => nil, "line" => l,
              "block" => %{"type" => "block_node", "parameters" => nil, "body" => body, "line" => l}}

    params = %{"type" => "block_parameters_node", "line" => l,
               "parameters" => %{"type" => "parameters_node", "line" => l, "requireds" => [%{"type" => "required_parameter_node", "name" => "__try_self", "line" => l}],
                                 "optionals" => [], "rest" => nil, "posts" => [], "keywords" => [], "keyword_rest" => nil, "block" => nil}}

    run(%{c | "block" => %{blk | "parameters" => params, "body" => %{"type" => "statements_node", "line" => l, "body" => [inner]}}})
  end

  # `Proc.new { … }` is `proc { … }`
  def run(%{"type" => "call_node", "name" => "new", "receiver" => %{"type" => "constant_read_node", "name" => "Proc"},
            "arguments" => nil, "block" => %{"type" => "block_node"}} = c),
      do: run(%{c | "name" => "proc", "receiver" => nil})

  # `s.each_byte { … }` -> `s.bytes.each { … }` (and each_char): the loop form
  # rebinds outer variables the block updates (`r |= v ^ l[i += 1]`)
  def run(%{"type" => "call_node", "name" => n, "receiver" => recv, "arguments" => nil, "block" => %{"type" => "block_node"} = blk} = c)
      when n in ["each_byte", "each_char", "each_codepoint", "each_grapheme_cluster"] and recv != nil do
    line = c["line"]
    list = %{"each_byte" => "bytes", "each_char" => "chars", "each_codepoint" => "codepoints", "each_grapheme_cluster" => "grapheme_clusters"}[n]
    arr = %{"type" => "call_node", "name" => list, "receiver" => run(recv), "arguments" => nil, "block" => nil, "line" => line}
    %{"type" => "call_node", "name" => "each", "receiver" => arr, "arguments" => nil, "block" => run(blk), "line" => line}
  end

  # `values.tap(&:uniq!)` (Rails::Paths) -> `values.then { |t| t.uniq!; t }`, as below
  def run(%{"type" => "call_node", "name" => "tap", "receiver" => recv, "arguments" => nil,
            "block" => %{"type" => "block_argument_node", "expression" => %{"type" => "symbol_node", "unescaped" => m}}} = c)
      when recv != nil and is_binary(m) do
    l = c["line"]
    t = "__tap_#{RuBEAM.Fresh.id(l)}"
    read = %{"type" => "local_variable_read_node", "name" => t, "line" => l}
    call = %{"type" => "call_node", "name" => m, "receiver" => read, "arguments" => nil, "block" => nil, "line" => l}
    params = %{"type" => "block_parameters_node", "line" => l,
               "parameters" => %{"type" => "parameters_node", "line" => l, "requireds" => [%{"type" => "required_parameter_node", "name" => t, "line" => l}],
                                 "optionals" => [], "rest" => nil, "posts" => [], "keywords" => [], "keyword_rest" => nil, "block" => nil}}
    blk = %{"type" => "block_node", "line" => l, "parameters" => params, "body" => %{"type" => "statements_node", "body" => [call, read], "line" => l}}
    run(%{c | "name" => "then", "block" => blk})
  end

  # `obj.tap { |o| o.name = n }` -> `obj.then { |o| o.name = n; o }`: with value
  # semantics the block's own `o` (as it ends) is the result
  def run(%{"type" => "call_node", "name" => "tap", "receiver" => recv, "arguments" => nil,
            "block" => %{"type" => "block_node", "parameters" => %{"parameters" => %{"requireds" => [%{"name" => o}], "optionals" => [], "rest" => nil, "posts" => []}} = bp} = blk} = c)
      when recv != nil do
    body = (blk["body"] && blk["body"]["body"]) || []

    body = tapped(body, [o], c["line"], &hd/1)
    run(%{c | "name" => "then", "block" => %{blk | "parameters" => bp, "body" => %{"type" => "statements_node", "body" => body, "line" => c["line"]}}})
  end

  # `app.call(env).tap { |status, headers, body| headers["x"] = 1 }`, as Rack's middleware has it: the parameters are the
  # elements of the array, and what the block leaves in them goes back there. (One that it assigns is another object
  # from then on)
  def run(%{"type" => "call_node", "name" => "tap", "receiver" => recv, "arguments" => nil, "line" => l,
            "block" => %{"type" => "block_node",
                         "parameters" => %{"parameters" => %{"requireds" => [_, _ | _] = reqs, "optionals" => [], "rest" => nil, "posts" => [], "keywords" => []} = ps}} = blk} = c)
      when recv != nil and not is_map_key(ps, "__destructure") do
    body = (blk["body"] && blk["body"]["body"]) || []

    held = "__tap_#{RuBEAM.Fresh.id(l)}"
    read = %{"type" => "local_variable_read_node", "name" => held, "line" => l}
    call = fn name, args -> %{"type" => "call_node", "name" => name, "receiver" => nil, "block" => nil, "line" => l,
                              "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => args}} end
    body = tapped(body, Enum.map(reqs, & &1["name"]), l, &%{"type" => "array_node", "line" => l, "elements" => &1})
    blk = %{blk | "body" => %{"type" => "statements_node", "body" => body, "line" => l}}
    sym = &%{"type" => "symbol_node", "unescaped" => &1, "value" => &1, "line" => l}

    run(%{"type" => "parentheses_node", "line" => l,
          "body" => %{"type" => "statements_node", "line" => l,
                      "body" => [%{"type" => "local_variable_write_node", "name" => held, "value" => recv, "line" => l},
                                 call.("__native__", [sym.("Tap"), sym.("back"), read, %{c | "receiver" => read, "name" => "then", "block" => blk}])]}})
  end

  # `@x &&= v` -> `@x = (@x && v)` (rewriting a falsy value with itself is
  # invisible with value semantics); the same for locals
  def run(%{"type" => t, "name" => name, "value" => v} = n) when t in ["instance_variable_and_write_node", "local_variable_and_write_node"] do
    {read, write} =
      if t == "instance_variable_and_write_node",
        do: {"instance_variable_read_node", "instance_variable_write_node"},
        else: {"local_variable_read_node", "local_variable_write_node"}

    line = n["line"]
    value = %{"type" => "and_node", "left" => %{"type" => read, "name" => name, "line" => line}, "right" => run(v), "line" => line}
    %{"type" => write, "name" => name, "value" => value, "line" => line}
  end

  # `status, headers, body = response = app.call(env)`: in Ruby the locals and
  # the array's elements are the same objects, so `headers[k] = v` shows up in
  # `response`. With values, later reads of `response` become
  # `[status, headers, body]` and `response[i] = x` assigns the i-th local.
  def run(%{"type" => "statements_node", "body" => body} = n) when is_list(body),
    do: %{n | "body" => body |> Enum.flat_map(&splice_sclass/1) |> RuBEAM.Ruby2Keywords.statements() |> Enum.map(&run/1) |> alias_destructured()}

  # `x.singleton_class.define_method(:m) { … }`: a class and its singleton
  # class are the same value here
  def run(%{"type" => "call_node", "name" => m, "receiver" => %{"type" => "call_node", "name" => "singleton_class", "arguments" => nil, "block" => nil} = sc} = c)
      when m in ["define_method", "redefine_method"] do
    run(%{c | "name" => "define_singleton_method", "receiver" => sc["receiver"] || %{"type" => "self_node", "line" => c["line"]}})
  end

  # `walk = ->(t) { … walk.call(x) … }`: a block captures values, and walk has
  # none yet when the lambda is made. It's made by a function given itself:
  #     walk = (mk = ->(mk2) { ->(t) { me = mk2.call(mk2); … me.call(x) … } }; mk.call(mk))
  # `a = x.y = v`, `@root = paths.path = v`: see setter_value
  def run(%{"type" => "local_variable_write_node", "value" => %{"type" => t} = v} = w) when t in @holds_setter and not is_map_key(w, "__set"),
    do: run(%{w | "value" => setter_value(v)} |> Map.put("__set", true))

  def run(%{"type" => t, "value" => %{"type" => vt} = v} = w)
      when vt in @holds_setter and t in ~w(instance_variable_write_node class_variable_write_node constant_write_node constant_path_write_node) and not is_map_key(w, "__set"),
      do: run(%{w | "value" => setter_value(v)} |> Map.put("__set", true))

  def run(%{"type" => "local_variable_write_node", "name" => x, "value" => v} = w) do
    v = with %{} = blk <- lambda_block(v), true <- reads?(blk["body"], x), false <- changed_local?(blk["body"], x) do
      l = w["line"]
      u = RuBEAM.Fresh.id(l)
      {mk, mk2, me} = {"__mk#{u}", "__mkk#{u}", "__me#{u}"}
      rd = &%{"type" => "local_variable_read_node", "name" => &1, "line" => l}
      wr = &%{"type" => "local_variable_write_node", "name" => &1, "value" => &2, "line" => l}
      stmts = &%{"type" => "statements_node", "line" => l, "body" => &1}
      call = &%{"type" => "call_node", "receiver" => rd.(&1), "name" => "call", "block" => nil, "line" => l, "arguments" => %{"type" => "arguments_node", "arguments" => [rd.(&1)], "line" => l}}
      body = stmts.([wr.(me, call.(mk2)) | List.wrap(rename_local(blk["body"], x, me)["body"])])
      inner = if v["type"] == "lambda_node", do: %{v | "body" => body}, else: put_in(v, ["block", "body"], body)

      ps = %{"type" => "parameters_node", "line" => l, "requireds" => [%{"type" => "required_parameter_node", "name" => mk2, "line" => l}],
             "optionals" => [], "posts" => [], "keywords" => [], "rest" => nil, "keyword_rest" => nil, "block" => nil}
      maker = %{"type" => "lambda_node", "line" => l, "body" => stmts.([inner]), "parameters" => %{"type" => "block_parameters_node", "line" => l, "parameters" => ps}}
      %{"type" => "parentheses_node", "line" => l, "body" => stmts.([wr.(mk, maker), call.(mk)])}
    else
      _ -> v
    end

    %{w | "value" => run(v)}
  end

  # `a || self.b = 1`, wherever it stands
  def run(%{"type" => t, "right" => r} = n) when t in ["or_node", "and_node"] and not is_map_key(n, "__set"),
    do: run(%{n | "right" => setter_value(r)} |> Map.put("__set", true))

  # `p(x.y = 5)`: an argument's value too (see setter_value)
  def run(%{"type" => "call_node", "arguments" => %{"arguments" => [_ | _] = as} = args} = c) when not is_map_key(c, "__set") do
    as2 = Enum.map(as, &setter_value/1)
    c = Map.put(c, "__set", true)
    run(if(as2 == as, do: c, else: %{c | "arguments" => %{args | "arguments" => as2}}))
  end

  def run(%{"type" => _} = n), do: Map.new(n, fn {k, v} -> {k, run(v)} end)

  def run(list) when is_list(list), do: Enum.map(list, &run/1)
  def run(other), do: other

  # a `break` or `next` of this loop's own (not of a loop or a block in it)
  defp jumps?(%{"type" => t}) when t in ["break_node", "next_node"], do: true
  defp jumps?(%{"type" => t}) when t in ["while_node", "until_node", "for_node", "block_node", "lambda_node", "def_node", "class_node", "module_node"], do: false
  defp jumps?(%{} = n), do: n |> Map.values() |> Enum.any?(&jumps?/1)
  defp jumps?(l) when is_list(l), do: Enum.any?(l, &jumps?/1)
  defp jumps?(_), do: false

  defp at_line(%{} = n, l), do: Map.new(n, fn {"line", _} -> {"line", l}; {k, v} -> {k, at_line(v, l)} end)
  defp at_line(xs, l) when is_list(xs), do: Enum.map(xs, &at_line(&1, l))
  defp at_line(x, _), do: x

  defp index_root?(%{"type" => t}) when t in ["local_variable_read_node", "instance_variable_read_node", "constant_read_node", "constant_path_node"], do: true
  defp index_root?(%{"type" => "call_node", "name" => "current", "arguments" => nil, "receiver" => %{"type" => "constant_read_node", "name" => "Thread"}}), do: true
  defp index_root?(_), do: false

  # (`M[:a]` of `(M[:a][k] ||= []) << x`)
  defp indexed?(%{"type" => "call_node", "name" => "[]", "receiver" => r, "arguments" => %{"arguments" => [k]}}), do: RuBEAM.Mutation.plain_key?(k) and indexed?(r)
  # (a reader's: `(counts[k] ||= []) << x`, `self.counts`, `box.counts`)
  defp indexed?(%{"type" => "call_node", "name" => n, "receiver" => r, "arguments" => nil, "block" => nil}) when r == nil or :erlang.map_get("type", r) in ["self_node", "local_variable_read_node", "instance_variable_read_node"],
    do: n =~ ~r/\A[a-z_]\w*\z/ and n not in ~w(pop shift next succ dup clone new)

  defp indexed?(r), do: index_root?(r)

  # `class << self` holding only defs and attr_* (`Class.new(Base) { class << self;
  # attr_accessor :name; end }`): `def self.…` methods
  # (spliced into the enclosing statements)
  # (`mod.class_eval "class << self;" + code + "\nend"`)
  defp singleton_code(%{"arguments" => %{"arguments" => [code | at]} = args, "line" => l} = n, on) do
    str = &%{"type" => "string_node", "unescaped" => &1, "line" => l}
    plus = &%{"type" => "call_node", "name" => "+", "receiver" => &1, "arguments" => %{"type" => "arguments_node", "arguments" => [&2], "line" => l}, "block" => nil, "line" => l}
    %{n | "name" => "class_eval", "receiver" => on, "arguments" => %{args | "arguments" => ["class << self;" |> str.() |> plus.(code) |> plus.(str.("\nend")) | at]}}
  end

  defp singleton_defs(%{"type" => t} = n, _) when t in ["class_node", "module_node", "singleton_class_node", "def_node"], do: n

  defp singleton_defs(%{"type" => "call_node", "receiver" => nil, "name" => m} = n, on) when m in ["define_method", "redefine_method"],
    do: %{n | "name" => "define_singleton_method", "receiver" => on}

  defp singleton_defs(%{"type" => "call_node", "receiver" => nil, "name" => m, "block" => nil, "arguments" => %{"arguments" => [_ | _]}} = n, on) when m in ["class_eval", "module_eval"],
    do: singleton_code(n, on)

  defp singleton_defs(%{} = n, on), do: Map.new(n, fn {k, v} -> {k, singleton_defs(v, on)} end)
  defp singleton_defs(l, on) when is_list(l), do: Enum.map(l, &singleton_defs(&1, on))
  defp singleton_defs(x, _), do: x

  defp splice_sclass(%{"type" => "singleton_class_node", "expression" => %{"type" => "self_node"}} = n) do
    case simple_sclass_defs(n) do
      nil -> [n]
      defs -> defs
    end
  end

  defp splice_sclass(st), do: [st]

  defp simple_sclass_defs(%{"body" => %{"type" => "statements_node", "body" => stmts}} = n) when is_list(stmts) do
    simple? =
      Enum.all?(stmts, fn
        %{"type" => "def_node", "receiver" => nil} -> true
        %{"type" => "call_node", "receiver" => nil, "name" => a, "arguments" => %{"arguments" => args}} when a in ~w(attr_accessor attr_reader attr_writer) ->
          Enum.all?(args, &(&1["type"] == "symbol_node"))
        _ -> false
      end)

    if simple? and stmts != [] do
      l = n["line"]
      me = %{"type" => "self_node", "line" => l}

      defs =
        Enum.flat_map(stmts, fn
          %{"type" => "def_node"} = d ->
            [%{d | "receiver" => me}]

          %{"name" => a, "arguments" => %{"arguments" => args}} ->
            Enum.flat_map(args, fn sym ->
              name = sym["unescaped"] || sym["value"]
              iv = %{"type" => "instance_variable_read_node", "name" => "@" <> name, "line" => l}

              reader = %{"type" => "def_node", "name" => name, "receiver" => me, "parameters" => nil, "line" => l,
                         "body" => %{"type" => "statements_node", "body" => [iv], "line" => l}}

              writer = %{"type" => "def_node", "name" => name <> "=", "receiver" => me, "line" => l,
                         "parameters" => %{"type" => "parameters_node", "line" => l, "requireds" => [%{"type" => "required_parameter_node", "name" => "value", "line" => l}],
                                           "optionals" => [], "rest" => nil, "posts" => [], "keywords" => [], "keyword_rest" => nil, "block" => nil},
                         "body" => %{"type" => "statements_node", "line" => l,
                                     "body" => [%{"type" => "instance_variable_write_node", "name" => "@" <> name, "line" => l,
                                                  "value" => %{"type" => "local_variable_read_node", "name" => "value", "line" => l}}]}}

              case a do
                "attr_reader" -> [reader]
                "attr_writer" -> [writer]
                _ -> [reader, writer]
              end
            end)
        end)

      defs
    end
  end

  defp simple_sclass_defs(_), do: nil

  # `x.y = v` is v, whatever `y=` returns (Rails::Paths::Root#path= returns
  # its paths hash). Where the value is used, `(t = v; x.y = t; t)`; a setter
  # standing as a statement stays as it was, for the lowerings that match it.
  defp setter_value(%{"type" => "call_node", "name" => name, "receiver" => r, "block" => nil,
                      "arguments" => %{"arguments" => [arg]} = args} = c)
       when r != nil and is_map(arg) do
    if Regex.match?(~r/\A[a-z_][A-Za-z0-9_]*=\z/, name) and arg["type"] not in ["splat_node", "keyword_hash_node", "block_argument_node"] do
      l = c["line"]

      if pure?(arg) do
        %{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => [c, arg]}}
      else
        t = "__set_#{RuBEAM.Fresh.id(l)}"
        read = %{"type" => "local_variable_read_node", "name" => t, "line" => l}
        assign = %{"type" => "local_variable_write_node", "name" => t, "value" => arg, "line" => l, "__set" => true}
        call = %{c | "arguments" => %{args | "arguments" => [read]}}
        %{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => [assign, call, read]}}
      end
    else
      c
    end
  end

  # the value of these is that of an expression in them
  # (`Fiber[:config] || self.config = Config.new`)
  defp setter_value(%{"type" => t, "right" => r} = n) when t in ["or_node", "and_node"], do: %{n | "right" => setter_value(r)}
  defp setter_value(%{"type" => "parentheses_node", "body" => %{} = b} = n), do: %{n | "body" => setter_tail(b)}
  defp setter_value(%{"type" => "else_node", "statements" => %{} = b} = n), do: %{n | "statements" => setter_tail(b)}

  defp setter_value(%{"type" => t, "statements" => b} = n) when t in ["if_node", "unless_node"] do
    n = %{n | "statements" => setter_tail(b)}
    Enum.reduce(["subsequent", "else_clause"], n, fn k, n -> if is_map(n[k]), do: %{n | k => setter_value(n[k])}, else: n end)
  end

  defp setter_value(n), do: n

  # a method's value is its last expression's
  defp setter_tail(%{"type" => "statements_node", "body" => [_ | _] = b} = s),
    do: %{s | "body" => List.update_at(b, -1, &setter_value/1)}

  defp setter_tail(other), do: setter_value(other)

  # (in a class's own body the block's statements are the body's)
  defp own_body(%{"type" => "call_node", "name" => n, "receiver" => r, "arguments" => nil,
                  "block" => %{"type" => "block_node", "parameters" => nil, "body" => %{"type" => "statements_node", "body" => body}}})
       when n in ["module_eval", "class_eval"] and (r == nil or :erlang.map_get("type", r) == "self_node"),
       do: Enum.flat_map(body, &own_body/1)

  defp own_body(n), do: [own_consts(n)]

  defp own_consts(%{"type" => "call_node", "name" => "freeze", "arguments" => nil, "block" => nil, "receiver" => %{"type" => "call_node", "name" => "const_set"} = r} = c) do
    case own_consts(r) do
      %{"type" => "constant_write_node", "value" => v} = w -> %{w | "value" => %{c | "receiver" => v}}
      _ -> c
    end
  end

  defp own_consts(%{"type" => "call_node", "name" => "const_set", "receiver" => r, "block" => nil,
                    "arguments" => %{"arguments" => [%{"type" => k, "unescaped" => name}, v]}} = c)
       when k in ["symbol_node", "string_node"] and is_binary(name) and (r == nil or :erlang.map_get("type", r) == "self_node") and
              not (:erlang.map_get("type", v) == "call_node" and :erlang.map_get("name", v) == "new"),
       do: %{"type" => "constant_write_node", "name" => name, "value" => v, "line" => c["line"]}

  defp own_consts(other), do: other

  # a template's block ends in `@output_buffer.safe_append='\n'`: that text is
  # what `capture` gives when the block wrote only blanks
  defp chunk_tail(%{"type" => "statements_node", "body" => [_ | _] = b} = s) do
    case List.last(b) do
      %{"type" => "call_node", "name" => "safe_append="} -> setter_tail(s)
      # (as RuBEAM.Views writes it)
      %{"type" => "call_node", "name" => "__native__", "arguments" => %{"arguments" => [%{"unescaped" => "View"}, %{"unescaped" => "text"}, _, text]}} -> %{s | "body" => b ++ [text]}
      _ -> s
    end
  end

  defp chunk_tail(other), do: other

  # reading it twice is the same as once
  # The call, then the value: what it went over, or the call's own when `times`
  # was of something else than an Integer (a reader of the program's), or when the
  # `&blk` it passes on is nil
  defp over(how, call, over, l) do
    int? = %{"type" => "call_node", "name" => "is_a?", "receiver" => over, "block" => nil, "line" => l,
             "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [%{"type" => "constant_read_node", "name" => "Integer", "line" => l}]}}

    asks =
      if(how == "times" and over["type"] != "integer_node", do: [int?], else: []) ++
        case call["block"] do
          %{"type" => "block_argument_node", "expression" => %{"type" => "local_variable_read_node"} = blk} -> [blk]
          _ -> []
        end

    if asks == [] do
      [call, over]
    else
      v = "__value_#{RuBEAM.Fresh.id(l)}"
      stmts = &%{"type" => "statements_node", "line" => l, "body" => [&1]}
      test = Enum.reduce(asks, &%{"type" => "and_node", "left" => &2, "right" => &1, "line" => l})

      [%{"type" => "local_variable_write_node", "name" => v, "value" => call, "line" => l},
       %{"type" => "if_node", "predicate" => test, "statements" => stmts.(over), "line" => l,
         "subsequent" => %{"type" => "else_node", "line" => l, "statements" => stmts.(%{"type" => "local_variable_read_node", "name" => v, "line" => l})}}]
    end
  end

  # what a chain of enumerators goes over, how it was asked, and the chain as a
  # function of it; nil when it doesn't start with a method that returns its
  # receiver, given a block
  @each_like ~w(each_slice each_cons each_entry each_index each_with_index times upto downto step each_pair each_key each_value
                each_char each_line each_byte)
  defp iterated(%{"safe_navigation" => true}), do: nil

  defp iterated(%{"type" => "call_node", "name" => n, "receiver" => r} = c) do
    deeper = if n in ["with_index", "each_with_index", "each"], do: iterated(r)

    cond do
      deeper != nil -> put_elem(deeper, 2, &%{c | "receiver" => elem(deeper, 2).(&1)})
      n not in @each_like or (n in ["upto", "downto", "step"] and c["arguments"] == nil) -> nil
      r != nil -> {r, n, &%{c | "receiver" => &1}}
      String.starts_with?(n, "each_") -> {%{"type" => "self_node", "line" => c["line"]}, n, fn _ -> c end}
      true -> nil
    end
  end

  defp iterated(_), do: nil

  defp break?(%{"type" => "break_node"}), do: true
  defp break?(%{} = n), do: Enum.any?(Map.values(n), &break?/1)
  defp break?(l) when is_list(l), do: Enum.any?(l, &break?/1)
  defp break?(_), do: false

  defp pure?(%{"type" => t}) when t in ~w(local_variable_read_node instance_variable_read_node class_variable_read_node
                                          symbol_node string_node integer_node constant_read_node self_node nil_node true_node false_node), do: true
  defp pure?(%{"type" => "call_node", "name" => "[]", "receiver" => r} = c),
    do: pure?(r) and Enum.all?((c["arguments"] && c["arguments"]["arguments"]) || [], &pure?/1)
  defp pure?(_), do: false

  # a variable, or what readers and indexes lead to from one
  defp steady?(%{"type" => "call_node", "arguments" => nil, "block" => nil, "receiver" => %{} = r}), do: steady?(r)
  defp steady?(%{"type" => "call_node", "name" => "[]", "receiver" => %{} = r} = c),
    do: steady?(r) and Enum.all?((c["arguments"] && c["arguments"]["arguments"]) || [], &pure?/1)
  defp steady?(%{"type" => t}), do: t in ~w(local_variable_read_node instance_variable_read_node self_node)

  # the body of a `tap` block, giving what it leaves in its parameters. One that it assigns is another object from then
  # on: it's kept right before the statement that first does
  defp tapped(body, names, l, give) do
    read = &%{"type" => "local_variable_read_node", "name" => &1, "line" => l}
    all = RuBEAM.Mutation.reassigned(body)
    kept = for n <- names, MapSet.member?(all, n), into: %{}, do: {n, "__tap_#{RuBEAM.Fresh.id(l)}_#{n}"}
    left = fn waiting -> give.(for n <- names, do: read.(if(waiting[n], do: n, else: kept[n] || n))) end

    {body, waiting} =
      Enum.flat_map_reduce(body, kept, fn st, waiting ->
        now = Map.filter(waiting, fn {n, _} -> MapSet.member?(RuBEAM.Mutation.reassigned(st), n) end)
        waiting = Map.drop(waiting, Map.keys(now))
        keep = for {n, k} <- now, do: %{"type" => "local_variable_write_node", "name" => k, "value" => read.(n), "line" => l}
        {keep ++ [next_giving(st, left.(waiting))], waiting}
      end)

    body ++ [left.(waiting)]
  end

  # a block's `next`, with what the block gives at its end
  defp next_giving(%{"type" => "next_node", "line" => l} = n, left),
    do: %{n | "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [
          %{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => ((n["arguments"] || %{})["arguments"] || []) ++ [left]}}]}}

  defp next_giving(%{"type" => t} = n, _) when t in ["block_node", "lambda_node", "def_node", "while_node", "until_node", "for_node"], do: n
  defp next_giving(%{} = n, left) when not is_struct(n), do: Map.new(n, fn {k, v} -> {k, next_giving(v, left)} end)
  defp next_giving(l, left) when is_list(l), do: Enum.map(l, &next_giving(&1, left))
  defp next_giving(x, _), do: x

  defp accessor_names(%{"type" => "local_variable_write_node",
                        "value" => %{"type" => "call_node", "name" => m, "receiver" => %{"type" => "call_node", "name" => "singleton_class", "receiver" => nil},
                                     "arguments" => %{"arguments" => args}}}) when m in ["attr_accessor", "attr_reader", "attr_writer"] do
    if Enum.all?(args, &(&1["type"] == "symbol_node")) do
      for %{"unescaped" => a} <- args, n <- %{"attr_accessor" => [a, a <> "="], "attr_reader" => [a], "attr_writer" => [a <> "="]}[m], do: n
    end
  end

  defp accessor_names(_), do: nil

  # `settings = [:a, :b]; singleton_class.attr_accessor(*settings)`: a list of
  # names for macros, which nothing changes
  defp macro_list(%{"type" => "local_variable_write_node", "name" => name, "value" => %{"type" => "array_node", "elements" => els}} = w, body) do
    macro? = fn
      %{"type" => "call_node", "receiver" => %{"type" => "call_node", "name" => "singleton_class", "receiver" => nil}, "arguments" => %{"arguments" => args}} ->
        Enum.any?(args, &match?(%{"type" => "splat_node", "expression" => %{"type" => "local_variable_read_node", "name" => ^name}}, &1))
      _ -> false
    end

    if els != [] and Enum.all?(els, &(&1["type"] == "symbol_node")) and Enum.any?(body, macro?) and not changed?(body -- [w], name), do: els
  end

  defp macro_list(_, _), do: nil

  defp lambda_block(%{"type" => "lambda_node", "body" => %{"type" => "statements_node"}} = l), do: l

  defp lambda_block(%{"type" => "call_node", "name" => n, "receiver" => r, "block" => %{"type" => "block_node", "body" => %{"type" => "statements_node"}} = b}) do
    if (n in ["lambda", "proc"] and r == nil) or (n == "new" and is_map(r) and r["name"] == "Proc"), do: b
  end

  defp lambda_block(_), do: nil

  defp reads?(%{"type" => "local_variable_read_node", "name" => x}, x), do: true
  defp reads?(%{} = n, x), do: Enum.any?(Map.values(n), &reads?(&1, x))
  defp reads?(l, x) when is_list(l), do: Enum.any?(l, &reads?(&1, x))
  defp reads?(_, _), do: false

  # set again in the body, or the name of a parameter of a block in it
  defp changed_local?(%{"type" => t, "name" => x}, x) when t != "local_variable_read_node" and t != "call_node", do: true
  defp changed_local?(%{} = n, x), do: Enum.any?(Map.values(n), &changed_local?(&1, x))
  defp changed_local?(l, x) when is_list(l), do: Enum.any?(l, &changed_local?(&1, x))
  defp changed_local?(_, _), do: false

  defp rename_local(%{"type" => "local_variable_read_node", "name" => x} = n, x, y), do: %{n | "name" => y}
  defp rename_local(%{} = n, x, y), do: Map.new(n, fn {k, v} -> {k, rename_local(v, x, y)} end)
  defp rename_local(l, x, y) when is_list(l), do: Enum.map(l, &rename_local(&1, x, y))
  defp rename_local(v, _, _), do: v

  defp changed?(%{"type" => "call_node", "receiver" => %{"type" => "local_variable_read_node", "name" => n}}, n), do: true
  defp changed?(%{"type" => t, "name" => n}, n) when t in ~w(local_variable_write_node local_variable_operator_write_node local_variable_or_write_node
                                                             local_variable_and_write_node local_variable_target_node), do: true
  defp changed?(%{} = m, n), do: Enum.any?(Map.values(m), &changed?(&1, n))
  defp changed?(l, n) when is_list(l), do: Enum.any?(l, &changed?(&1, n))
  defp changed?(_, _), do: false

  # the list's elements in place of `*name`
  defp splice(l, name, syms) when is_list(l) do
    Enum.flat_map(l, fn
      %{"type" => "splat_node", "expression" => %{"type" => "local_variable_read_node", "name" => ^name}} -> syms
      x -> [splice(x, name, syms)]
    end)
  end

  defp splice(%{"type" => "local_variable_read_node", "name" => name} = r, name, syms),
    do: %{"type" => "array_node", "elements" => syms, "line" => r["line"]}

  defp splice(%{} = m, name, syms), do: Map.new(m, fn {k, v} -> {k, splice(v, name, syms)} end)
  defp splice(x, _, _), do: x

  defp own_name(%{"type" => "call_node", "receiver" => nil, "name" => m, "arguments" => nil} = c, n) when m in ["__method__", "__callee__"],
    do: %{"type" => "symbol_node", "unescaped" => n, "line" => c["line"], "__name" => m}

  defp own_name(%{"type" => "def_node"} = d, _), do: d
  defp own_name(%{} = m, n), do: Map.new(m, fn {k, v} -> {k, own_name(v, n)} end)
  defp own_name(l, n) when is_list(l), do: Enum.map(l, &own_name(&1, n))
  defp own_name(x, _), do: x

  @doc "a copied method body under an alias: what `__callee__` is there"
  def callee(%{"type" => "symbol_node", "__name" => "__callee__"} = s, n), do: %{s | "unescaped" => n}
  def callee(%{"type" => "def_node"} = d, _), do: d
  def callee(%{} = m, n), do: Map.new(m, fn {k, v} -> {k, callee(v, n)} end)
  def callee(l, n) when is_list(l), do: Enum.map(l, &callee(&1, n))
  def callee(x, _), do: x

  defp alias_destructured([]), do: []

  defp alias_destructured([%{"type" => "multi_write_node", "rest" => nil, "lefts" => lefts,
                              "value" => %{"type" => "local_variable_write_node", "name" => r}} = st | rest] = all) do
    # `_, headers, _ = r`: a repeated target takes the last value, so the
    # earlier ones get names of their own, for r's reads
    {lefts, _} =
      lefts
      |> Enum.with_index()
      |> Enum.map_reduce(nil, fn
        {%{"type" => "local_variable_target_node", "name" => t} = l, i}, acc ->
          if Enum.any?(Enum.drop(lefts, i + 1), &(&1["name"] == t)), do: {%{l | "name" => "__dup#{i}_#{t}"}, acc}, else: {l, acc}

        {l, _}, acc ->
          {l, acc}
      end)

    st = %{st | "lefts" => lefts}
    targets = for %{"type" => "local_variable_target_node", "name" => t} <- lefts, do: t

    # a target assigned again (`body = BodyProxy.new(body)`) doesn't change
    # r: r's slot is a variable of its own, a copy of the target's value. One
    # also changed in place could be either: not aliased
    written = Enum.filter(targets, &written?(rest, &1))
    slots = Enum.map(Enum.with_index(targets), fn {t, i} -> if t in written, do: "__slot#{i}_#{t}", else: t end)

    if length(targets) == length(lefts) and targets != [] and not Enum.any?(written, &changed_in_place?(rest, &1)) and
         aliasable?(rest, r) do
      l = st["line"]

      copies =
        for {t, sl} <- Enum.zip(targets, slots), t != sl,
            do: %{"type" => "local_variable_write_node", "name" => sl, "line" => l, "value" => %{"type" => "local_variable_read_node", "name" => t, "line" => l}}

      [st | copies] ++ Enum.map(rest, &alias_reads(&1, r, slots))
    else
      [hd(all) | alias_destructured(rest)]
    end
  end

  defp alias_destructured([st | rest]), do: [st | alias_destructured(rest)]

  defp changed_in_place?(%{"type" => t}, _n) when t in ~w(def_node class_node module_node), do: false

  defp changed_in_place?(%{"type" => "call_node", "receiver" => %{"type" => "local_variable_read_node", "name" => n}, "name" => m} = c, n),
    do: RuBEAM.Mutation.mutator?(m) or m == "[]=" or changed_in_place?(Map.delete(c, "receiver"), n)

  defp changed_in_place?(%{"type" => _} = node, n), do: Enum.any?(Map.values(node), &changed_in_place?(&1, n))
  defp changed_in_place?(list, n) when is_list(list), do: Enum.any?(list, &changed_in_place?(&1, n))
  defp changed_in_place?(_, _n), do: false

  defp written?(%{"type" => t}, _n) when t in ~w(def_node class_node module_node), do: false
  defp written?(%{"type" => t, "name" => n}, n) when t not in ["local_variable_read_node", "call_node"], do: true
  defp written?(%{"type" => _} = node, n), do: Enum.any?(Map.values(node), &written?(&1, n))
  defp written?(list, n) when is_list(list), do: Enum.any?(list, &written?(&1, n))
  defp written?(_, _n), do: false

  # every later use of r is a read or `r[literal] = x`
  defp aliasable?(stmts, r), do: not Enum.any?(List.wrap(stmts), &other_use?(&1, r))

  defp other_use?(%{"type" => t}, _r) when t in ~w(def_node class_node module_node), do: false
  defp other_use?(%{"type" => t, "name" => r}, r) when t != "local_variable_read_node" and t != "call_node", do: true

  defp other_use?(%{"type" => "call_node", "receiver" => %{"type" => "local_variable_read_node", "name" => r}, "name" => m} = c, r) do
    cond do
      m == "[]=" and match?(%{"arguments" => [%{"type" => "integer_node"}, _]}, c["arguments"]) -> other_use?(c["arguments"]["arguments"], r)
      RuBEAM.Mutation.mutator?(m) -> true
      true -> other_use?(Map.delete(c, "receiver"), r)
    end
  end

  defp other_use?(%{"type" => _} = n, r), do: Enum.any?(Map.values(n), &other_use?(&1, r))
  defp other_use?(list, r) when is_list(list), do: Enum.any?(list, &other_use?(&1, r))
  defp other_use?(_, _r), do: false

  defp alias_reads(%{"type" => t} = n, _r, _ts) when t in ~w(def_node class_node module_node), do: n

  defp alias_reads(%{"type" => "local_variable_read_node", "name" => r} = n, r, ts),
    do: %{"type" => "array_node", "line" => n["line"], "elements" => Enum.map(ts, &%{"type" => "local_variable_read_node", "name" => &1, "line" => n["line"]})}

  defp alias_reads(%{"type" => "call_node", "name" => "[]=", "receiver" => %{"type" => "local_variable_read_node", "name" => r},
                     "arguments" => %{"arguments" => [%{"type" => "integer_node", "value" => i}, v]}} = n, r, ts)
       when is_integer(i) and i >= 0 and i < length(ts),
       do: %{"type" => "local_variable_write_node", "name" => Enum.at(ts, i), "value" => alias_reads(v, r, ts), "line" => n["line"]}

  defp alias_reads(%{"type" => _} = n, r, ts), do: Map.new(n, fn {k, v} -> {k, alias_reads(v, r, ts)} end)
  defp alias_reads(list, r, ts) when is_list(list), do: Enum.map(list, &alias_reads(&1, r, ts))
  defp alias_reads(other, _r, _ts), do: other

  # `each_with_object([{}, []]) { |x, (hash, keys)| … }`: the memo, put together again
  # from its parts (the parser made it a parameter of its own, split first in the block)
  defp memo_parts(%{"body" => stmts}, acc, read, l) do
    targets = fn lefts -> Enum.all?(lefts, &(&1["type"] == "local_variable_target_node")) end

    Enum.find_value(Enum.take(stmts, 2), read, fn
      %{"type" => "multi_write_node", "lefts" => lefts, "rest" => nil, "rights" => [], "value" => %{"name" => ^acc}} ->
        if targets.(lefts) do
          call = fn r, name, n -> %{"type" => "call_node", "name" => name, "receiver" => r, "block" => nil, "line" => l,
                                    "arguments" => %{"type" => "arguments_node", "line" => l, "arguments" => [n]}} end
          parts = %{"type" => "array_node", "line" => l, "elements" => Enum.map(lefts, &%{"type" => "local_variable_read_node", "name" => &1["name"], "line" => l})}
          call.(parts, "+", call.(read, "drop", %{"type" => "integer_node", "value" => length(lefts), "line" => l}))
        end

      _ -> nil
    end)
  end

  defp memo_parts(_, _, read, _), do: read

  # `next` belonging to this block (not to a nested block or loop) -> `next acc`
  # (`next acc << x`: done, for what it does to acc)
  defp next_with(%{"type" => "next_node", "arguments" => %{"arguments" => [%{"type" => "call_node", "line" => l} = v]}} = n, acc) do
    stmts = [next_with(v, acc), next_with(%{n | "arguments" => nil}, acc)]
    %{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => stmts}}
  end

  defp next_with(%{"type" => "next_node"} = n, acc),
    do: %{n | "arguments" => %{"type" => "arguments_node", "line" => n["line"], "arguments" => [acc]}} |> Map.put_new("line", acc["line"])

  defp next_with(%{"type" => t} = n, _acc) when t in ~w(block_node lambda_node while_node until_node for_node def_node), do: n
  defp next_with(%{"type" => _} = n, acc), do: Map.new(n, fn {k, v} -> {k, next_with(v, acc)} end)
  defp next_with(list, acc) when is_list(list), do: Enum.map(list, &next_with(&1, acc))
  defp next_with(other, _acc), do: other

  # `break x` in a loop's body: `(got = x; break)`
  defp break_with(%{"type" => "break_node", "arguments" => %{"arguments" => [_ | _] = args}, "line" => l} = n, got) do
    value = case args, do: ([%{"type" => t} = v] when t != "splat_node" -> v; _ -> %{"type" => "array_node", "elements" => args, "line" => l})
    set = %{"type" => "local_variable_write_node", "name" => got, "value" => value, "line" => l}
    %{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => [set, %{n | "arguments" => nil}]}}
  end

  defp break_with(%{"type" => t} = n, _) when t in ~w(block_node lambda_node while_node until_node for_node def_node class_node module_node), do: n
  defp break_with(%{} = n, got), do: Map.new(n, fn {k, v} -> {k, break_with(v, got)} end)
  defp break_with(l, got) when is_list(l), do: Enum.map(l, &break_with(&1, got))
  defp break_with(x, _), do: x

  defp local_writes(%{"type" => "local_variable_write_node", "name" => n} = w, acc), do: local_writes(w["value"], [n | acc])
  defp local_writes(%{} = m, acc), do: Enum.reduce(Map.values(m), acc, &local_writes/2)
  defp local_writes(l, acc) when is_list(l), do: Enum.reduce(l, acc, &local_writes/2)
  defp local_writes(_, acc), do: Enum.uniq(acc)

  # `(h[k] ||= v)`: {what sets it, with its key computed once, h[k]}. nil: not that
  defp or_written(%{"type" => "parentheses_node", "body" => %{"body" => [%{"type" => t, "name" => _} = w]}})
       when t in ["local_variable_or_write_node", "instance_variable_or_write_node", "class_variable_or_write_node"],
       do: {[w], w |> Map.drop(["value"]) |> Map.put("type", String.replace(t, "_or_write_", "_read_"))}

  defp or_written(%{"type" => "parentheses_node", "body" => %{"body" => [%{"type" => "index_or_write_node", "receiver" => %{} = r, "arguments" => %{"arguments" => [%{} = k]} = args} = w]}}) do
    l = w["line"]
    {before, r} = or_written(r) || {[], r}

    {key, k} =
      if RuBEAM.Mutation.plain_key?(k) do
        {[], k}
      else
        read = %{"type" => "local_variable_read_node", "name" => "__or_key#{RuBEAM.Fresh.id(l)}", "depth" => 0, "line" => l}
        {[%{read | "type" => "local_variable_write_node"} |> Map.put("value", k)], read}
      end

    if (before != [] or indexed?(r)) and k["type"] not in ["splat_node", "keyword_hash_node", "block_argument_node"] do
      args = %{args | "arguments" => [k]}
      {before ++ key ++ [%{w | "receiver" => r, "arguments" => args}],
       %{"type" => "call_node", "name" => "[]", "receiver" => r, "arguments" => args, "block" => nil, "line" => l}}
    end
  end

  # (`(x.items ||= []) << a << b`)
  defp or_written(%{"type" => "parentheses_node", "body" => %{"body" => [%{"type" => "call_or_write_node", "read_name" => name, "receiver" => r} = w]}}) do
    if r == nil or r["type"] in ["self_node", "local_variable_read_node", "instance_variable_read_node", "constant_read_node"],
      do: {[w], %{"type" => "call_node", "name" => name, "receiver" => r, "arguments" => nil, "block" => nil, "line" => w["line"]}}
  end

  defp or_written(_), do: nil

  defp in_order(stmts, l), do: %{"type" => "parentheses_node", "line" => l, "body" => %{"type" => "statements_node", "line" => l, "body" => stmts}}

  defp on_place(base, base, place), do: place
  defp on_place(n, base, place), do: %{n | "receiver" => on_place(n["receiver"], base, place)}

  defp chain_parts(base, base), do: run(base)
  defp chain_parts(n, base), do: Map.new(n, fn {"receiver", r} -> {"receiver", chain_parts(r, base)}; {k, v} -> {k, run(v)} end)
end
