defmodule RuBEAM.Native.Fnmatch do
  @moduledoc "`File.fnmatch`: a shell pattern against a string (no files are looked at)."
  import Bitwise

  @noescape 1
  @pathname 2
  @dotmatch 4
  @casefold 8
  @extglob 16

  def match?(pattern, string, flags) do
    {pattern, string} = if on?(flags, @casefold), do: {String.downcase(pattern), String.downcase(string)}, else: {pattern, string}
    patterns = if on?(flags, @extglob), do: braces(pattern), else: [pattern]
    Enum.any?(patterns, &go(&1, string, flags, true))
  end

  # start?: at the start of the string (or, for paths, of a name), where a
  # period is matched only by a period
  defp go("**/" <> rest, s, f, true) when (f &&& @pathname) != 0 do
    go(rest, s, f, true) or
      case String.split(s, "/", parts: 2) do
        [dir, more] -> (on?(f, @dotmatch) or not String.starts_with?(dir, ".")) and go("**/" <> rest, more, f, true)
        _ -> false
      end
  end

  defp go(<<c, _::binary>>, "." <> _, f, true) when c in [?*, ??, ?[] and (f &&& @dotmatch) == 0, do: false
  defp go("*" <> rest, s, f, _), do: star(String.trim_leading(rest, "*"), s, f)
  defp go("?" <> rest, <<c::utf8, s::binary>>, f, _), do: not slash?(c, f) and go(rest, s, f, false)

  defp go("[" <> rest, <<c::utf8, s::binary>>, f, _) do
    {not?, set} =
      case rest do
        <<x, more::binary>> when x in [?^, ?!] -> {true, more}
        _ -> {false, rest}
      end

    # (a "]" that comes first is one of the set)
    first = case set do "]" <> after_it -> if(String.contains?(after_it, "]"), do: {c == ?], after_it}, else: {false, set}); _ -> {false, set} end

    case set(elem(first, 1), c, f, elem(first, 0)) do
      {in?, after_set} -> not slash?(c, f) and in? != not? and go(after_set, s, f, false)
      nil -> false
    end
  end

  defp go(<<?\\, c::utf8, rest::binary>>, <<c::utf8, s::binary>>, f, _) when (f &&& @noescape) == 0, do: go(rest, s, f, start?(c, f))
  defp go(<<?\\, _::utf8, _::binary>>, _, f, _) when (f &&& @noescape) == 0, do: false
  defp go(<<c::utf8, rest::binary>>, <<c::utf8, s::binary>>, f, _), do: go(rest, s, f, start?(c, f))
  defp go("", "", _, _), do: true
  defp go(_, _, _, _), do: false

  defp star(rest, s, f) do
    go(rest, s, f, false) or
      case s do
        <<c::utf8, more::binary>> -> not slash?(c, f) and star(rest, more, f)
        _ -> false
      end
  end

  # {whether c is in the set, what follows its "]"}, nil without one
  defp set("]" <> rest, _, _, in?), do: {in?, rest}
  defp set("", _, _, _), do: nil

  defp set(s, c, f, in?) do
    with {from, s} <- member(s, f) do
      case s do
        <<?-, x, _::binary>> when x != ?] ->
          "-" <> s = s
          with {to, s} <- member(s, f), do: set(s, c, f, in? or c in from..to//1)

        _ ->
          set(s, c, f, in? or c == from)
      end
    end
  end

  defp member(<<?\\, x::utf8, s::binary>>, f) when (f &&& @noescape) == 0, do: {x, s}
  defp member(<<x::utf8, s::binary>>, _), do: {x, s}
  defp member(_, _), do: nil

  defp slash?(c, f), do: c == ?/ and on?(f, @pathname)
  defp start?(c, f), do: slash?(c, f)
  defp on?(f, flag), do: (f &&& flag) != 0

  # "a{b,c{d,e}}" -> ["ab", "acd", "ace"]
  defp braces(p) do
    case outer(p, 0, "", nil, []) do
      nil -> [p]
      {before, parts, rest} -> for part <- parts, r <- braces(part <> rest), do: before <> r
    end
  end

  defp outer("", _, _, _, _), do: nil
  defp outer(<<?\\, c::utf8, rest::binary>>, d, acc, b, ps), do: outer(rest, d, <<acc::binary, ?\\, c::utf8>>, b, ps)
  defp outer("{" <> rest, 0, acc, nil, []), do: outer(rest, 1, "", acc, [])
  defp outer("{" <> rest, d, acc, b, ps), do: outer(rest, d + 1, acc <> "{", b, ps)
  defp outer("}" <> rest, 1, acc, b, ps), do: {b, Enum.reverse([acc | ps]), rest}
  defp outer("}" <> rest, d, acc, b, ps) when d > 1, do: outer(rest, d - 1, acc <> "}", b, ps)
  defp outer("," <> rest, 1, acc, b, ps), do: outer(rest, 1, "", b, [acc | ps])
  defp outer(<<c::utf8, rest::binary>>, d, acc, b, ps), do: outer(rest, d, <<acc::binary, c::utf8>>, b, ps)
end
