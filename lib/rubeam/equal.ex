defmodule RuBEAM.Equal do
  @moduledoc """
  Whether two values are equal inside a collection: what `[a] == [b]`,
  `include?`, `uniq` and a Hash's keys go by.

  Values with the same contents are equal, which one term comparison says, so
  that's asked first. Only when it says no, and one of them is an object (or
  holds one), is the object's own method asked: two copies of a record differ
  in what they've loaded, and `==` says they're the same.
  """
  alias RuBEAM.Obj
  alias RuBEAM.Interpreter, as: I

  @doc "Ruby's `a == b` (for an element, after `equal?`, as rb_equal)"
  def same?(a, b, _env) when a === b, do: true
  def same?(a, b, env) when is_list(a) and is_list(b), do: same_lists?(a, b, env)
  # (an instance of a class that extends Array)
  def same?(a, %Obj{ivars: %{__value__: b}}, env) when is_list(a) and is_list(b), do: same_lists?(a, b, env)
  # (before `==`, Erlang's: it takes the keys 1 and 1.0 for the same)
  def same?({:hash, _} = a, b, env), do: same_hashes?(a, b, env)
  def same?({k, _, _} = a, b, env) when k in [:dhash, :mhash], do: same_hashes?(a, b, env)
  def same?(a, b, _env) when a == b, do: true
  def same?(%Obj{} = a, b, env), do: RuBEAM.Values.truthy(I.call(a, "==", [b], nil, nil, env))
  # (a String equals a SafeBuffer)
  def same?(a, %Obj{} = b, env) when is_binary(a) or is_number(a), do: RuBEAM.Values.truthy(I.call(a, "==", [b], nil, nil, env))
  def same?(_, _, _), do: false

  defp same_lists?([a | as], [b | bs], env), do: same?(a, b, env) and same_lists?(as, bs, env)
  defp same_lists?([], [], _), do: true
  defp same_lists?(_, _, _), do: false

  defp same_hashes?(a, b, env) do
    with p when p != nil <- pairs(a), q when q != nil <- pairs(b), true <- length(p) == length(q) do
      Enum.sort(p) === Enum.sort(q) or
        (get = RuBEAM.Values.finder(q); Enum.all?(p, fn {k, v} -> case(get.(k), do: ({:ok, w} -> same?(v, w, env); _ -> false)) end))
    else
      _ -> false
    end
  end

  defp pairs({:hash, p}), do: p
  defp pairs({:dhash, p, _}), do: RuBEAM.Values.held(p)
  defp pairs({:mhash, _, _} = h), do: elem(RuBEAM.Values.hn(h), 1)
  # (an instance of a class that extends Hash)
  defp pairs(%Obj{ivars: %{__value__: h}}) when is_tuple(h), do: pairs(h)
  defp pairs(_), do: nil

  @doc "may a key equal another with different contents: an object whose class has its own `eql?` and `hash`, or an Array with one"
  def own?(%Obj{mod: m}) when m != nil, do: RuBEAM.Runtime.exported?(m, :rb_eql?) and RuBEAM.Runtime.exported?(m, :rb_hash)
  def own?([x | t]), do: own?(x) or own?(t)
  def own?(_), do: false

  @doc "Ruby's `a.eql?(b)`"
  def eql?(a, b) when a === b, do: true
  def eql?(%Obj{mod: m} = a, %Obj{} = b) when m != nil, do: own?(a) and RuBEAM.Values.truthy(ask(m, :rb_eql?, "eql?", a, [b]))
  def eql?([a | as], [b | bs]), do: eql?(a, b) and eql?(as, bs)
  # (0.0 and -0.0)
  def eql?(a, b) when is_float(a) and is_float(b), do: a == b
  # (whatever the order of the keys)
  def eql?(a, b) when is_tuple(a) and elem(a, 0) in [:hash, :mhash, :dhash] do
    p = pairs(a)
    q = pairs(b)

    q != nil and length(p) == length(q) and
      (get = RuBEAM.Values.finder(q); Enum.all?(p, fn {k, v} -> case(get.(k), do: ({:ok, w} -> eql?(v, w); _ -> false)) end))
  end

  def eql?(_, _), do: false

  @doc "Ruby's `a.hash`: the same for values that are eql?"
  def code(x), do: if(own?(x), do: :erlang.phash2(coded(x)), else: :erlang.phash2(x))

  defp coded(%Obj{mod: m} = x), do: if(own?(x), do: {:own, ask(m, :rb_hash, "hash", x, [])}, else: x)
  defp coded(l) when is_list(l), do: Enum.map(l, &coded/1)
  defp coded(x), do: x

  # (a name that changes its receiver somewhere answers {value, receiver, arguments})
  defp ask(m, fun, name, x, args) do
    r = apply(m, fun, [x, args, nil, nil])
    if is_map_key(m.__mut__(), name), do: elem(r, 0), else: r
  end

  @doc "the key of `keys` that is eql? to `k` (which none is identical to)"
  def find(keys, k) do
    if own?(k) do
      h = code(k)
      # (as Ruby: eql? is asked only of a key with the same hash)
      Enum.find_value(keys, :error, &(own?(&1) and code(&1) == h and eql?(k, &1) && {:ok, &1}))
    else
      :error
    end
  end

  @doc "is x eql? to one of these"
  def member?(%Obj{ivars: %{__value__: s}} = x, l) when is_binary(s), do: :lists.member(x, l) or :lists.member(s, l)
  def member?(x, l), do: :lists.member(x, l) or (l != [] and own?(x) and Enum.any?(l, &eql?(x, &1)))

  @doc """
  The first key given that is eql? to `k`, for gathering by key in a map
  (`group_by`, `tally`): {key, the keys so far, by hash}
  """
  def first(k, seen) do
    if own?(k) do
      h = code(k)

      case seen do
        %{^h => l} ->
          case Enum.find(l, &eql?(k, &1)) do
            nil -> {k, %{seen | h => [k | l]}}
            k1 -> {k1, seen}
          end

        _ ->
          {k, Map.put(seen, h, [k])}
      end
    else
      {k, seen}
    end
  end
end
