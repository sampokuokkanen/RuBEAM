defmodule RuBEAM.Compiler.Conditional do
  @moduledoc """
  Methods that a class or a module defines under a condition which the program knows only as it runs
  (`if ENV["DEBUG"]; def dump = …; end`). Classes are closed, so the method is always there. What the condition was as
  the body ran is kept in a constant, and the method asks it: where it's false, the method is the one defined before it in
  the class, or else the inherited one (a NoMethodError if there's none).

  A condition that's decided when compiling (`if defined?(X)`) is Namespaces', and so is a question whether a method is
  there (`unless method_defined?(:x)`), which it is.
  """
  alias RuBEAM.Compiler.Namespaces

  @questions ~w(method_defined? instance_methods public_method_defined? private_method_defined? instance_method respond_to? public_instance_methods)
  @declarations ~w(private public protected private_constant deprecate_constant module_function private_class_method public_class_method
                   ruby2_keywords alias_method)

  @doc "decided: whether Namespaces decides a condition itself; left_out: reports what can't be compiled"
  def run(stmts, decided, left_out) do
    env = %{decided: decided, left_out: left_out}
    {stmts, _} = body(stmts, [], false, %{}, env, false)
    stmts
  end

  # The statements of a body, in the order they run. `seen`: {class, of its singleton?, name} => the definition so far.
  defp body(stmts, path, single, seen, env, in_class? \\ true) do
    {out, seen} =
      Enum.reduce(stmts, {[], seen}, fn st, {out, seen} ->
        {sts, seen} = stmt(st, path, single, seen, env, in_class?)
        {Enum.reverse(sts) ++ out, seen}
      end)

    {Enum.reverse(out), seen}
  end

  defp stmt(%{"type" => t, "body" => %{"type" => "statements_node", "body" => b} = ss} = n, path, _, seen, env, _) when t in ["class_node", "module_node"] do
    {b, seen} = body(b, full(n, path, seen), false, Map.put(seen, {:class, full(n, path, seen)}, true), env)
    {[%{n | "body" => %{ss | "body" => b}}], seen}
  end

  defp stmt(%{"type" => "singleton_class_node", "expression" => %{"type" => "self_node"}, "body" => %{"type" => "statements_node", "body" => b} = ss} = n, path, _, seen, env, true) do
    {b, seen} = body(b, path, true, seen, env)
    {[%{n | "body" => %{ss | "body" => b}}], seen}
  end

  defp stmt(%{"type" => "def_node"} = d, path, single, seen, _, true), do: {[d], Map.put(seen, key(d, path, single), d)}

  defp stmt(%{"type" => "call_node", "receiver" => nil, "name" => a, "arguments" => %{"arguments" => names}} = c, path, single, seen, _, true)
       when a in ["attr_reader", "attr_writer", "attr_accessor"] do
    names = for %{"type" => t, "unescaped" => x} <- names, t in ["symbol_node", "string_node"], do: x
    made = if(a == "attr_writer", do: [], else: names) ++ if(a == "attr_reader", do: [], else: Enum.map(names, &(&1 <> "=")))
    {[c], Enum.reduce(made, seen, &Map.put(&2, {path, single, &1}, :attr))}
  end

  defp stmt(%{"type" => t, "predicate" => p, "statements" => %{}} = n, path, single, seen, env, true) when t in ["if_node", "unless_node"] do
    cond do
      not defines?(n) -> {[n], seen}
      asks?(p) or env.decided.(p) -> inside(n, path, single, seen, env)
      true -> branches(n, nil, path, single, seen, env)
    end
  end

  defp stmt(n, _, _, seen, _, _), do: {[n], seen}

  # (Namespaces takes the branch that's decided, or both)
  defp inside(n, path, single, seen, env) do
    {own, seen} = body(stmts(n["statements"]), path, single, seen, env)
    n = %{n | "statements" => block(own, n["line"])}

    case Enum.find(["subsequent", "else_clause", "consequent"], &n[&1]) do
      nil ->
        {[n], seen}

      k ->
        {[other], seen} = if n[k]["type"] == "else_node", do: inside(n[k], path, single, seen, env), else: stmt_in_else(n[k], path, single, seen, env)
        {[%{n | k => other}], seen}
    end
  end

  # (an elsif stays one node)
  defp stmt_in_else(n, path, single, seen, env) do
    case stmt(n, path, single, seen, env, true) do
      {[%{"type" => "if_node"}], _} = same -> same
      {sts, seen} -> {[%{"type" => "else_node", "line" => n["line"], "statements" => block(sts, n["line"])}], seen}
    end
  end

  # Each branch has a constant that says whether it's the one that runs; `others`: that an earlier one was
  defp branches(%{"line" => l} = n, others, path, single, seen, env) do
    {yes, no} = if n["type"] == "if_node", do: {true, false}, else: {false, true}
    asked = pick(n["predicate"], bool(yes, l), bool(no, l), l)
    name = "LOCAL__if#{RuBEAM.Fresh.id(l)}"
    set = %{"type" => "constant_write_node", "name" => name, "line" => l, "value" => if(others, do: pick(others, bool(false, l), asked, l), else: asked)}
    given = read(name, l)
    {own, seen} = branch(stmts(n["statements"]), given, n, path, single, seen, env)
    any = if others, do: pick(others, bool(true, l), given, l), else: given

    {rest, seen} =
      case n["subsequent"] || n["else_clause"] || n["consequent"] do
        %{"type" => "else_node", "statements" => st} ->
          name = "LOCAL__if#{RuBEAM.Fresh.id(l)}"
          {b, seen} = branch(stmts(st), read(name, l), n, path, single, seen, env)
          {[%{"type" => "constant_write_node", "name" => name, "line" => l, "value" => pick(any, bool(false, l), bool(true, l), l)} | b], seen}

        %{"type" => "if_node"} = elsif ->
          branches(elsif, any, path, single, seen, env)

        _ ->
          {[], seen}
      end

    {[set | own] ++ rest, seen}
  end

  # What's no definition runs under the condition, each run of it where it is
  defp branch(stmts, given, n, path, single, seen, env) do
    stmts
    |> Enum.chunk_by(&definition?/1)
    |> Enum.flat_map_reduce(seen, fn [first | _] = chunk, seen ->
      if definition?(first) do
        Enum.flat_map_reduce(chunk, seen, &definition(&1, given, n, path, single, &2, env))
      else
        l = first["line"] || n["line"]
        {[pick(given, chunk, nil, l)], seen}
      end
    end)
  end

  defp definition(%{"type" => "def_node"} = d, given, n, path, single, seen, env) do
    k = key(d, path, single)
    l = d["line"]

    other =
      case seen[k] do
        nil -> %{"type" => "forwarding_super_node", "line" => l, "block" => nil}
        :attr -> attribute(d, l)
        %{} = before -> body_for(before, d, l)
      end

    if other == nil do
      env.left_out.("a method defined again under a condition, with other parameters (#{d["name"]}): ask the condition in one definition", n)
      {[d], Map.put(seen, k, d)}
    else
      d = %{d | "body" => %{"type" => "statements_node", "line" => l, "body" => [pick(given, stmts(d["body"]), stmts(other), l)]}}
      {[d], Map.put(seen, k, d)}
    end
  end

  defp definition(%{"type" => "singleton_class_node", "body" => %{"body" => b} = ss} = c, given, n, path, _, seen, env) do
    {b, seen} = branch(b, given, n, path, true, seen, env)
    {[%{c | "body" => %{ss | "body" => b}}], seen}
  end

  defp definition(%{"type" => t} = c, _, _, path, single, seen, env) when t in ["class_node", "module_node"], do: stmt(c, path, single, seen, env, true)

  # (one in another: both asked)
  defp definition(%{"type" => t} = c, given, _, path, single, seen, env) when t in ["if_node", "unless_node"] do
    if asks?(c["predicate"]) or env.decided.(c["predicate"]),
      do: inside(c, path, single, seen, env),
      else: c |> Map.update!("predicate", &pick(given, &1, bool(t == "unless_node", c["line"]), c["line"])) |> branches(nil, path, single, seen, env)
  end

  defp definition(d, _, _, _, _, seen, _), do: {[d], seen}

  # The body of `before` with the parameters called as in `d` (`def keep(_socket)`, `def keep(socket)`); nil when they
  # aren't the same otherwise
  defp body_for(before, d, l) do
    {from, to} = {before["parameters"], d["parameters"]}
    {theirs, ours} = {names(from), names(to)}

    if length(theirs) == length(ours) do
      renamed = Map.new(Enum.zip(theirs, ours))
      # (a local of that body that has one of the new names already gets another)
      taken = before["body"] |> locals(MapSet.new()) |> MapSet.difference(MapSet.new(theirs)) |> Enum.filter(&(&1 in ours))
      renamed = Map.merge(renamed, Map.new(taken, &{&1, "#{&1}_#{RuBEAM.Fresh.id(l)}"}))
      if plain(rename(from, renamed)) == plain(to), do: rename(before["body"], renamed) || %{"type" => "nil_node", "line" => l}
    end
  end

  # (a keyword's name is the caller's too: it isn't changed)
  defp names(nil), do: []
  defp names(ps), do: for(k <- ["requireds", "optionals", "rest", "posts", "keyword_rest", "block"], %{"name" => n} when is_binary(n) <- List.wrap(ps[k]), do: n)

  defp local?(t), do: String.starts_with?(t, "local_variable_") or (String.ends_with?(t, "_parameter_node") and t not in ["required_keyword_parameter_node", "optional_keyword_parameter_node"])

  defp locals(%{"type" => t, "name" => x} = n, acc) when is_binary(x), do: n |> Map.values() |> locals(if(local?(t), do: MapSet.put(acc, x), else: acc))
  defp locals(%{} = n, acc), do: n |> Map.values() |> locals(acc)
  defp locals(l, acc) when is_list(l), do: Enum.reduce(l, acc, &locals/2)
  defp locals(_, acc), do: acc

  defp rename(%{"type" => "def_node"} = d, _), do: d

  defp rename(%{} = n, names) do
    n = Map.new(n, fn {k, v} -> {k, if(k in ["own", "__captures"] and is_list(v), do: Enum.map(v, &Map.get(names, &1, &1)), else: rename(v, names))} end)
    if is_binary(n["type"]) and is_binary(n["name"]) and local?(n["type"]), do: %{n | "name" => Map.get(names, n["name"], n["name"])}, else: n
  end

  defp rename(l, names) when is_list(l), do: Enum.map(l, &rename(&1, names))
  defp rename(x, _), do: x

  # the value of `attr_reader :x` and `attr_writer :x`
  defp attribute(%{"name" => name} = d, l) do
    ivar = "@" <> String.trim_trailing(name, "=")

    case {String.ends_with?(name, "="), (d["parameters"] || %{})["requireds"]} do
      {false, _} -> %{"type" => "instance_variable_read_node", "name" => ivar, "line" => l}
      {true, [%{"name" => p}]} -> %{"type" => "instance_variable_write_node", "name" => ivar, "line" => l, "value" => %{"type" => "local_variable_read_node", "name" => p, "line" => l}}
      _ -> nil
    end
  end

  defp pick(p, a, b, l),
    do: %{"type" => "if_node", "line" => l, "predicate" => p, "statements" => block(a, l), "subsequent" => b && %{"type" => "else_node", "line" => l, "statements" => block(b, l)}}

  defp block(l, line) when is_list(l), do: %{"type" => "statements_node", "line" => line, "body" => l}
  defp block(n, line), do: block([n], line)
  defp bool(v, l), do: %{"type" => if(v, do: "true_node", else: "false_node"), "line" => l}
  defp read(name, l), do: %{"type" => "constant_read_node", "name" => name, "line" => l}

  defp stmts(nil), do: []
  defp stmts(%{"type" => "statements_node", "body" => b}), do: b
  defp stmts(l) when is_list(l), do: l
  defp stmts(n), do: [n]

  defp key(d, path, single), do: {path, single or d["receiver"] != nil, d["name"]}

  # the class that `class X` or `class A::X` is in a body
  defp full(n, path, seen) do
    name = Namespaces.path_name(n["constant_path"]) || n["name"]
    parts = name |> String.trim_leading("::") |> String.split("::")

    cond do
      n["constant_path"] && Namespaces.rooted?(n["constant_path"]) -> parts
      length(parts) == 1 -> path ++ parts
      true ->
        outer = Enum.find(length(path)..0//-1, 0, &is_map_key(seen, {:class, Enum.take(path, &1) ++ [hd(parts)]}))
        Enum.take(path, outer) ++ parts
    end
  end

  defp plain(nil), do: nil
  defp plain(%{} = n), do: for({k, v} <- n, k != "line", into: %{}, do: {k, plain(v)})
  defp plain(l) when is_list(l), do: Enum.map(l, &plain/1)
  defp plain(v), do: v

  # a branch has a method of its own
  defp defines?(%{"type" => t} = n) when t in ["if_node", "unless_node"],
    do: Enum.any?(stmts(n["statements"]), &defines?/1) or defines?(n["subsequent"] || n["else_clause"] || n["consequent"])

  defp defines?(%{"type" => "else_node", "statements" => st}), do: Enum.any?(stmts(st), &defines?/1)
  defp defines?(%{"type" => "singleton_class_node", "expression" => %{"type" => "self_node"}, "body" => %{"body" => b}}), do: Enum.any?(b, &defines?/1)
  defp defines?(%{"type" => "def_node"}), do: true
  defp defines?(_), do: false

  defp definition?(%{"type" => t}) when t in ["def_node", "class_node", "module_node", "alias_method_node", "alias_node"], do: true
  defp definition?(%{"type" => "singleton_class_node"} = n), do: defines?(n)
  defp definition?(%{"type" => t} = n) when t in ["if_node", "unless_node"], do: defines?(n)
  defp definition?(%{"type" => "call_node", "receiver" => nil, "name" => n}), do: n in @declarations
  defp definition?(%{"type" => "call_node", "name" => "deprecate_methods"}), do: true
  defp definition?(_), do: false

  defp asks?(%{"type" => "call_node", "name" => m}) when m in @questions, do: true
  defp asks?(%{} = n), do: Enum.any?(Map.values(n), &asks?/1)
  defp asks?(l) when is_list(l), do: Enum.any?(l, &asks?/1)
  defp asks?(_), do: false
end
