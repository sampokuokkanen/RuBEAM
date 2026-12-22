defmodule Corundum.Regexp.Simple do
  @moduledoc """
  Regexps without groups or alternation, matched without PCRE.

  `:re.run` costs about 250 ns a call before it looks at the subject (OTP 29),
  where CRuby's whole `match?` takes 60. Most regexps a request runs are a
  character class or two with quantifiers and anchors (`/[;,"\\s]/`,
  `/\\A[[:space:]]*\\z/`, `/XMLHttpRequest/i`): those are compiled here into a
  list of items and matched by a backtracking loop over the binary, with the
  same leftmost, greedy-first results PCRE gives. Anything else (groups,
  alternation, `\\b`, `\\p{…}`, most POSIX classes, `/x`) is `nil` here and stays
  on PCRE.

  A match this module can't decide the way PCRE would throws back to PCRE
  (`:fallback`): a non-ASCII character under `/i` (Unicode case folding) and
  invalid UTF-8.

  Items: `{:one, test}`, `{:rep, test, min, max | :inf, greedy?}` and
  `{:assert, :bos | :eos | :eos_nl | :bol | :eol}`. A test is `{:byte, b}`
  (ASCII), `{:char, codepoint}`, `:any` (`.`), `:anyall` (`.` under `/m`) or
  `{:set, ascii, negated?, all_non_ascii?, ranges}`, where `ascii` is a tuple of
  128 booleans with the negation already applied.
  """

  # \s, \d, \w and \h are ASCII-only, as in Ruby (and PCRE without UCP)
  @space [?\t, ?\n, 11, ?\f, ?\r, ?\s]
  @digit Enum.to_list(?0..?9)
  @word Enum.to_list(?a..?z) ++ Enum.to_list(?A..?Z) ++ @digit ++ [?_]
  @hex @digit ++ Enum.to_list(?a..?f) ++ Enum.to_list(?A..?F)
  # [[:space:]] beyond ASCII: U+0085 and \p{Z} (Regexp.posix/1)
  @uspace [{0x85, 0x85}, {0xA0, 0xA0}, {0x1680, 0x1680}, {0x2000, 0x200A}, {0x2028, 0x2029}, {0x202F, 0x202F}, {0x205F, 0x205F}, {0x3000, 0x3000}]

  @doc "the program for a regexp's source and flags, or nil when PCRE must match it"
  def compile(src, flags) do
    with true <- flags |> String.to_charlist() |> Enum.all?(&(&1 in ~c"imo")),
         ci = String.contains?(flags, "i"),
         items when is_list(items) <- seq(src, ci, String.contains?(flags, "m"), []) do
      anchored = match?([{:assert, :bos} | _], items)
      {items, ci, anchored, (not anchored and ((ci and ci_literal(items)) || first_test(items))) || nil}
    else
      _ -> nil
    end
  catch
    :reject -> nil
  end

  # A match starts where its first item matches: a loop over the subject's
  # bytes finds those places, and the whole match is tried only there
  defp first_test([{:one, t} | _]), do: scan_test(t)
  defp first_test([{:rep, t, min, _, _} | _]) when min > 0, do: scan_test(t)
  defp first_test(_), do: nil

  defp scan_test({:byte, b}), do: {:scan, {:byte, b}}
  defp scan_test({:char, _}), do: {:scan, :non_ascii}
  defp scan_test({:set, a, neg, all, ranges}), do: {:scan, {:set, a, neg or all or ranges != []}}
  defp scan_test(_any), do: nil

  # 7 bytes at a time (56 bits: a small integer, where 64 would make bignums):
  # {bits, lowercased literal, 0x20 at each letter}
  defp chunks(<<l::56, lit::binary>>, <<m::56, mask::binary>>), do: [{56, l, m} | chunks(lit, mask)]
  defp chunks(<<>>, <<>>), do: []
  defp chunks(lit, mask), do: [{bit_size(lit), :binary.decode_unsigned(lit), :binary.decode_unsigned(mask)}]

  # /XMLHttpRequest/i: the literal, lowercased
  defp ci_literal(items) do
    with true <- length(items) > 1,
         bytes when is_list(bytes) <-
           Enum.reduce_while(items, [], fn
             {:one, {:byte, b}}, acc -> {:cont, [b | acc]}
             {:one, {:set, a, false, false, []}}, acc -> (case for(c <- 0..127, elem(a, c), do: c) do [u, l] when l == u + 32 and l in ?a..?z -> {:cont, [l | acc]}; _ -> {:halt, nil} end)
             _, _ -> {:halt, nil}
           end) do
      lit = bytes |> Enum.reverse() |> :erlang.list_to_binary()
      mask = for <<c <- lit>>, into: <<>>, do: <<if(c in ?a..?z, do: 32, else: 0)>>
      {:ci_lit, :binary.first(lit), byte_size(lit), chunks(lit, mask)}
    else
      _ -> nil
    end
  end

  @doc "can the regexp match the empty string (then a global match needs PCRE's rules)"
  def can_be_empty?({items, _, _, _}), do: Enum.all?(items, &match?({:assert, _}, &1) or match?({:rep, _, 0, _, _}, &1))

  @doc "first match at byte `offset` or after: [{start, len}], :nomatch, or :fallback"
  def first({items, ci, anchored, finder}, s, offset) do
    cond do
      offset > byte_size(s) -> :nomatch
      anchored -> if offset == 0, do: found(m(items, s, 0, ci), 0), else: :nomatch
      # (under /i, PCRE folds non-ASCII case by Unicode's tables: `K` (Kelvin) is `k`)
      ci and not ascii?(s) -> :fallback
      finder == nil -> search(items, s, offset, ci)
      true -> (<<_::binary-size(^offset), rest::binary>> = s; find(items, rest, s, offset, ci, finder))
    end
  catch
    :fallback -> :fallback
  end

  defp found(:no, _start), do: :nomatch
  defp found(stop, start), do: [{start, stop - start}]

  defp find(items, rest, s, pos, ci, {:ci_lit, l, len, chunks} = how) do
    case ci_next(rest, l, pos) do
      :none ->
        :nomatch

      {at, after_} ->
        if at + len <= byte_size(s) and ci_eq?(chunks, binary_part(s, at, len)),
          do: [{at, len}],
          else: find(items, after_, s, at + 1, ci, how)
    end
  end

  defp find(items, rest, s, pos, ci, {:scan, t} = how) do
    case next(rest, t, pos) do
      :none ->
        :nomatch

      {at, after_} ->
        case m(items, s, at, ci) do
          :no -> find(items, after_, s, at + 1, ci, how)
          stop -> [{at, stop - at}]
        end
    end
  end

  # (the subject is ASCII: a /i literal checked it)
  defp ci_next(<<c, r::binary>>, l, pos) do
    if c == l or (c in ?A..?Z and Bitwise.bor(c, 32) == l), do: {pos, r}, else: ci_next(r, l, pos + 1)
  end

  defp ci_next(<<>>, _l, _pos), do: :none

  # (a letter's case bit set, the rest left: equal only to the same letter or
  # its capital)
  defp ci_eq?([{bits, l, m} | more], bin) do
    <<w::size(^bits), r::binary>> = bin
    Bitwise.bor(w, m) == l and ci_eq?(more, r)
  end

  defp ci_eq?([], <<>>), do: true

  # the next byte where the first item may match: {its position, the bytes
  # after it}. Only a character's first byte can start one (>= 0xC0)
  defp next(rest, {:byte, b}, pos), do: next_byte(rest, b, pos)
  defp next(rest, {:set, a, non_ascii}, pos), do: next_set(rest, a, non_ascii, pos)
  defp next(rest, :non_ascii, pos), do: next_non_ascii(rest, pos)

  defp next_byte(<<b, r::binary>>, b, pos), do: {pos, r}
  defp next_byte(<<_, r::binary>>, b, pos), do: next_byte(r, b, pos + 1)
  defp next_byte(<<>>, _b, _pos), do: :none

  defp next_set(<<c, r::binary>>, a, non_ascii, pos) when c < 128 do
    if elem(a, c), do: {pos, r}, else: next_set(r, a, non_ascii, pos + 1)
  end

  defp next_set(<<c, r::binary>>, _a, true, pos) when c >= 0xC0, do: {pos, r}
  defp next_set(<<_, r::binary>>, a, non_ascii, pos), do: next_set(r, a, non_ascii, pos + 1)
  defp next_set(<<>>, _a, _non_ascii, _pos), do: :none

  defp next_non_ascii(<<c, r::binary>>, pos) when c >= 0xC0, do: {pos, r}
  defp next_non_ascii(<<_, r::binary>>, pos), do: next_non_ascii(r, pos + 1)
  defp next_non_ascii(<<>>, _pos), do: :none

  defp search(items, s, pos, ci) do
    case m(items, s, pos, ci) do
      :no -> if pos >= byte_size(s), do: :nomatch, else: search(items, s, pos + width(s, pos), ci)
      stop -> [{pos, stop - pos}]
    end
  end

  defp ascii?(<<w::56, r::binary>>), do: Bitwise.band(w, 0x80808080808080) == 0 and ascii?(r)
  defp ascii?(<<c, r::binary>>), do: c < 128 and ascii?(r)
  defp ascii?(<<>>), do: true

  # bytes of the character at pos (a valid one: PCRE raises on invalid UTF-8)
  defp width(s, pos) do
    if :binary.at(s, pos) < 128 do
      1
    else
      case s do
        <<_::binary-size(^pos), c::utf8, _::binary>> -> byte_size(<<c::utf8>>)
        _ -> throw(:fallback)
      end
    end
  end

  # --- matching: the position after the match, or :no

  defp m([], _s, pos, _ci), do: pos

  defp m([{:one, t} | more], s, pos, ci) do
    case step(t, s, pos, ci) do
      :no -> :no
      p -> m(more, s, p, ci)
    end
  end

  defp m([{:assert, a} | more], s, pos, ci) do
    if assert?(a, s, pos), do: m(more, s, pos, ci), else: :no
  end

  defp m([{:rep, t, min, max, greedy} | more], s, pos, ci) do
    {ps, n} = reps(t, s, pos, ci, max, 0, [pos])

    cond do
      n < min -> :no
      greedy and more == [] -> hd(ps)
      greedy -> try_each(Enum.take(ps, n - min + 1), more, s, ci)
      true -> try_each(Enum.reverse(Enum.take(ps, n - min + 1)), more, s, ci)
    end
  end

  # (newest first: the most repetitions at the head)
  defp reps(_t, _s, _pos, _ci, max, max, acc), do: {acc, max}

  defp reps(t, s, pos, ci, max, n, acc) do
    case step(t, s, pos, ci) do
      :no -> {acc, n}
      p -> reps(t, s, p, ci, max, n + 1, [p | acc])
    end
  end

  defp try_each([], _more, _s, _ci), do: :no

  defp try_each([p | ps], more, s, ci) do
    case m(more, s, p, ci) do
      :no -> try_each(ps, more, s, ci)
      found -> found
    end
  end

  # (multiline, as Ruby's ^ and $ always are; PCRE's ^ doesn't match after a
  # newline that ends the subject)
  defp assert?(:bos, _s, pos), do: pos == 0
  defp assert?(:eos, s, pos), do: pos == byte_size(s)
  defp assert?(:eos_nl, s, pos), do: pos == byte_size(s) or (pos == byte_size(s) - 1 and :binary.at(s, pos) == ?\n)
  defp assert?(:eol, s, pos), do: pos == byte_size(s) or :binary.at(s, pos) == ?\n
  defp assert?(:bol, s, pos), do: pos == 0 or (pos < byte_size(s) and :binary.at(s, pos - 1) == ?\n)

  defp step(t, s, pos, ci) do
    if pos >= byte_size(s), do: :no, else: step(t, :binary.at(s, pos), s, pos, ci)
  end

  defp step({:byte, b}, b, _s, pos, _ci), do: pos + 1
  defp step({:set, a, _, _, _}, c, _s, pos, _ci) when c < 128, do: if(elem(a, c), do: pos + 1, else: :no)
  defp step(:any, c, _s, pos, _ci) when c < 128, do: if(c == ?\n, do: :no, else: pos + 1)
  defp step(:anyall, c, _s, pos, _ci) when c < 128, do: pos + 1
  defp step(_t, c, _s, _pos, _ci) when c < 128, do: :no
  defp step(_t, _c, _s, _pos, true), do: throw(:fallback)
  defp step({:byte, _}, _c, _s, _pos, _ci), do: :no

  defp step(t, _c, s, pos, _ci) do
    case s do
      <<_::binary-size(^pos), c::utf8, _::binary>> ->
        if non_ascii?(t, c), do: pos + byte_size(<<c::utf8>>), else: :no

      _ ->
        throw(:fallback)
    end
  end

  defp non_ascii?({:char, c}, c), do: true
  defp non_ascii?({:char, _}, _c), do: false
  defp non_ascii?({:set, _, neg, all, ranges}, c), do: (all or Enum.any?(ranges, fn {lo, hi} -> c >= lo and c <= hi end)) != neg
  defp non_ascii?(_any, _c), do: true

  # --- parsing: items, or :reject thrown

  defp seq(<<>>, _ci, _dotall, acc), do: Enum.reverse(acc)
  defp seq(<<"^", rest::binary>>, ci, dotall, acc), do: seq(rest, ci, dotall, [{:assert, :bol} | acc])
  defp seq(<<"$", rest::binary>>, ci, dotall, acc), do: seq(rest, ci, dotall, [{:assert, :eol} | acc])
  defp seq(<<"\\A", rest::binary>>, ci, dotall, acc), do: seq(rest, ci, dotall, [{:assert, :bos} | acc])
  defp seq(<<"\\z", rest::binary>>, ci, dotall, acc), do: seq(rest, ci, dotall, [{:assert, :eos} | acc])
  defp seq(<<"\\Z", rest::binary>>, ci, dotall, acc), do: seq(rest, ci, dotall, [{:assert, :eos_nl} | acc])

  defp seq(src, ci, dotall, acc) do
    {t, rest} = atom(src, ci, dotall)
    {item, rest} = quantifier(t, rest)
    seq(rest, ci, dotall, [item | acc])
  end

  defp atom(<<".", rest::binary>>, _ci, dotall), do: {if(dotall, do: :anyall, else: :any), rest}

  defp atom(<<"[", rest::binary>>, ci, _dotall) do
    {neg, rest} = if match?(<<"^", _::binary>>, rest), do: {true, binary_part(rest, 1, byte_size(rest) - 1)}, else: {false, rest}
    if match?(<<"]", _::binary>>, rest), do: throw(:reject)
    {acc, rest} = class(rest, ci, {MapSet.new(), [], false})
    {set(acc, neg, ci), rest}
  end

  defp atom(<<"\\", c, rest::binary>>, ci, _dotall) do
    case escape(c) do
      {:set, cs, neg} -> {set({MapSet.new(cs), [], false}, neg, ci), rest}
      {:byte, b} -> {byte(b, ci), rest}
    end
  end

  defp atom(<<c, _::binary>>, _ci, _dotall) when c in ~c"()|*+?{}", do: throw(:reject)
  defp atom(<<c, rest::binary>>, ci, _dotall) when c < 128, do: {byte(c, ci), rest}
  defp atom(<<_::utf8, _::binary>>, true, _dotall), do: throw(:reject)
  defp atom(<<c::utf8, rest::binary>>, false, _dotall), do: {{:char, c}, rest}
  defp atom(_, _, _), do: throw(:reject)

  defp byte(b, true) when b in ?a..?z or b in ?A..?Z, do: set({MapSet.new([b]), [], false}, false, true)
  defp byte(b, _ci), do: {:byte, b}

  # outside a class and in one: {:set, codes, negated?} or {:byte, b}
  defp escape(?s), do: {:set, @space, false}
  defp escape(?S), do: {:set, @space, true}
  defp escape(?d), do: {:set, @digit, false}
  defp escape(?D), do: {:set, @digit, true}
  defp escape(?w), do: {:set, @word, false}
  defp escape(?W), do: {:set, @word, true}
  defp escape(?h), do: {:set, @hex, false}
  defp escape(?H), do: {:set, @hex, true}
  defp escape(?n), do: {:byte, ?\n}
  defp escape(?t), do: {:byte, ?\t}
  defp escape(?r), do: {:byte, ?\r}
  defp escape(?f), do: {:byte, ?\f}
  defp escape(?v), do: {:byte, 11}
  defp escape(?e), do: {:byte, 27}
  # punctuation stands for itself; a letter or digit is an escape PCRE knows better
  defp escape(c) when c < 128 and c not in ?a..?z and c not in ?A..?Z and c not in ?0..?9, do: {:byte, c}
  defp escape(_), do: throw(:reject)

  defp quantifier(t, <<"*", rest::binary>>), do: lazy(t, 0, :inf, rest)
  defp quantifier(t, <<"+", rest::binary>>), do: lazy(t, 1, :inf, rest)
  defp quantifier(t, <<"?", rest::binary>>), do: lazy(t, 0, 1, rest)

  defp quantifier(t, <<"{", rest::binary>>) do
    case Regex.run(~r/\A(\d+)(?:(,)(\d*))?\}/, rest) do
      [all, n] -> lazy(t, String.to_integer(n), String.to_integer(n), drop(rest, all))
      [all, n, ",", ""] -> lazy(t, String.to_integer(n), :inf, drop(rest, all))
      [all, n, ",", m] when m != "" -> lazy(t, String.to_integer(n), String.to_integer(m), drop(rest, all))
      _ -> throw(:reject)
    end
  end

  defp quantifier(t, rest), do: {{:one, t}, rest}

  defp drop(rest, all), do: binary_part(rest, byte_size(all), byte_size(rest) - byte_size(all))

  defp lazy(_t, min, max, _rest) when max != :inf and min > max, do: throw(:reject)

  defp lazy(t, min, max, rest) do
    {greedy, rest} = if match?(<<"?", _::binary>>, rest), do: {false, drop(rest, "?")}, else: {true, rest}
    # (possessive a*+, and a** which Ruby warns about)
    if match?(<<c, _::binary>> when c in ~c"*+?{", rest), do: throw(:reject)
    {if(min == 1 and max == 1, do: {:one, t}, else: {:rep, t, min, max, greedy}), rest}
  end

  # a bracket class's members: {ascii codes, non-ASCII ranges, all non-ASCII?}
  defp class(<<"]", rest::binary>>, _ci, acc), do: {acc, rest}
  defp class(<<"[:space:]", rest::binary>>, ci, {cs, rs, all}), do: class(rest, ci, {MapSet.union(cs, MapSet.new(@space)), @uspace ++ rs, all})
  defp class(<<"[", _::binary>>, _ci, _acc), do: throw(:reject)
  defp class(<<"&&", _::binary>>, _ci, _acc), do: throw(:reject)

  defp class(<<"\\", c, rest::binary>>, ci, {cs, rs, all} = acc) do
    case escape(c) do
      {:set, codes, false} -> class(rest, ci, {MapSet.union(cs, MapSet.new(codes)), rs, all})
      {:set, codes, true} -> class(rest, ci, {MapSet.union(cs, MapSet.new(Enum.to_list(0..127) -- codes)), rs, true})
      {:byte, b} -> member(b, rest, ci, acc)
    end
  end

  defp class(<<c::utf8, rest::binary>>, ci, acc), do: member(c, rest, ci, acc)
  defp class(_, _ci, _acc), do: throw(:reject)

  # one character, or the start of a range
  defp member(lo, <<"-", rest::binary>>, ci, acc) when not (binary_part(rest, 0, 1) == "]") and rest != "" do
    {hi, rest} =
      case rest do
        <<"\\", c, r::binary>> -> (case escape(c) do {:byte, b} -> {b, r}; _ -> throw(:reject) end)
        <<"[", _::binary>> -> throw(:reject)
        <<c::utf8, r::binary>> -> {c, r}
        _ -> throw(:reject)
      end

    if hi < lo, do: throw(:reject)
    class(rest, ci, add(acc, lo, hi, ci))
  end

  defp member(c, rest, ci, acc), do: class(rest, ci, add(acc, c, c, ci))

  defp add(_acc, _lo, hi, true) when hi > 127, do: throw(:reject)

  defp add({cs, rs, all}, lo, hi, _ci) do
    ascii = if lo < 128, do: Enum.to_list(lo..min(hi, 127)), else: []
    rs = if hi > 127, do: [{max(lo, 128), hi} | rs], else: rs
    {MapSet.union(cs, MapSet.new(ascii)), rs, all}
  end

  defp set({cs, rs, all}, neg, ci) do
    cs =
      if ci,
        do: Enum.reduce(cs, cs, fn c, acc -> if(c in ?a..?z or c in ?A..?Z, do: MapSet.put(acc, Bitwise.bxor(c, 32)), else: acc) end),
        else: cs

    {:set, List.to_tuple(for(c <- 0..127, do: MapSet.member?(cs, c) != neg)), neg, all, rs}
  end
end
