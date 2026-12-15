defmodule Corundum.PVec do
  @moduledoc """
  Persistent vector: a 32-way radix tree of tuples (Clojure-style), the large
  form of a vec-mode array.

      {:pv, size, shift, root}

  Leaves hold values; internal nodes hold up to 32 children. Index `i` takes
  child `(i >>> shift) &&& 31` at each level. A read is 2–3 `elem` calls for
  arrays up to 32k elements; a write copies one 32-tuple per level.

  The shape is canonical (filled left to right, `shift` the smallest that fits
  `size`), so equal contents give equal terms.
  """
  import Bitwise

  @mask 31

  def new, do: {:pv, 0, 0, {}}

  def size({:pv, n, _, _}), do: n

  @doc "Element `i`, for 0 <= i < size."
  def get({:pv, _, 0, root}, i), do: elem(root, i)
  def get({:pv, _, 5, root}, i), do: elem(elem(root, i >>> 5), i &&& @mask)
  def get({:pv, _, 10, root}, i), do: elem(elem(elem(root, i >>> 10), i >>> 5 &&& @mask), i &&& @mask)
  def get({:pv, _, shift, root}, i), do: walk(root, shift, i)

  defp walk(node, 0, i), do: elem(node, i &&& @mask)
  defp walk(node, s, i), do: walk(elem(node, i >>> s &&& @mask), s - 5, i)

  @doc "Replace element `i`, for 0 <= i < size."
  def set({:pv, n, 5, root}, i, v) do
    c = i >>> 5
    {:pv, n, 5, put_elem(root, c, put_elem(elem(root, c), i &&& @mask, v))}
  end

  def set({:pv, n, shift, root}, i, v), do: {:pv, n, shift, put(root, shift, i, v)}

  defp put(node, 0, i, v), do: put_elem(node, i &&& @mask, v)

  defp put(node, s, i, v) do
    c = i >>> s &&& @mask
    put_elem(node, c, put(elem(node, c), s - 5, i, v))
  end

  @doc "Set element `i` for any i >= 0; positions past the end are padded with nil."
  def set_any({:pv, n, _, _} = pv, i, v) when i < n, do: set(pv, i, v)
  def set_any({:pv, n, _, _} = pv, i, v) when i == n, do: push(pv, v)
  def set_any(pv, i, v), do: pv |> push(nil) |> set_any(i, v)

  def push({:pv, n, shift, root}, v) do
    if n == 1 <<< (shift + 5) do
      # root is full: grow a level
      {:pv, n + 1, shift + 5, {root, path(shift, v)}}
    else
      {:pv, n + 1, shift, ins(root, shift, n, v)}
    end
  end

  defp path(0, v), do: {v}
  defp path(s, v), do: {path(s - 5, v)}

  defp ins(node, 0, _i, v), do: :erlang.append_element(node, v)

  defp ins(node, s, i, v) do
    c = i >>> s &&& @mask

    if c == tuple_size(node),
      do: :erlang.append_element(node, path(s - 5, v)),
      else: put_elem(node, c, ins(elem(node, c), s - 5, i, v))
  end

  @doc "-> {last, rest}; size must be > 0."
  def pop({:pv, n, shift, root} = pv) do
    last = get(pv, n - 1)
    root = del(root, shift)

    if shift > 0 and tuple_size(root) == 1,
      do: {last, {:pv, n - 1, shift - 5, elem(root, 0)}},
      else: {last, {:pv, n - 1, shift, root}}
  end

  defp del(node, 0), do: :erlang.delete_element(tuple_size(node), node)

  defp del(node, s) do
    k = tuple_size(node)
    child = del(elem(node, k - 1), s - 5)

    if tuple_size(child) == 0,
      do: :erlang.delete_element(k, node),
      else: put_elem(node, k - 1, child)
  end

  def from_list([]), do: new()

  def from_list(l) do
    {root, shift} = build(chunk(l), 0)
    {:pv, length(l), shift, root}
  end

  defp build([one], s), do: {one, s}
  defp build(nodes, s), do: build(chunk(nodes), s + 5)

  defp chunk(l), do: l |> Enum.chunk_every(32) |> Enum.map(&List.to_tuple/1)

  def to_list({:pv, _, shift, root}), do: flat(root, shift, [])

  defp flat(node, 0, acc), do: Tuple.to_list(node) ++ acc
  defp flat(node, s, acc), do: List.foldr(Tuple.to_list(node), acc, &flat(&1, s - 5, &2))
end
