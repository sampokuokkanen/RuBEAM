defmodule RuBEAM.Locals do
  @moduledoc """
  Which local variables a piece of Ruby takes from the code around it.

  A constant's value, a method made by `define_method` with a block and the body of
  `X = Class.new do … end` are compiled as functions of their own. A local variable from
  outside that nobody passes in reads as nil there, with no error, so whoever moves such
  code asks here first.
  """

  @scopes ~w(class_node module_node)
  @blocks ~w(block_node lambda_node)

  @doc "the locals `n` reads or assigns that aren't its own: nor a block's in it"
  def free(n), do: free(n, MapSet.new(), MapSet.new())

  defp free(%{"type" => "def_node"} = d, bound, acc) do
    d |> Map.get("__captures", []) |> Enum.reject(&MapSet.member?(bound, &1)) |> MapSet.new() |> MapSet.union(acc)
  end

  defp free(%{"type" => t} = c, bound, acc) when t in @scopes do
    acc = free(c["superclass"], bound, acc)
    if c["__keyword"], do: acc, else: free(c["body"], MapSet.union(bound, written(c["body"])), acc)
  end

  defp free(%{"type" => t} = b, bound, acc) when t in @blocks,
    do: b |> Map.values() |> free(MapSet.union(bound, bound(b)), acc)

  defp free(%{"type" => "local_variable_" <> _, "name" => x} = n, bound, acc) do
    acc = if MapSet.member?(bound, x) or own_name?(x), do: acc, else: MapSet.put(acc, x)
    free(n["value"], bound, acc)
  end

  defp free(%{} = n, bound, acc), do: n |> Map.values() |> free(bound, acc)
  defp free(l, bound, acc) when is_list(l), do: Enum.reduce(l, acc, &free(&1, bound, &2))
  defp free(_, _, acc), do: acc

  # (a name RuBEAM made up is used only where it's assigned; `_1` is a parameter)
  defp own_name?("__" <> _), do: true
  defp own_name?(<<"_", d>>) when d in ?1..?9, do: true
  defp own_name?(x), do: String.contains?(x, "__own")

  @doc "the locals a block has for itself: its parameters, and what's first assigned in it"
  def bound(b), do: params(b["parameters"], MapSet.new(b["own"] || []))

  # `|a, (b, *c), d = 1|`: every name (not what's in a default: a lambda there has its own)
  defp params(%{"type" => t} = n, acc) do
    acc = if is_binary(n["name"]) and String.ends_with?(t, "_parameter_node"), do: MapSet.put(acc, n["name"]), else: acc
    acc = if is_list(n["__destructure"]), do: MapSet.union(acc, written(n["__destructure"])), else: acc
    n |> Map.drop(["value", "__destructure"]) |> Map.values() |> params(acc)
  end

  defp params(l, acc) when is_list(l), do: Enum.reduce(l, acc, &params/2)
  defp params(_, acc), do: acc

  @doc "every local `n` assigns, outside the blocks and definitions in it"
  def written(n, acc \\ MapSet.new())
  def written(%{"type" => t}, acc) when t in ["def_node", "__q__"] or t in @scopes or t in @blocks, do: acc
  def written(%{"type" => "local_variable_read_node"}, acc), do: acc
  def written(%{"type" => "local_variable_" <> _, "name" => x} = n, acc), do: written(n["value"], MapSet.put(acc, x))
  def written(%{} = n, acc), do: n |> Map.values() |> written(acc)
  def written(l, acc) when is_list(l), do: Enum.reduce(l, acc, &written/2)
  def written(_, acc), do: acc

  @doc "does `n` read or assign a local outside the blocks and definitions in it?"
  def any?(%{"type" => t}) when t in ["def_node", "__q__"] or t in @scopes or t in @blocks, do: false
  def any?(%{"type" => "local_variable_" <> _}), do: true
  def any?(%{} = n), do: n |> Map.values() |> any?()
  def any?(l) when is_list(l), do: Enum.any?(l, &any?/1)
  def any?(_), do: false

  @doc "`n` with each read of a local in `env` (name => constant) a read of that constant"
  def to_consts(n, env) when map_size(env) == 0, do: n

  def to_consts(%{"type" => "def_node"} = d, env) do
    case Map.take(env, Map.get(d, "__captures", [])) do
      env when map_size(env) == 0 -> d
      env -> %{d | "parameters" => to_consts(d["parameters"], env), "body" => to_consts(d["body"], env)}
    end
  end

  def to_consts(%{"type" => t} = c, env) when t in @scopes do
    c = if c["superclass"], do: %{c | "superclass" => to_consts(c["superclass"], env)}, else: c
    if c["__keyword"], do: c, else: Map.put(c, "body", to_consts(c["body"], Map.drop(env, MapSet.to_list(written(c["body"])))))
  end

  def to_consts(%{"type" => t} = b, env) when t in @blocks, do: to_consts_in(b, Map.drop(env, MapSet.to_list(bound(b))))

  def to_consts(%{"type" => "local_variable_read_node", "name" => x} = r, env) when is_map_key(env, x),
    do: %{"type" => "constant_read_node", "name" => env[x], "line" => r["line"]}

  def to_consts(%{} = n, env), do: to_consts_in(n, env)
  def to_consts(l, env) when is_list(l), do: Enum.map(l, &to_consts(&1, env))
  def to_consts(x, _), do: x

  defp to_consts_in(n, env) when is_struct(n) or map_size(env) == 0, do: n
  defp to_consts_in(n, env), do: Map.new(n, fn {k, v} -> {k, to_consts(v, env)} end)
end
