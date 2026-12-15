defmodule Corundum.Str do
  @moduledoc """
  Ruby string indexing: positions are codepoints, as in Ruby (Elixir's
  `String.at/slice/length` count graphemes and walk the string every call).

  ASCII text — the common case — takes a fast path: when the bytes up to the
  requested position are all < 128, a codepoint index is a byte index and the
  result is a `binary_part` (no copy). The check reads 7 bytes per step.
  """
  import Bitwise

  # 7-byte words: 56 bits always fit a BEAM small integer (64-bit words with the
  # top bit set would be bignums, allocated on every match)
  @hi 0x80808080808080

  @doc "Are the first `k` bytes of `s` ASCII?"
  def ascii_prefix?(s, k), do: ascii?(s, min(k, byte_size(s)))

  # Index loops (`s[i, 1]` for i in 0...n) would rescan the prefix on every call.
  # Long strings are checked whole once; the last few all-ASCII ones are
  # remembered, and a hit costs a size check plus a memcmp per entry.
  defp ascii_upto?(s, k) when byte_size(s) <= 64, do: ascii?(s, min(k, byte_size(s)))

  defp ascii_upto?(s, k) do
    seen = Process.get(:corundum_ascii, [])

    cond do
      s in seen ->
        true

      ascii?(s, byte_size(s)) ->
        # a few entries: diff-style code alternates between two strings
        Process.put(:corundum_ascii, [s | Enum.take(seen, 3)])
        true

      true ->
        ascii?(s, min(k, byte_size(s)))
    end
  end

  defp ascii?(<<w::56, rest::binary>>, k) when k >= 7, do: (w &&& @hi) == 0 and ascii?(rest, k - 7)
  defp ascii?(<<c, rest::binary>>, k) when k > 0, do: c < 128 and ascii?(rest, k - 1)
  defp ascii?(_, _), do: true

  # a string that isn't valid UTF-8 is binary (see Corundum.Encoding): bytes
  def length(s) do
    cond do
      ascii_upto?(s, byte_size(s)) -> byte_size(s)
      String.valid?(s) -> cp_count(s, 0)
      true -> byte_size(s)
    end
  end

  # codepoints = bytes that aren't UTF-8 continuation bytes (0b10xxxxxx)
  defp cp_count(<<c, rest::binary>>, n) when (c &&& 0xC0) == 0x80, do: cp_count(rest, n)
  defp cp_count(<<_, rest::binary>>, n), do: cp_count(rest, n + 1)
  defp cp_count(<<>>, n), do: n

  @doc "`s[i]`"
  def at(s, i) when i >= 0 do
    cond do
      i < byte_size(s) and ascii_upto?(s, i + 1) -> binary_part(s, i, 1)
      not String.valid?(s) -> if i < byte_size(s), do: binary_part(s, i, 1)
      true -> at_cp(s, i)
    end
  end

  def at(s, i) do
    len = __MODULE__.length(s)
    if i + len < 0, do: nil, else: at(s, i + len)
  end

  defp at_cp(s, i) do
    cps = String.to_charlist(s)
    if i < Kernel.length(cps), do: <<Enum.at(cps, i)::utf8>>
  end

  @doc "`s[i, l]`"
  def slice(_s, _i, l) when l < 0, do: nil

  def slice(s, i, l) when i >= 0 do
    size = byte_size(s)

    if i <= size and (ascii_upto?(s, i + l) or not String.valid?(s)) do
      binary_part(s, i, min(l, size - i))
    else
      cps = String.to_charlist(s)
      if i > Kernel.length(cps), do: nil, else: cps |> Enum.drop(i) |> Enum.take(l) |> List.to_string()
    end
  end

  def slice(s, i, l) do
    len = __MODULE__.length(s)
    if i + len < 0, do: nil, else: slice(s, i + len, l)
  end

  @doc """
  Ruby's String#inspect: control characters, line/paragraph separators and
  noncharacters are escaped, bytes that aren't UTF-8 show as `\\xHH`, and
  `#` is escaped before `{`, `$` and `@`; other characters print as they are.
  """
  def inspect(s) do
    if String.valid?(s),
      do: IO.iodata_to_binary([?", insp(s), ?"]),
      else: IO.iodata_to_binary([?", binsp(s), ?"])
  end

  # a binary string: bytes outside printable ASCII show as \xHH; the named
  # escapes and `#{` are as in a UTF-8 string
  defp binsp(<<>>), do: []
  defp binsp(<<?#, c, rest::binary>>) when c in [?{, ?$, ?@], do: ["\\#", c | binsp(rest)]
  defp binsp(<<c, rest::binary>>) when c in [?", ?\\, ?\n, ?\t, ?\r, 27, 7, 8, 11, 12], do: [insp(<<c>>) | binsp(rest)]
  defp binsp(<<c, rest::binary>>) when c >= 0x20 and c < 0x7F, do: [c | binsp(rest)]
  defp binsp(<<c, rest::binary>>), do: ["\\x", c |> Integer.to_string(16) |> String.pad_leading(2, "0") | binsp(rest)]

  defp insp(<<>>), do: []
  defp insp(<<?#, c, rest::binary>>) when c in [?{, ?$, ?@], do: ["\\#", c | insp(rest)]
  defp insp(<<?", rest::binary>>), do: ["\\\"" | insp(rest)]
  defp insp(<<?\\, rest::binary>>), do: ["\\\\" | insp(rest)]
  defp insp(<<?\n, rest::binary>>), do: ["\\n" | insp(rest)]
  defp insp(<<?\t, rest::binary>>), do: ["\\t" | insp(rest)]
  defp insp(<<?\r, rest::binary>>), do: ["\\r" | insp(rest)]
  defp insp(<<27, rest::binary>>), do: ["\\e" | insp(rest)]
  defp insp(<<7, rest::binary>>), do: ["\\a" | insp(rest)]
  defp insp(<<8, rest::binary>>), do: ["\\b" | insp(rest)]
  defp insp(<<11, rest::binary>>), do: ["\\v" | insp(rest)]
  defp insp(<<12, rest::binary>>), do: ["\\f" | insp(rest)]
  defp insp(<<c, rest::binary>>) when c < 0x20 or c == 0x7F, do: [uesc(c) | insp(rest)]
  defp insp(<<c, rest::binary>>) when c < 0x80, do: [c | insp(rest)]

  defp insp(<<c::utf8, rest::binary>>) do
    if c in 0x80..0x9F or c in [0x2028, 0x2029] or c in 0xFDD0..0xFDEF or Bitwise.band(c, 0xFFFE) == 0xFFFE,
      do: [uesc(c) | insp(rest)],
      else: [<<c::utf8>> | insp(rest)]
  end

  defp insp(<<b, rest::binary>>), do: ["\\x", hex2(b) | insp(rest)]

  defp uesc(c) when c > 0xFFFF, do: ["\\u{", Integer.to_string(c, 16), "}"]
  defp uesc(c), do: ["\\u", String.pad_leading(Integer.to_string(c, 16), 4, "0")]
  defp hex2(b), do: String.pad_leading(Integer.to_string(b, 16), 2, "0")


  @doc "String#succ: increment the rightmost alphanumeric, carrying left (\"az\" -> \"ba\", \"zz\" -> \"aaa\")"
  def succ(""), do: ""

  def succ(s) do
    cs = String.to_charlist(s)

    if Enum.any?(cs, &alnum?/1) do
      {rev, carry} = carry_succ(Enum.reverse(cs), [], true, nil)

      case carry do
        nil -> List.to_string(rev)
        {:insert, at, c} -> rev |> List.insert_at(at, c) |> List.to_string()
      end
    else
      List.to_string(Enum.drop(cs, -1) ++ [List.last(cs) + 1])
    end
  end

  # walking from the right: {chars (left to right), nil | {:insert, index, char}}
  defp carry_succ([], acc, true, {idx, c}), do: {acc, {:insert, idx, c}}
  defp carry_succ([], acc, _, _), do: {acc, nil}
  defp carry_succ(rest, acc, false, _), do: {Enum.reverse(rest) ++ acc, nil}

  defp carry_succ([c | rest], acc, true, last) do
    cond do
      not alnum?(c) ->
        carry_succ(rest, [c | acc], true, last)

      true ->
        {n, carried} = bump(c)
        pos = Kernel.length(rest)
        if carried, do: carry_succ(rest, [n | acc], true, {pos, first_of(c)}), else: {Enum.reverse(rest) ++ [n | acc], nil}
    end
  end

  defp bump(?z), do: {?a, true}
  defp bump(?Z), do: {?A, true}
  defp bump(?9), do: {?0, true}
  defp bump(c), do: {c + 1, false}

  defp first_of(c) when c in ?0..?9, do: ?1
  defp first_of(c) when c in ?a..?z, do: ?a
  defp first_of(_), do: ?A

  defp alnum?(c), do: c in ?a..?z or c in ?A..?Z or c in ?0..?9

  @doc "a..b over strings, like String#upto"
  def upto(a, b, excl) do
    case {String.to_charlist(a), String.to_charlist(b)} do
      {[x], [y]} ->
        if y < x, do: [], else: for(c <- x..(if excl, do: y - 1, else: y)//1, c >= x, do: <<c::utf8>>)

      _ when a > b or (excl and a == b) ->
        []

      _ ->
        Stream.iterate(a, &succ/1)
        |> Enum.reduce_while([], fn s, acc ->
          cond do
            String.length(s) > String.length(b) -> {:halt, acc}
            s == b -> {:halt, if(excl, do: acc, else: [s | acc])}
            true -> {:cont, [s | acc]}
          end
        end)
        |> Enum.reverse()
    end
  end
end
