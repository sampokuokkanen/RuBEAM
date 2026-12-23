defmodule Corundum.Compiler.Types do
  @moduledoc """
  Types for codegen. Lattice: :bottom < {:int, :float, :str, :bool} < :any.

  `infer/4` is a flow-insensitive, per-scope fixpoint over local assignments:
  `i = 0; ...; i += 1` makes `i` an :int, so `i + 1` compiles to a raw BEAM add.
  It is sound because a var is only typed if its *first* assignment is a
  top-level statement of the scope (so it can't be read as nil-before-assignment
  through a branch), and arithmetic on these primitives is closed.

  Signatures come from rbs-inline style comments: `#: (Integer, String) -> bool`.
  """

  @arith ~w(+ - * / %)
  @cmp ~w(< > <= >= == !=)

  # ------------------------------------------------------------------
  # Signatures
  # ------------------------------------------------------------------

  def parse_sig(nil), do: nil

  def parse_sig(raw) do
    # (a block's own signature, `(String) ?{ () -> void } -> bool`, isn't checked)
    plain = raw |> String.trim() |> then(&Regex.replace(~r/\)\s*\??\{[^{}]*\}\s*->/, &1, ") ->", global: false))

    case Regex.run(~r/^\((.*)\)\s*->\s*(.+)$/s, plain) do
      [_, args, ret] ->
        params = args |> split_top() |> Enum.reject(&(&1 == "")) |> Enum.map(&param_type/1)
        {params, parse_type(ret), String.trim(raw)}

      _ ->
        nil
    end
  end

  defp param_type(p) do
    p = p |> String.trim() |> String.trim_leading("?")

    # "Integer n" -> "Integer"; keyword params "name: T" are left untyped
    cond do
      Regex.match?(~r/^[a-z_]\w*:/, p) -> :any
      true -> p |> String.replace(~r/\s+[a-z_]\w*$/, "") |> parse_type()
    end
  end

  def parse_type(t) do
    t = String.trim(t)

    case split_top(t, "|") do
      [_, _ | _] = alts ->
        {:union, Enum.map(alts, &parse_type/1)}

      [single] ->
        cond do
          String.ends_with?(single, "?") -> {:union, [parse_type(String.trim_trailing(single, "?")), :nil]}
          true -> atom_type(single)
        end
    end
  end

  defp atom_type(t) do
    base = t |> String.split("[", parts: 2) |> hd() |> String.trim()

    case base do
      "Integer" -> :int
      "Float" -> :float
      "Numeric" -> :num
      "String" -> :str
      "Symbol" -> :sym
      b when b in ["bool", "boolish", "TrueClass", "FalseClass"] -> :bool
      b when b in ["nil", "NilClass"] -> :nil
      "Array" -> :array
      "Hash" -> :hash
      "Proc" -> :proc
      b when b in ["untyped", "void", "top", "Object", "BasicObject"] -> :any
      "^" <> _ -> :proc
      <<c, _::binary>> = name when c in ?A..?Z -> {:class, name}
      _ -> :any
    end
  end

  defp split_top(s, sep \\ ",") do
    {parts, cur, _} =
      s
      |> String.graphemes()
      |> Enum.reduce({[], "", 0}, fn ch, {parts, cur, d} ->
        cond do
          ch in ["[", "("] -> {parts, cur <> ch, d + 1}
          ch in ["]", ")"] -> {parts, cur <> ch, d - 1}
          ch == sep and d == 0 -> {[String.trim(cur) | parts], "", d}
          true -> {parts, cur <> ch, d}
        end
      end)

    Enum.reverse([String.trim(cur) | parts])
  end

  @doc "Codegen-relevant scalar type of a signature type."
  def scalar(:int), do: :int
  def scalar(:float), do: :float
  def scalar(:str), do: :str
  def scalar(:bool), do: :bool
  def scalar(_), do: :any

  @doc "Guard expression (quoted) checking `q` against a signature type."
  def guard(:any, _q, _subs), do: true
  def guard(:int, q, _), do: quote(do: is_integer(unquote(q)))
  def guard(:float, q, _), do: quote(do: is_float(unquote(q)))
  def guard(:num, q, _), do: quote(do: is_number(unquote(q)))
  def guard(:str, q, _), do: quote(do: is_binary(unquote(q)))
  def guard(:bool, q, _), do: quote(do: is_boolean(unquote(q)))
  def guard(:nil, q, _), do: quote(do: is_nil(unquote(q)))
  # vec-mode locals may pass a vec ({:vt, _} / {:pv, ...}) straight to an Array parameter
  def guard(:array, q, _), do: quote(do: is_list(unquote(q)) or (is_tuple(unquote(q)) and elem(unquote(q), 0) in [:pv, :vt]))
  def guard(:proc, q, _), do: quote(do: is_function(unquote(q)) or is_tuple(unquote(q)) or is_map(unquote(q)))

  def guard(:sym, q, _),
    do: quote(do: is_tuple(unquote(q)) and tuple_size(unquote(q)) == 2 and elem(unquote(q), 0) == :sym)

  def guard(:hash, q, _),
    do: quote(do: is_tuple(unquote(q)) and ((tuple_size(unquote(q)) == 2 and elem(unquote(q), 0) == :hash) or (tuple_size(unquote(q)) == 3 and elem(unquote(q), 0) == :mhash)))

  def guard({:class, c}, q, subs) do
    names = subs.(c)
    quote(do: is_struct(unquote(q), Corundum.Obj) and :erlang.map_get(:class, unquote(q)) in unquote(names))
  end

  def guard({:union, ts}, q, subs) do
    ts |> Enum.map(&guard(&1, q, subs)) |> Enum.reduce(fn g, acc -> quote(do: unquote(acc) or unquote(g)) end)
  end

  # ------------------------------------------------------------------
  # Inference
  # ------------------------------------------------------------------

  @doc """
  Infer local types for a scope. `stmts` is the scope's top-level statement list,
  `fixed` are known types (params from signatures, captured outer locals).
  `rets` maps top-level method names to declared return types.
  """
  def infer(stmts, fixed, rets) do
    assigns = Enum.reduce(stmts, %{}, &collect/2)
    definite = definite(stmts)

    init = Map.merge(Map.new(Map.keys(assigns), &{&1, :bottom}), fixed)
    types = fix(assigns, init, fixed, rets, 0)

    Map.new(types, fn {k, t} ->
      cond do
        Map.has_key?(fixed, k) -> {k, t}
        t == :bottom or k not in definite -> {k, :any}
        true -> {k, t}
      end
    end)
  end

  defp fix(assigns, types, fixed, rets, n) do
    new =
      Enum.reduce(assigns, types, fn {name, rhss}, acc ->
        if Map.has_key?(fixed, name) do
          acc
        else
          t = Enum.reduce(rhss, :bottom, fn rhs, t -> join(t, rhs_type(rhs, name, types, rets)) end)
          Map.put(acc, name, t)
        end
      end)

    cond do
      new == types -> new
      n > 20 -> Map.new(new, fn {k, v} -> {k, if(Map.has_key?(fixed, k), do: v, else: :any)} end)
      true -> fix(assigns, new, fixed, rets, n + 1)
    end
  end

  defp rhs_type({:expr, node}, _name, types, rets), do: ty(node, types, rets)

  defp rhs_type({:op, op, node}, name, types, rets),
    do: binop_type(op, Map.get(types, name, :any), ty(node, types, rets))

  defp rhs_type(:any, _, _, _), do: :any

  def join(:bottom, t), do: t
  def join(t, :bottom), do: t
  def join(t, t), do: t
  def join(_, _), do: :any

  @doc "Type of an expression given local types."
  def ty(nil, _, _), do: :any
  def ty(%{"type" => "integer_node"}, _, _), do: :int
  def ty(%{"type" => "float_node"}, _, _), do: :float
  def ty(%{"type" => t}, _, _) when t in ["string_node", "interpolated_string_node"], do: :str
  def ty(%{"type" => t}, _, _) when t in ["true_node", "false_node"], do: :bool
  def ty(%{"type" => "array_node"}, _, _), do: :array
  def ty(%{"type" => "hash_node"}, _, _), do: :hash
  def ty(%{"type" => t}, _, _) when t in ["symbol_node", "interpolated_symbol_node"], do: :sym
  def ty(%{"type" => t}, _, _) when t in ["nil_node", "range_node", "lambda_node"], do: :other
  def ty(%{"type" => "local_variable_read_node", "name" => n}, types, _), do: Map.get(types, n, :any)

  def ty(%{"type" => "parentheses_node", "body" => %{"body" => body}}, types, rets) when body != [],
    do: ty(List.last(body), types, rets)

  def ty(%{"type" => "call_node", "receiver" => l, "name" => op, "arguments" => %{"arguments" => [r]}, "block" => nil}, types, rets)
      when l != nil and (op in @arith or op in @cmp),
      do: if(op == "/" and zero_literal?(r), do: :any, else: binop_type(op, ty(l, types, rets), ty(r, types, rets)))

  def ty(%{"type" => "call_node", "receiver" => r, "name" => "-@", "arguments" => nil}, types, rets) when r != nil do
    case ty(r, types, rets) do
      t when t in [:int, :float, :bottom] -> t
      _ -> :any
    end
  end

  def ty(%{"type" => "call_node", "receiver" => r, "name" => "!"}, _, _) when r != nil, do: :bool

  def ty(%{"type" => "call_node", "receiver" => nil, "name" => n}, _types, rets) do
    case Map.get(rets, n) do
      nil -> :any
      t -> scalar(t)
    end
  end

  def ty(%{"type" => "if_node", "statements" => %{"body" => a}, "subsequent" => %{"type" => "else_node", "statements" => %{"body" => b}}}, types, rets)
      when a != [] and b != [],
      do: join(ty(List.last(a), types, rets), ty(List.last(b), types, rets))

  def ty(_, _, _), do: :any

  # `1 / 0.0`, `0.0 / 0.0` spell Infinity and NaN, which aren't BEAM floats: not compiled as one
  def zero_literal?(%{"type" => t, "value" => v}) when t in ["float_node", "integer_node"], do: v == 0
  def zero_literal?(_), do: false

  def binop_type(op, a, b) do
    cond do
      a == :bottom or b == :bottom -> :bottom
      op in @arith and a == :int and b == :int -> :int
      op in ~w(+ - * /) and a in [:int, :float] and b in [:int, :float] -> :float
      op == "+" and a == :str and b == :str -> :str
      op in @cmp and a in [:int, :float] and b in [:int, :float] -> :bool
      op in ["==", "!="] and a == b and a in [:str, :bool] -> :bool
      true -> :any
    end
  end

  # Assignments within a scope (not descending into nested scopes).
  @scopes ~w(def_node class_node module_node block_node lambda_node)

  # Blocks of builtin iterators may be compiled as loops that rebind outer
  # locals, so their assignments count for the enclosing scope.
  @iterators ~w(times upto downto each each_with_index each_char each_index reverse_each each_key each_value each_pair)
  def iterators, do: @iterators

  defp collect(%{"type" => "call_node", "name" => n, "block" => %{"type" => "block_node", "body" => b}} = node, acc)
       when n in @iterators do
    acc = node |> Map.delete("block") |> children() |> Enum.reduce(acc, &collect/2)
    collect(b, acc)
  end

  defp collect(%{"type" => t}, acc) when t in @scopes, do: acc

  defp collect(%{"type" => "local_variable_write_node", "name" => n, "value" => v} = node, acc),
    do: node |> children() |> Enum.reduce(add(acc, n, {:expr, v}), &collect/2)

  defp collect(%{"type" => "local_variable_operator_write_node", "name" => n, "binary_operator" => op, "value" => v} = node, acc),
    do: node |> children() |> Enum.reduce(add(acc, n, {:op, op, v}), &collect/2)

  defp collect(%{"type" => t, "name" => n} = node, acc)
       when t in ~w(local_variable_or_write_node local_variable_and_write_node local_variable_target_node),
       do: node |> children() |> Enum.reduce(add(acc, n, :any), &collect/2)

  defp collect(%{} = node, acc), do: node |> children() |> Enum.reduce(acc, &collect/2)
  defp collect(_, acc), do: acc

  defp add(acc, n, rhs), do: Map.update(acc, n, [rhs], &[rhs | &1])

  def children(%{} = node) do
    Enum.flat_map(node, fn
      {_k, %{"type" => _} = c} -> [c]
      {_k, list} when is_list(list) -> Enum.filter(list, &match?(%{"type" => _}, &1))
      _ -> []
    end)
  end

  defp definite(stmts) do
    {defs, _} =
      Enum.reduce(stmts, {MapSet.new(), MapSet.new()}, fn s, {defs, seen} ->
        defs =
          case s do
            %{"type" => t, "name" => n} when t in ["local_variable_write_node", "local_variable_operator_write_node"] ->
              if MapSet.member?(seen, n), do: defs, else: MapSet.put(defs, n)

            _ ->
              defs
          end

        seen = s |> List.wrap() |> Enum.reduce(%{}, &collect/2) |> Map.keys() |> MapSet.new() |> MapSet.union(seen)
        {defs, seen}
      end)

    defs
  end
end
