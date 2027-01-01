defmodule RuBEAM.Compiler.Extends do
  @moduledoc """
  `obj.extend(M)` on one object.

  A class is a BEAM module, so an object can't be given methods of its own.
  What it can be given is another class: for each class C an `x.extend(M)` may
  meet, the program gets a hidden subclass `+C+M` of C that includes M, compiled
  like any other (so `super`, `is_a?`, overriding and the mutation analysis see
  it), and extending is changing the object's class to it. `class`, `inspect`,
  `subclasses` & co. answer for C (`Values.shown_class/1`).

  Which classes: the one (or ones) the receiver is known to be made of
  (`x = C.new; x.extend(M)`, `C.new.extend(M)`, `extend M` in C's own method);
  otherwise every class with the methods M's own ones call on self or through
  `super`, if they call any. An object of another class raises when it's
  extended, saying so: nothing is skipped silently.

  `M.extended(base)` becomes the hidden class's method `__extended:M`, in which
  base is self: a change to it reaches the object.
  """
  alias RuBEAM.Compiler.Namespaces

  @scopes ~w(def_node class_node module_node singleton_class_node)
  @max_states 16
  @relations ["ActiveRecord::Relation", "ActiveRecord::AssociationRelation"]

  def run(nodes) do
    if mentions?(nodes), do: extend_all(nodes), else: nodes
  end

  defp mentions?(%{"type" => "call_node", "name" => "extend", "receiver" => r}) when r != nil, do: true
  defp mentions?(%{"type" => "call_node", "name" => "extending", "arguments" => %{}}), do: true
  defp mentions?(%{"type" => "def_node", "receiver" => nil} = d), do: bare?(d["body"]) or mentions?(d["body"])
  defp mentions?(%{} = n), do: Enum.any?(n, fn {_, v} -> (is_map(v) or is_list(v)) and mentions?(v) end)
  defp mentions?(l) when is_list(l), do: Enum.any?(l, &mentions?/1)
  defp mentions?(_), do: false

  defp bare?(%{"type" => t}) when t in @scopes, do: false
  defp bare?(%{"type" => "call_node", "name" => "extend", "receiver" => nil}), do: true
  defp bare?(%{} = n), do: Enum.any?(n, fn {_, v} -> (is_map(v) or is_list(v)) and bare?(v) end)
  defp bare?(l) when is_list(l), do: Enum.any?(l, &bare?/1)
  defp bare?(_), do: false

  defp extend_all(nodes) do
    modules = for %{"__module" => true, "name" => n, "__mixin" => defs} = m when is_list(defs) <- nodes, into: %{}, do: {n, m}
    classes = for %{"type" => "class_node", "name" => n} = c when not is_map_key(c, "__module") <- nodes, into: %{}, do: {n, c}
    t = %{modules: modules, classes: classes}

    {nodes, pairs} =
      Enum.map_reduce(nodes, [], fn
        %{"type" => "class_node", "name" => n} = c, acc ->
          where = %{lex: c["__lex"] || [n], owner: n, module?: c["__module"] == true, self: nil}
          {body, acc} = scope(c["body"], where, t, acc)
          c = %{c | "body" => body}
          if is_list(c["__mixin"]), do: (({m, acc} = scope(c["__mixin"], where, t, acc)); {%{c | "__mixin" => m}, acc}), else: {c, acc}

        other, acc ->
          {other, acc}
      end)

    # (the top level is one scope: its locals run through all its statements)
    {top, rest} = nodes |> Enum.with_index() |> Enum.split_with(fn {n, _} -> n["type"] != "class_node" end)
    {stmts, pairs} = scope(Enum.map(top, &elem(&1, 0)), %{lex: [], owner: nil, module?: false, self: nil}, t, pairs)
    nodes = (Enum.zip(stmts, Enum.map(top, &elem(&1, 1))) ++ rest) |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))

    made = pairs |> Enum.reverse() |> Enum.uniq() |> hidden(t)
    if System.get_env("RUBEAM_DEBUG_EXTEND"), do: IO.puts(:stderr, ["extend: #{length(made)} hidden classes\n" | Enum.map(made, &"  #{&1["name"]}\n")])
    nodes ++ made
  end

  # --- the sites ------------------------------------------------------------

  # One method body, or the statements outside any: what its locals are made of
  # is known from all its writes, and what they're extended with, from the
  # extends so far
  defp scope(n, where, t, acc) do
    {n, st} = walk(n, %{where: where, t: t, pairs: acc, news: news(n, where, t, %{}), states: %{}})
    {n, st.pairs}
  end

  # (what these are given is a class: Namespaces has its extends)
  defp walk(%{"type" => "def_node", "receiver" => %{"type" => "self_node"}, "name" => n} = d, st) when n in ~w(included inherited prepended), do: {d, st}

  defp walk(%{"type" => "def_node"} = d, st) do
    w = st.where
    self = if d["receiver"] == nil, do: :instance, else: :singleton
    lex = d["__lex"] || w.lex
    {body, pairs} = scope(d["body"], %{w | self: self, lex: lex}, st.t, st.pairs)
    {%{d | "body" => body}, %{st | pairs: pairs}}
  end

  defp walk(%{"type" => "call_node", "name" => "extend", "arguments" => %{"arguments" => [_ | _] = args}, "block" => nil} = n, st) do
    {r, st} = walk(n["receiver"], st)
    n = %{n | "receiver" => r}
    mods = Enum.map(args, &module(&1, st))
    own? = r == nil or r["type"] == "self_node"

    cond do
      nil in mods or Namespaces.path_name(r) != nil or (own? and st.where.self != :instance) ->
        {n, st}

      true ->
        # (`extend(A, B)`: A's methods come before B's)
        {pairs, st} = Enum.flat_map_reduce(Enum.reverse(mods), st, fn m, st -> extend(r, m, st) end)
        {%{n | "name" => "__extend", "receiver" => r || %{"type" => "self_node", "line" => n["line"]}}, %{st | pairs: Enum.reverse(pairs) ++ st.pairs}}
    end
  end

  # `Post.where(…).extending(M)`: a relation is of one of two classes, whatever its model
  defp walk(%{"type" => "call_node", "name" => "extending", "arguments" => %{"arguments" => [_ | _] = args}, "block" => nil} = n, st) do
    {r, st} = if n["receiver"], do: walk(n["receiver"], st), else: {nil, st}
    # (`extending(A, B)`: A's methods come before B's)
    mods = args |> Enum.map(&module(&1, st)) |> Enum.reverse()

    pairs =
      if nil in mods,
        do: [],
        else:
          for(c <- @relations, is_map_key(st.t.classes, c), {m, i} <- Enum.with_index(mods), before = Enum.uniq(extended_with(r, st) ++ Enum.take(mods, i)), m not in before,
            do: {[c | before], m})

    {%{n | "receiver" => r}, %{st | pairs: Enum.reverse(pairs) ++ st.pairs}}
  end

  defp walk(%{} = n, st) do
    # (in the order the source has them, near enough: receiver, arguments, block)
    n
    |> Enum.sort_by(fn {k, _} -> Enum.find_index(~w(receiver predicate value arguments statements body block), &(&1 == k)) || 9 end)
    |> Enum.reduce({n, st}, fn
      {k, v}, {n, st} when is_map(v) or is_list(v) ->
        {v, st} = walk(v, st)
        {Map.put(n, k, v), st}

      _, acc ->
        acc
    end)
  end

  defp walk(l, st) when is_list(l), do: Enum.map_reduce(l, st, &walk/2)
  defp walk(x, st), do: {x, st}

  # (`extending(A).order(:id).extending(B)`)
  defp extended_with(%{"type" => "call_node", "receiver" => r} = n, st) do
    own = if n["name"] == "extending" and is_map(n["arguments"]), do: Enum.map(n["arguments"]["arguments"], &module(&1, st)), else: []
    Enum.reject(extended_with(r, st) ++ own, &is_nil/1)
  end

  defp extended_with(_, _), do: []

  # the module an argument names (`self` in a module's own method: that module)
  defp module(%{"type" => "self_node"}, %{where: %{module?: true, self: :singleton, owner: o}, t: t}), do: if(is_map_key(t.modules, o), do: o)
  defp module(a, %{where: w, t: t}), do: resolve(a, w.lex, t.modules)

  defp extend(r, m, st) do
    key = if r["type"] == "local_variable_read_node", do: r["name"]
    known = st.states[key] || made_of(r, st)

    case known do
      nil ->
        {for(c <- fitting(m, st.t), do: {[c], m}), st}

      states ->
        new = for s <- states, m not in tl(s), do: s ++ [m]
        states = Enum.take(Enum.uniq(states ++ new), @max_states)
        {Enum.map(new, &{Enum.drop(&1, -1), m}), if(key, do: put_in(st.states[key], states), else: st)}
    end
  end

  # [[class | modules it's extended with]] when it's known, or nil
  defp made_of(%{"type" => "local_variable_read_node", "name" => n}, st), do: (case st.news[n] do [_ | _] = cs -> Enum.map(cs, &[&1]); _ -> nil end)
  defp made_of(%{"type" => "call_node", "name" => "new"} = v, st), do: (c = new_of(v, st.where, st.t)) && [[c]]

  defp made_of(r, %{where: %{module?: false, owner: o}, t: t}) when o != nil and (r == nil or :erlang.map_get("type", r) == "self_node"),
    do: for(c <- Map.keys(t.classes), o in chain(c, t), do: [c])

  defp made_of(_, _), do: nil

  # local => the classes all its writes make objects of, or :other
  defp news(%{"type" => t}, _, _, acc) when t in @scopes, do: acc

  defp news(%{"type" => "local_variable_write_node", "name" => n, "value" => v}, w, t, acc) do
    acc = news(v, w, t, acc)
    c = new_of(v, w, t)
    Map.update(acc, n, if(c, do: [c], else: :other), &if(c && &1 != :other, do: Enum.uniq([c | &1]), else: :other))
  end

  defp news(%{"type" => "local_variable_" <> k, "name" => n}, _, _, acc) when k != "read_node", do: Map.put(acc, n, :other)
  defp news(%{} = n, w, t, acc), do: Enum.reduce(n, acc, fn {_, v}, acc -> if(is_map(v) or is_list(v), do: news(v, w, t, acc), else: acc) end)
  defp news(l, w, t, acc) when is_list(l), do: Enum.reduce(l, acc, &news(&1, w, t, &2))
  defp news(_, _, _, acc), do: acc

  defp new_of(%{"type" => "call_node", "name" => "new", "receiver" => r}, w, t), do: resolve(r, w.lex, t.classes)
  defp new_of(_, _, _), do: nil

  # a constant's node => the full name in table (`::A` from the top)
  defp resolve(node, lex, table) do
    case {Namespaces.path_name(node), rooted?(node)} do
      {nil, _} -> nil
      {name, true} -> if(is_map_key(table, name), do: name)
      {name, _} -> Enum.find(Enum.map(Enum.reject(lex, &is_nil/1), &(&1 <> "::" <> name)) ++ [name], &is_map_key(table, &1))
    end
  end

  defp rooted?(%{"type" => "constant_path_node", "parent" => p}), do: p == nil or rooted?(p)
  defp rooted?(_), do: false

  # --- the classes a module fits ----------------------------------------------

  # Those with every method the module's own ones need of the object. A module
  # needing none could go on any class: none is guessed.
  defp fitting(m, t) do
    defs = module_defs(m, t, [])
    own = MapSet.new(defs, & &1["name"])

    needs =
      for d <- defs, {name, args} <- needs(d["body"], d, []), not core?(name), args != :self or not MapSet.member?(own, name), uniq: true, do: {name, args}

    if needs == [],
      do: [],
      else: for(c <- t.classes |> Map.keys() |> Enum.sort(), has = methods(c, t), m not in all_modules(c, t), Enum.all?(needs, &has?(has, &1)), do: c)
  end

  defp has?(has, {name, :self}), do: is_map_key(has, name)
  defp has?(has, {name, :any}), do: is_map_key(has, name)

  defp has?(has, {name, n}) do
    case has do
      %{^name => {min, max}} -> n >= min and n <= max
      _ -> false
    end
  end

  # [{method, :self}]: called on self; [{method, count | :any}]: through super
  defp needs(%{"type" => t}, _, acc) when t in @scopes, do: acc
  # (`super if defined?(super)` needs nothing)
  defp needs(%{"type" => t, "predicate" => %{"type" => "defined_node"}}, _, acc) when t in ["if_node", "unless_node"], do: acc

  defp needs(%{"type" => "call_node", "receiver" => r, "name" => n} = c, d, acc) do
    acc = if r == nil or r["type"] == "self_node", do: [{n, :self} | acc], else: acc
    needs(Map.values(Map.drop(c, ["name"])), d, acc)
  end

  defp needs(%{"type" => "super_node"} = s, d, acc) do
    args = (s["arguments"] && s["arguments"]["arguments"]) || []
    plain? = Enum.all?(args, &(&1["type"] not in ["splat_node", "keyword_hash_node", "block_argument_node"]))
    needs(args, d, [{d["name"], if(plain?, do: length(args), else: :any)} | acc])
  end

  defp needs(%{"type" => "forwarding_super_node"}, d, acc),
    do: [{d["name"], (case arity(d["parameters"]) do {n, n} -> n; _ -> :any end)} | acc]

  defp needs(%{} = n, d, acc), do: Enum.reduce(n, acc, fn {_, v}, acc -> if(is_map(v) or is_list(v), do: needs(v, d, acc), else: acc) end)
  defp needs(l, d, acc) when is_list(l), do: Enum.reduce(l, acc, &needs(&1, d, &2))
  defp needs(_, _, acc), do: acc

  # (every object has it)
  defp core?(name), do: name == "__native__" or RuBEAM.MethodTables.object?(name)

  defp arity(nil), do: {0, 0}

  defp arity(p) do
    req = length(p["requireds"] || []) + length(p["posts"] || [])
    {req, if(p["rest"], do: 1000, else: req + length(p["optionals"] || []))}
  end

  # name => {fewest, most arguments}, inherited and included ones too
  defp methods(c, t) do
    for k <- Enum.reverse(chain(c, t)), node = t.classes[k], reduce: %{} do
      acc ->
        body = body(node)
        mixed = for m <- included(body, node["__lex"] || [k], t), d <- module_defs(m, t, []), into: %{}, do: {d["name"], arity(d["parameters"])}
        acc |> Map.merge(mixed) |> Map.merge(own_methods(body))
    end
  end

  defp own_methods(body) do
    Enum.reduce(body, %{}, fn
      %{"type" => "def_node", "receiver" => nil} = d, acc ->
        Map.put(acc, d["name"], arity(d["parameters"]))

      %{"type" => "call_node", "receiver" => nil, "name" => k, "arguments" => %{"arguments" => names}}, acc when k in ~w(attr_reader attr_accessor) ->
        for(%{"unescaped" => n} <- names, into: acc, do: {n, {0, 0}})

      _, acc ->
        acc
    end)
  end

  defp module_defs(m, t, seen) do
    if m in seen or not is_map_key(t.modules, m) do
      []
    else
      node = t.modules[m]
      defs = node["__mixin"]
      inner = for %{"type" => "__module_include", "mods" => ms, "__lex" => lex} <- defs, x <- ms, full = resolve(x, lex, t.modules), do: full
      Enum.filter(defs, &(&1["type"] == "def_node")) ++ Enum.flat_map(inner, &module_defs(&1, t, [m | seen]))
    end
  end

  defp included(body, lex, t),
    do: for(%{"type" => "call_node", "receiver" => nil, "name" => "include", "arguments" => %{"arguments" => ms}} <- body, m <- ms, full = resolve(m, lex, t.modules), do: full)

  defp all_modules(c, t), do: for(k <- chain(c, t), m <- included(body(t.classes[k]), t.classes[k]["__lex"] || [k], t), do: m)

  # the class and its superclasses the program defines
  defp chain(c, t, seen \\ []) do
    with %{} = node <- t.classes[c], false <- c in seen do
      # (its own scope is no place to look for its superclass)
      up = resolve(node["superclass"], tl(node["__lex"] || [c]), t.classes)
      [c | if(up, do: chain(up, t, [c | seen]), else: [])]
    else
      _ -> []
    end
  end

  defp body(%{"body" => %{"body" => b}}) when is_list(b), do: b
  defp body(_), do: []

  # --- the hidden classes ----------------------------------------------------

  defp hidden(pairs, t) do
    for {[c | mods], m} <- pairs do
      line = t.classes[c]["line"]
      up = if mods == [], do: c, else: name(c, mods)
      const = fn n -> %{"type" => "constant_path_node", "parent" => nil, "name" => n, "line" => line} end
      include = %{"type" => "call_node", "receiver" => nil, "name" => "include", "block" => nil, "line" => line, "arguments" => %{"type" => "arguments_node", "arguments" => [const.(m)], "line" => line}}
      full = name(c, mods ++ [m])

      %{
        "type" => "class_node",
        "name" => full,
        "constant_path" => const.(full),
        "superclass" => const.(up),
        "line" => line,
        "__lex" => [full],
        "__hidden" => true,
        "body" => %{"type" => "statements_node", "line" => line, "body" => [include | hook(t.modules[m], const.(m))]}
      }
    end
  end

  @doc "The hidden class of C (or a hidden one already) extended with M"
  def name(c, mods), do: "+" <> Enum.join([c | mods], "+")
  def extended_name("+" <> _ = c, m), do: c <> "+" <> m
  def extended_name(c, m), do: name(c, [m])

  @doc "The hidden class's method for `M.extended` (one per module: an object may have several)"
  def hook_name(m), do: "__extended:" <> m

  # M.extended(base) as an instance method; what it calls on itself is M's
  defp hook(%{"name" => n} = m, const) do
    found = Enum.filter(body(m), &match?(%{"type" => "def_node", "name" => "extended", "receiver" => %{"type" => "self_node"}}, &1))

    case List.last(found) do
      %{"parameters" => %{"requireds" => [%{"name" => p}]}} = d ->
        [Map.merge(d, %{"name" => hook_name(n), "receiver" => nil, "parameters" => nil, "body" => on_self(d["body"], p, const), "__lex" => d["__lex"] || m["__lex"] || [n]})]

      _ ->
        []
    end
  end

  defp on_self(%{"type" => t} = n, _, _) when t in ["super_node", "forwarding_super_node"], do: %{"type" => "nil_node", "line" => n["line"]}
  defp on_self(%{"type" => "local_variable_read_node", "name" => p} = n, p, _), do: %{"type" => "self_node", "line" => n["line"]}
  defp on_self(%{"type" => "self_node"}, _, const), do: const

  defp on_self(%{"type" => "call_node", "receiver" => nil, "name" => name} = n, p, const) do
    n = Map.new(n, fn {k, v} -> {k, on_self(v, p, const)} end)
    if core?(name), do: n, else: %{n | "receiver" => const}
  end

  defp on_self(%{} = n, p, const), do: Map.new(n, fn {k, v} -> {k, on_self(v, p, const)} end)
  defp on_self(l, p, const) when is_list(l), do: Enum.map(l, &on_self(&1, p, const))
  defp on_self(x, _, _), do: x
end
