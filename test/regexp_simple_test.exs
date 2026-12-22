defmodule RegexpSimpleTest do
  # Regexp.Simple must find exactly the match PCRE finds, or hand the match
  # back (:fallback). Random patterns of the shapes it takes, on random
  # subjects at every offset, against PCRE on the same translated pattern.
  use ExUnit.Case, async: true
  alias Corundum.Regexp.Simple

  defp pcre(src, flags, s, off) do
    case :re.run(s, Corundum.Regexp.compile({:regex, src, flags}), [{:offset, off}, {:capture, :first, :index}]) do
      {:match, [m]} -> [m]
      :nomatch -> :nomatch
    end
  end

  defp offsets(s), do: [0 | Enum.scan(String.codepoints(s), 0, &(byte_size(&1) + &2))]

  defp check(src, flags, subjects) do
    case Simple.compile(src, flags) do
      nil ->
        []

      p ->
        for s <- subjects, off <- offsets(s), (ours = Simple.first(p, s, off)) != :fallback, ours != (theirs = pcre(src, flags, s, off)),
            do: {src, flags, s, off, ours, theirs}
    end
  end

  test "patterns it takes and leaves" do
    for src <- ["[;,\"\\s]", "\\A[[:space:]]*\\z", "XMLHttpRequest", "^a+$", "\\d{2,3}?x", "[^a-z]"], do: assert(Simple.compile(src, "") != nil)
    for src <- ["(a)", "a|b", "\\bx", "\\p{L}", "[[:alpha:]]", "a*+", "[a&&b]", "\\1"], do: assert(Simple.compile(src, "") == nil, src)
    assert Simple.compile("a", "x") == nil
    assert Simple.compile("é", "i") == nil
  end

  test "cases written out" do
    assert check("[;,\"\\s]", "", ["text/html", "a; b", ""]) == []
    assert check("\\A[[:space:]]*\\z", "", ["", "   ", " x ", " 　", "\n"]) == []
    assert check("XMLHttpRequest", "i", ["xmlhttprequest", "X-XMLHTTPREQUEST", "XMLHttpReques"]) == []
    assert check("\\[0a", "i", ["Aa[0aZ", "[0A"]) == []
    assert check("^b$", "", ["a\nb\n", "b", "a\nb"]) == []
    assert check("ab", "", ["AB", "aB", "xab"]) == []
    # (under /i, a non-ASCII subject is PCRE's: the Kelvin sign is a k)
    assert Simple.first(Simple.compile("k", "i"), "K", 0) == :fallback
  end

  test "random patterns match as PCRE does" do
    :rand.seed(:exsss, {1, 2, 3})
    atoms = ~w(a b A ab aB Xy . \\s \\S \\d \\D \\w \\W \\h [abc] [^ab] [a-c] [^\\s] [[:space:]] [\\s,;] [x-z\\d] [^[:space:]] é [é-ü] \\. ; \\n [-a] [a-] [\\S\\d] [^\\W])
    quants = ["", "", "", "*", "+", "?", "{2}", "{1,2}", "{0,}", "*?", "+?", "??", "{1,3}?"]
    asserts = ["^", "$", "\\A", "\\z", "\\Z"]
    chars = ["a", "b", "A", "B", "ab", "AB", " ", "\n", "\t", "é", "É", "1", "x", ";", ",", " ", "　", "k", "K", "_"]

    bad =
      for _ <- 1..3000, reduce: [] do
        acc ->
          src = for _ <- 1..:rand.uniform(4), into: "", do: if(:rand.uniform(6) == 1, do: Enum.random(asserts), else: Enum.random(atoms) <> Enum.random(quants))
          subjects = for _ <- 1..4, do: for(_ <- 1..(:rand.uniform(8) - 1)//1, into: "", do: Enum.random(chars))
          acc ++ check(src, Enum.random(["", "", "i", "m"]), subjects)
      end

    assert Enum.take(bad, 5) == []
  end

  test "random /i literals match as PCRE does" do
    :rand.seed(:exsss, {4, 5, 6})
    lit = String.graphemes("abkxyzAKXYZ-_0@`~ ")
    subj = String.graphemes("abkxyzABKXYZ-_0@[{`~ \r\n") ++ ["é", "K"]

    bad =
      for _ <- 1..2000, reduce: [] do
        acc ->
          src = for _ <- 1..(:rand.uniform(16) + 1), into: "", do: Enum.random(lit)
          flip = src |> String.graphemes() |> Enum.map_join(&if(:rand.uniform(2) == 1, do: String.upcase(&1), else: &1))
          subjects = for _ <- 1..3, do: Enum.random(["", flip]) <> for(_ <- 1..:rand.uniform(5), into: "", do: Enum.random(subj)) <> flip
          acc ++ check(src, "i", subjects)
      end

    assert Enum.take(bad, 5) == []
  end
end
