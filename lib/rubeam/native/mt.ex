defmodule RuBEAM.Native.Mt do
  @moduledoc """
  `Random.new(seed)`: MT19937, the algorithm of Ruby's Random, so that a seed gives Ruby's
  numbers (Sentry samples by a trace's id, tests shuffle by a seed).

  The state is an array of atomics: 624 words and how many have been drawn. It's changed in
  place, as Ruby's is: every copy of the Random is the same generator, in any thread.
  """
  import Bitwise
  alias RuBEAM.{RubyError, Values}

  @n 624
  @m 397
  @drawn @n + 1
  @mask 0xFFFFFFFF

  # init_genrand(19650218), where init_by_array starts from
  @base (Enum.scan(1..(@n - 1), 19_650_218, fn i, prev -> 1_812_433_253 * bxor(prev, prev >>> 30) + i &&& @mask end))

  def new(seed) do
    st = :atomics.new(@drawn, signed: false)

    case words(abs(seed), []) do
      [one] when abs(seed) <= @mask -> fill(st, [one | Enum.scan(1..(@n - 1), one, fn i, prev -> 1_812_433_253 * bxor(prev, prev >>> 30) + i &&& @mask end)], 1)
      key ->
        fill(st, [19_650_218 | @base], 1)
        by_array(st, List.to_tuple(key))
    end

    st
  end

  def copy(st) do
    new = :atomics.new(@drawn, signed: false)
    for i <- 1..@drawn, do: :atomics.put(new, i, :atomics.get(st, i))
    new
  end

  def same(a, b), do: Enum.all?(1..@drawn, &(:atomics.get(a, &1) == :atomics.get(b, &1)))

  # (the lowest word first. Ruby leaves out a highest one that's 1, its own guard for a leading zero)
  defp words(1, [_ | _] = acc), do: Enum.reverse(acc)
  defp words(n, acc) when n <= @mask, do: Enum.reverse([n | acc])
  defp words(n, acc), do: words(n >>> 32, [n &&& @mask | acc])

  defp fill(_, [], _), do: :ok
  defp fill(st, [w | rest], i), do: (:atomics.put(st, i, w); fill(st, rest, i + 1))

  defp by_array(st, key) do
    len = tuple_size(key)

    {i, prev} =
      Enum.reduce(0..(max(@n, len) - 1), {1, :atomics.get(st, 1)}, fn k, {i, prev} ->
        j = rem(k, len)
        step(st, i, bxor(:atomics.get(st, i + 1), times(bxor(prev, prev >>> 30), 1_664_525)) + elem(key, j) + j)
      end)

    Enum.reduce(1..(@n - 1), {i, prev}, fn _, {i, prev} ->
      step(st, i, bxor(:atomics.get(st, i + 1), times(bxor(prev, prev >>> 30), 1_566_083_941)) - i)
    end)

    :atomics.put(st, 1, 0x80000000)
  end

  defp step(st, i, v) do
    v = v &&& @mask
    :atomics.put(st, i + 1, v)
    if i == @n - 1, do: (:atomics.put(st, 1, v); {1, v}), else: {i + 1, v}
  end

  # (in halves: the whole product doesn't fit in a small integer)
  defp times(a, b), do: (((a >>> 16) * b &&& 0xFFFF) <<< 16) + (a &&& 0xFFFF) * b &&& @mask

  # The next 32 bits. (Ruby makes 624 words at a time; one at a time they're the same)
  defp next(st) do
    i = rem(:atomics.add_get(st, @drawn, 1) - 1, @n)
    y = (:atomics.get(st, i + 1) &&& 0x80000000) ||| (:atomics.get(st, rem(i + 1, @n) + 1) &&& 0x7FFFFFFF)
    y = bxor(bxor(:atomics.get(st, rem(i + @m, @n) + 1), y >>> 1), if((y &&& 1) == 1, do: 0x9908B0DF, else: 0))
    :atomics.put(st, i + 1, y)
    y = bxor(y, y >>> 11)
    y = bxor(y, y <<< 7 &&& 0x9D2C5680)
    y = bxor(y, y <<< 15 &&& 0xEFC60000)
    bxor(y, y >>> 18)
  end

  def real(st) do
    a = next(st) >>> 5
    b = next(st) >>> 6
    (a * 67_108_864 + b) / 9_007_199_254_740_992
  end

  # both ends included (1.0..2.0)
  defp real_to(st) do
    x = next(st) <<< 32
    x = x ||| next(st)
    ((x * ((1 <<< 53) ||| 1)) >>> 64) / 9_007_199_254_740_992
  end

  @doc "`rand(n)`: below n; within a range; `strict` raises for what isn't a limit, which `random_number` takes as none"
  def rand(st, n, _) when is_integer(n) and n > 0, do: up_to(st, n - 1)
  def rand(st, n, _) when is_float(n) and n > 0, do: real(st) * n

  def rand(_, n, _) when n in [:infinity, :neg_infinity, {:nan}], do: RubyError.raise!("Errno::EDOM", "Numerical argument out of domain")
  def rand(_, {:range, a, b, _}, _) when (a == nil or b == nil), do: RubyError.raise!("Errno::EDOM", "Numerical argument out of domain")

  def rand(st, {:range, a, b, ex} = r, strict) when is_integer(a) and is_integer(b) do
    top = b - a - if(ex, do: 1, else: 0)
    if top < 0, do: none(st, r, strict), else: a + up_to(st, top)
  end

  def rand(st, {:range, a, b, ex} = r, strict) when is_number(a) and is_number(b) do
    cond do
      b < a or (ex and a == b) -> none(st, r, strict)
      ex -> real(st) * (b - a) + a
      true -> real_to(st) * (b - a) + a
    end
  end

  def rand(st, n, strict) when is_number(n) or n == nil or elem(n, 0) == :range, do: none(st, n, strict)
  def rand(_, n, _), do: RubyError.raise!("TypeError", "no implicit conversion of #{Values.class_of(n)} into Integer")

  defp none(st, _, false), do: real(st)
  defp none(_, {:range, a, b, ex}, _), do: RubyError.raise!("ArgumentError", "invalid argument - #{a}#{if ex, do: "...", else: ".."}#{b}")
  defp none(_, n, _), do: RubyError.raise!("ArgumentError", "invalid argument - #{n}")

  # A number from 0 to limit: random bits, as many as limit has, until they're within it
  defp up_to(_, 0), do: 0
  defp up_to(st, limit) when limit <= 0xFFFFFFFFFFFFFFFF, do: small(st, limit, bits(limit))

  defp up_to(st, limit) do
    [top | _] = lims = limit |> words_of([])

    draw =
      Enum.reduce_while(lims, {0, true, bits(top)}, fn lim, {v, edge, mask} ->
        r = next(st) &&& mask

        cond do
          edge and r > lim -> {:halt, nil}
          true -> {:cont, {(v <<< 32) ||| r, edge and r == lim, @mask}}
        end
      end)

    if draw, do: elem(draw, 0), else: up_to(st, limit)
  end

  defp small(st, limit, mask) when limit <= @mask do
    v = next(st) &&& mask
    if v > limit, do: small(st, limit, mask), else: v
  end

  defp small(st, limit, mask) do
    v = next(st) <<< 32 &&& mask
    v = if v > limit, do: nil, else: (v ||| next(st)) &&& mask
    if v == nil or v > limit, do: small(st, limit, mask), else: v
  end

  # (the highest word first)
  defp words_of(0, acc), do: acc
  defp words_of(n, acc), do: words_of(n >>> 32, [n &&& @mask | acc])

  defp bits(n), do: Enum.reduce([1, 2, 4, 8, 16, 32], n, &(&2 ||| &2 >>> &1))

  def bytes(st, n), do: bytes(st, n, <<>>)
  defp bytes(_, n, acc) when n <= 0, do: acc
  defp bytes(st, n, acc) when n >= 4, do: bytes(st, n - 4, <<acc::binary, next(st)::little-32>>)
  defp bytes(st, n, acc), do: acc <> binary_part(<<next(st)::little-32>>, 0, n)
end
