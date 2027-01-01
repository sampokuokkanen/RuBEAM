defmodule RuBEAM.Frozen do
  @moduledoc """
  FrozenError, where the source shows it.

  Strings, arrays and hashes are plain BEAM values, with no room for a flag
  that says one is frozen: `x.freeze` is x, and a variable that holds it can be
  given another value. So `a = [].freeze; a << 1` would work here and raise in
  Ruby. What can be told while compiling, and so costs nothing at run time: a
  frozen literal itself (`"x".freeze.upcase!`), and a local variable assigned
  once, with a literal, that is frozen

    * by its assignment: `a = [1].freeze`, or `s = "x"` in a file with
      `# frozen_string_literal: true`;
    * by a statement before the call: `a = [1]; …; a.freeze; …; a << 1`.

  A call that changes such a variable's value becomes one that raises. (A
  constant's, or a temporary value's, raises ImmutableError, a FrozenError.)
  """
  alias RuBEAM.MethodTables

  # what changes the receiver, but for the names with a `!`. (Not Array's delete
  # and delete_at: they raise only when there's something to delete)
  @changes %{
    "String" => ~w(<< concat prepend replace insert clear setbyte []= force_encoding append_as_bytes bytesplice),
    "Array" => ~w(<< push append unshift prepend concat []= pop shift clear replace insert fill delete_if keep_if),
    "Hash" => ~w([]= store delete clear update replace shift delete_if keep_if default= default_proc= compare_by_identity rehash)
  }
  # (without a block these only make an enumerator)
  @with_block ~w(delete_if keep_if select! filter! reject! map! collect! sort_by! transform_values!)
  @closures ~w(block_node lambda_node)
  @scopes ~w(def_node class_node module_node singleton_class_node)

  @doc "a parsed file's statements, with the calls that raise"
  def mark(stmts, src) do
    literals? = Regex.match?(~r/\A(?:\s*#.*\n)*?\s*#.*frozen[_-]string[_-]literal:\s*true/i, src)
    if literals? or String.contains?(src, [".freeze", "Ractor.make_shareable"]), do: stmts |> temporaries(literals?) |> scope(MapSet.new(), literals?), else: stmts
  end

  # node: a scope's body (a method's, a block's, a file's); outer: the variables
  # a block sees of the scopes it's in
  defp scope(node, outer, lits?) do
    own = node |> writes(false, []) |> Enum.map(&elem(&1, 0)) |> Enum.reject(&(&1 in outer)) |> Enum.uniq()
    all = node |> writes(true, []) |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    once =
      for name <- own, [value] <- [all[name]], {class, frozen?} <- [literal(value, lits?)], into: %{}, do: {name, {class, frozen?}}

    {always, later} = Enum.split_with(once, fn {_, {_, frozen?}} -> frozen? end)
    node = if always == [], do: node, else: raising(node, Map.new(always))
    later = Map.new(later, fn {n, {c, _}} -> {n, {c, true}} end)
    node = if later == %{}, do: node, else: after_freeze(node, later)
    inner(node, MapSet.union(outer, MapSet.new(own)), lits?)
  end

  # the scopes inside this one
  defp inner(%{"type" => t} = n, _, lits?) when t in @scopes, do: Map.new(n, fn {k, v} -> {k, if(k == "body", do: scope(v, MapSet.new(), lits?), else: v)} end)

  defp inner(%{"type" => t} = n, outer, lits?) when t in @closures do
    params = for {name, _} <- writes(n["parameters"], true, []), do: name
    Map.new(n, fn {k, v} -> {k, if(k == "body", do: scope(v, MapSet.union(outer, MapSet.new(params)), lits?), else: v)} end)
  end

  defp inner(%{} = n, outer, lits?), do: Map.new(n, fn {k, v} -> {k, inner(v, outer, lits?)} end)
  defp inner(l, outer, lits?) when is_list(l), do: Enum.map(l, &inner(&1, outer, lits?))
  defp inner(x, _, _), do: x

  # [{variable, the value a plain assignment gives it, or nil}] (deep?: in blocks too)
  defp writes(%{"type" => t}, _, acc) when t in @scopes, do: acc
  defp writes(%{"type" => t}, false, acc) when t in @closures, do: acc

  defp writes(%{"type" => "local_variable_write_node", "name" => n, "value" => v}, deep?, acc), do: writes(v, deep?, [{n, v} | acc])

  defp writes(%{"type" => t, "name" => n} = node, deep?, acc) when is_binary(n) do
    write? = (String.starts_with?(t, "local_variable_") and t != "local_variable_read_node") or String.ends_with?(t, "parameter_node")
    writes(Map.values(node), deep?, if(write?, do: [{n, nil} | acc], else: acc))
  end

  defp writes(%{} = node, deep?, acc), do: writes(Map.values(node), deep?, acc)
  defp writes(l, deep?, acc) when is_list(l), do: Enum.reduce(l, acc, &writes(&1, deep?, &2))
  defp writes(_, _, acc), do: acc

  # {its class, whether it's frozen: false, true, or :ractor, by Ractor.make_shareable, unless that's a Ractor of the
  # program's own, which another file may have: then Desugar takes the call back (own_ractors)}
  defp literal(%{"type" => "call_node", "name" => "freeze", "receiver" => %{} = r, "arguments" => nil, "block" => nil}, lits?) do
    with {class, _} <- literal(r, lits?), do: {class, true}
  end

  # (`.freeze` to Desugar)
  defp literal(%{"type" => "call_node", "name" => "make_shareable", "receiver" => %{"type" => "constant_read_node", "name" => "Ractor"}, "arguments" => %{"arguments" => [x]}}, lits?) do
    with {class, _} <- literal(x, lits?), do: {class, :ractor}
  end

  defp literal(%{"type" => "string_node"}, lits?), do: {"String", lits?}
  defp literal(%{"type" => "interpolated_string_node"}, _), do: {"String", false}
  defp literal(%{"type" => "array_node"}, _), do: {"Array", false}
  defp literal(%{"type" => "hash_node"}, _), do: {"Hash", false}
  defp literal(_, _), do: nil

  # `a.freeze`, a statement: what follows it in the same body
  defp after_freeze(%{"type" => t} = n, _) when t in @scopes, do: n

  defp after_freeze(%{"type" => "statements_node", "body" => body} = n, vars) when is_list(body) do
    {body, _} =
      Enum.map_reduce(body, %{}, fn s, frozen ->
        s = if frozen == %{}, do: s, else: raising(s, frozen)

        case s do
          %{"type" => "call_node", "name" => "freeze", "arguments" => nil, "receiver" => %{"type" => "local_variable_read_node", "name" => v}} when is_map_key(vars, v) ->
            {s, Map.put(frozen, v, vars[v])}

          _ ->
            {after_freeze(s, vars), frozen}
        end
      end)

    %{n | "body" => body}
  end

  defp after_freeze(%{} = n, vars), do: Map.new(n, fn {k, v} -> {k, after_freeze(v, vars)} end)
  defp after_freeze(l, vars) when is_list(l), do: Enum.map(l, &after_freeze(&1, vars))
  defp after_freeze(x, _), do: x

  # vars: %{name => {class, how}}, frozen wherever they're read in node
  defp raising(%{"type" => t} = n, _) when t in @scopes, do: n

  defp raising(%{"type" => t, "receiver" => %{"type" => "local_variable_read_node", "name" => v} = r} = n, vars)
       when is_map_key(vars, v) and t in ["call_node", "index_operator_write_node"] do
    {class, how} = vars[v]
    if changes?(class, n), do: error(n, r, how), else: Map.new(n, fn {k, x} -> {k, raising(x, vars)} end)
  end

  defp raising(%{} = n, vars), do: Map.new(n, fn {k, v} -> {k, raising(v, vars)} end)
  defp raising(l, vars) when is_list(l), do: Enum.map(l, &raising(&1, vars))
  defp raising(x, _), do: x

  # `"abc".freeze.upcase!`
  defp temporaries(%{"type" => "call_node", "receiver" => %{} = r} = n, lits?) do
    case literal(r, lits?) do
      {class, how} when how != false -> if changes?(class, n), do: error(n, r, how), else: each_part(n, lits?)
      _ -> each_part(n, lits?)
    end
  end

  # (a constant's string: `T << x` in a method raises, Compiler.const_lits)
  defp temporaries(%{"type" => "constant_write_node", "value" => %{"type" => "string_node"} = v} = n, true), do: %{n | "value" => Map.put(v, "__frozen", true)}
  defp temporaries(%{} = n, lits?), do: each_part(n, lits?)
  defp temporaries(l, lits?) when is_list(l), do: Enum.map(l, &temporaries(&1, lits?))
  defp temporaries(x, _), do: x
  defp each_part(n, lits?), do: Map.new(n, fn {k, v} -> {k, temporaries(v, lits?)} end)

  # `a.send(:push, 1)` is a.push(1)
  defp changes?(class, %{"type" => "call_node", "name" => send, "arguments" => %{"arguments" => [%{"type" => t, "unescaped" => m} | _]}} = n)
       when send in ["send", "public_send", "__send__"] and t in ["symbol_node", "string_node"],
       do: changes?(class, %{n | "name" => m, "arguments" => nil})

  defp changes?(class, n) do
    m = if n["type"] == "call_node", do: n["name"], else: "[]="

    # (scrub! leaves a valid string alone, frozen or not)
    (n["block"] != nil or m not in @with_block) and m != "scrub!" and
      (m in @changes[class] or (String.ends_with?(m, "!") and m != "!" and MethodTables.responds?(class, m) == true))
  end

  # the call that raises, for n on receiver r (RT.frozen_error)
  defp error(n, r, :ractor), do: n |> error(r, true) |> Map.put("__was", n)

  defp error(n, r, true) do
    m = if n["type"] == "call_node", do: n["name"], else: "[]="
    args = [r, %{"type" => "string_node", "unescaped" => m, "line" => n["line"]}]

    %{"type" => "call_node", "receiver" => nil, "name" => "__rubeam_frozen", "block" => nil, "safe_navigation" => false, "line" => n["line"],
      "arguments" => %{"type" => "arguments_node", "arguments" => args, "line" => n["line"]}}
  end
end
