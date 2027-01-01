defmodule RuBEAM.Regexp do
  require RuBEAM.PD, as: PD
  @moduledoc """
  Ruby regexps on Elixir's `Regex` (PCRE2). Both dialects are Perl-style, so the
  translation is small:

    * Ruby `^`/`$` always match at line boundaries -> PCRE multiline (`m`)
    * Ruby `/m` (dot matches newline) -> PCRE dotall (`s`); same inside `(?m:…)`
    * `\\h` (hex digit in Ruby) -> `[0-9a-fA-F]`; `/o` is ignored
    * everything is unicode (`u`)

  Values: a regexp is `{:regex, source, flags}` (compiled once, cached in
  `:persistent_term`); a match is `{:match, string, [{byte_start, byte_len}], named}`.
  Positions reported to programs are character indices, as in Ruby.

  `$~`, `$1`, `` $` `` … read the last match from the process dictionary. They're
  frame-local in Ruby, so compiled methods that can match save and restore the
  caller's value (see `Compiler`).
  """
  alias RuBEAM.{Interpreter, RubyError, Str, Values}
  import Kernel, except: [inspect: 1]

  @last :rubeam_last_match

  # ------------------------------------------------------------------
  # Compilation
  # ------------------------------------------------------------------

  # Cached as {raw :re pattern, group names}; hot paths call :re.run directly
  # (Regex.run/scan add option parsing and version checks on every call).
  # (PCRE: a name may be given to several groups)
  @twice "(?J)"

  def compile(re), do: elem(cached(re), 0)

  defp cached({:regex, src, flags}) do
    key = {:rubeam_re, src, flags}

    case :persistent_term.get(key, nil) do
      nil ->
        rx = do_compile(src, flags)
        # (bytes that aren't UTF-8, without /n: a pattern in another encoding)
        foreign? = not String.valid?(src) and not String.contains?(flags, "n")
        pat = if foreign?, do: {:foreign, rx.re_pattern}, else: rx.re_pattern
        # (as they're written: Regex.names sorts them)
        names = Enum.sort_by(Regex.names(rx), &(case :binary.match(src, "?<" <> &1 <> ">") do {at, _} -> at; :nomatch -> 0 end))
        twice? = String.starts_with?(rx.source, @twice)
        names = if twice?, do: {:twice, all_written(src, flags, elem(rx.re_pattern, 1))}, else: names
        entry = {pat, names, rx, if(String.valid?(src) and not twice?, do: literal(src, flags) || prog(src, flags))}
        if String.valid?(src) and utf8_only?(src, flags), do: :persistent_term.put({:rubeam_re_utf8, rx.re_pattern}, true)
        RuBEAM.Once.put(key, entry)
        entry

      re ->
        re
    end
  end

  # `/x/u`, `/\u00e9/`, `/é/`: UTF-8 whatever it's matched against, so CRuby
  # raises on bytes that aren't
  defp utf8_only?(src, flags), do: String.contains?(flags, "u") or String.contains?(src, "\\u") or String.match?(src, ~r/[^\x00-\x7f]/)

  defp do_compile(src, flags) do
    # UTF-8, but not PCRE's UCP: in Ruby \w, \d, \s and \b are ASCII-only
    # (POSIX classes and \p{...} are Unicode; see posix/1)
    # (a pattern with bytes that aren't UTF-8, `/[#{"\x7f-\xff".b}]/n`, matches bytes)
    opts =
      if(String.valid?(src), do: [:unicode, :multiline], else: [:multiline]) ++
        if(String.contains?(flags, "i"), do: [:caseless], else: []) ++
        if(String.contains?(flags, "x"), do: [:extended], else: []) ++
        if(String.contains?(flags, "m"), do: [:dotall], else: [])

    source = translate(src)

    with {:error, {msg, _}} = e <- Regex.compile(source, opts),
         {:error, _} <- if(to_string(msg) =~ "DUPNAMES", do: Regex.compile(@twice <> any_of_name(source, written_names(src, String.contains?(flags, "x"))), opts), else: e) do
      {:error, {msg, pos}} = e
      RubyError.raise!("RegexpError", "#{msg} at #{pos}: /#{src}/")
    else
      {:ok, re} -> re
    end
  end

  # Regexps that are just a literal, optionally anchored (/th/, /^wr/, /mb$/),
  # skip PCRE: :binary.match is several times cheaper per call than :re.run.
  defp literal(src, "") do
    {pre, body} = if String.starts_with?(src, "^"), do: {true, binary_part(src, 1, byte_size(src) - 1)}, else: {false, src}
    {suf, body} =
      if String.ends_with?(body, "$") and not String.ends_with?(body, "\\$"),
        do: {true, binary_part(body, 0, byte_size(body) - 1)},
        else: {false, body}

    case lit_body(body, []) do
      nil -> nil
      "" -> nil
      lit -> {lit, pre, suf}
    end
  end

  defp literal(_, _), do: nil

  # without groups or alternation: Regexp.Simple, with PCRE behind it
  defp prog(src, flags) do
    case RuBEAM.Regexp.Simple.compile(src, flags) do
      nil -> nil
      p -> {:prog, p}
    end
  end

  defp lit_body(<<"\\", c, rest::binary>>, acc) when c in ~c".\\/-^$*+?()[]{}|", do: lit_body(rest, [acc, c])
  defp lit_body(<<c, _::binary>>, _) when c in ~c".\\^$*+?()[]{}|", do: nil
  defp lit_body(<<c, rest::binary>>, acc), do: lit_body(rest, [acc, c])
  defp lit_body(<<>>, acc), do: IO.iodata_to_binary(acc)

  # first match at byte `offset`: :nomatch | [{start, len}, ...groups]
  defp first({_, _, _, nil} = entry, str, offset), do: re_first(entry, str, offset)

  defp first({_, _, _, {:prog, p}} = entry, str, offset) do
    case RuBEAM.Regexp.Simple.first(p, str, offset) do
      :fallback -> re_first(entry, str, offset)
      found -> found
    end
  end

  defp first({_, _, _, {lit, pre, suf}} = entry, str, offset) do
    if (pre or suf) and :binary.match(str, "\n") != :nomatch do
      re_first(entry, str, offset)
    else
      size = byte_size(str)
      len = byte_size(lit)

      cond do
        pre and suf -> if offset == 0 and str == lit, do: [{0, len}], else: :nomatch
        pre -> if offset == 0 and :binary.part(str, 0, min(len, size)) == lit, do: [{0, len}], else: :nomatch
        suf -> if size - len >= offset and :binary.part(str, size - len, len) == lit, do: [{size - len, len}], else: :nomatch
        offset >= size -> :nomatch
        true -> (case :binary.match(str, lit, scope: {offset, size - offset}) do :nomatch -> :nomatch; m -> [m] end)
      end
    end
  end

  defp re_first(entry, str, offset) do
    case re_run(str, entry, [{:offset, offset}, {:capture, :all, :index}]) do
      :nomatch -> :nomatch
      {:match, idxs} -> all_groups(idxs, group_count(elem(entry, 0)))
    end
  end

  # PCRE leaves out the last groups when they took no part in the match
  # (`/(b)(x)?/`); in Ruby they're there, as nil
  defp group_count({:re_pattern, n, _, _, _}), do: n
  defp group_count({:foreign, pat}), do: group_count(pat)
  defp all_groups(idxs, 0), do: idxs
  defp all_groups(idxs, n), do: if(length(idxs) > n, do: idxs, else: idxs ++ List.duplicate({-1, 0}, n + 1 - length(idxs)))

  # (PCRE gives up after so many tries: 0.4 s of `/^(a|aa)+b/` on a long row of a's. Without
  # `report_errors` that's a :nomatch, also for a string that does match)
  defp re_run(str, {pat, _, _, _} = entry, opts) do
    opts = [:report_errors | opts]
    str |> :re.run(pat, opts) |> found!(entry)
  rescue
    e in ArgumentError ->
      cond do
        match?({:foreign, _}, pat) ->
          if String.valid?(str) and String.match?(str, ~r/[^\x00-\x7f]/),
            do: RubyError.raise!("Encoding::CompatibilityError", "incompatible encoding regexp match (BINARY (ASCII-8BIT) regexp with UTF-8 string)"),
            else: str |> :re.run(elem(pat, 1), opts) |> found!(entry)

        String.valid?(str) -> reraise(e, __STACKTRACE__)
        :persistent_term.get({:rubeam_re_utf8, pat}, false) -> RubyError.raise!("ArgumentError", "invalid byte sequence in UTF-8")
        true -> str |> :re.run(bytes_pattern(entry), opts) |> found!(entry)
      end
  end

  defp found!({:error, _}, {_, _, rx, _}),
    do: RubyError.raise!("Regexp::TimeoutError", "regexp match timeout: /#{rx.source}/ has too many ways to match this string, and was given up")

  defp found!(got, _), do: got

  @doc "`:re.run` with a regexp, on a string that needn't be UTF-8"
  def run(str, re, opts), do: re_run(str, cached(re), opts)

  # Bytes that aren't UTF-8: each is a character, as `\x89` in a pattern means
  # (marcel looks for PNG's first bytes). The same pattern, compiled without
  # `:unicode`, takes them so, and counts in bytes
  defp bytes_pattern({pat, _, rx, _}) do
    key = {:rubeam_re_bytes, pat}

    case :persistent_term.get(key, nil) do
      nil ->
        {:ok, bytes} = :re.compile(rx.source, Regex.opts(rx) -- [:unicode])
        RuBEAM.Once.put(key, bytes)

      bytes ->
        bytes
    end
  end

  defp translate(src) do
    src = src |> hex_digits() |> properties() |> classes() |> posix() |> boundaries() |> unicode_escapes()
    # Ruby: once a regexp has named groups, plain (...) groups don't capture
    src = if String.contains?(src, "(?<") and Regex.match?(~r/\(\?<[a-zA-Z_]/, src), do: uncapture(src), else: src

    Regex.replace(~r/\(\?([imx]*)(?:-([imx]*))?(?=[:)])/, src, fn _, on, off ->
      "(?" <> String.replace(on, "m", "s") <> if(off != "", do: "-" <> String.replace(off, "m", "s"), else: "")
    end)
  end

  # Ruby's \h and \H are hex digits (PCRE's: horizontal space)
  defp hex_digits(src) do
    if String.contains?(src, ["\\h", "\\H"]) do
      Regex.replace(~r/\\(.)/su, src, fn _, "h" -> "[0-9a-fA-F]"; _, "H" -> "[^0-9a-fA-F]"; all, _ -> all end)
    else
      src
    end
  end

  # A class in a class (`[a-z[0-9]]`, either) and an intersection
  # (`[a-z&&[^aeiou]]`, both), which PCRE hasn't: `(?:[a-z]|[0-9])` and
  # `(?:(?=[a-z])[^aeiou])`. A class with neither is left as it's written.
  defp classes(src) do
    if String.contains?(src, "[") and Regex.match?(~r/&&|\[[^\]]*\[(?!:)/s, src), do: classes(src, []), else: src
  end

  defp classes(<<"\\", c::utf8, rest::binary>>, acc), do: classes(rest, [acc, "\\", <<c::utf8>>])

  defp classes(<<"[", rest::binary>> = src, acc) do
    case class(rest) do
      {parts, neg, rest} -> classes(rest, [acc, one_class(parts, neg)])
      # (not closed: for PCRE to say)
      nil -> IO.iodata_to_binary([acc, src])
    end
  end

  defp classes(<<c::utf8, rest::binary>>, acc), do: classes(rest, [acc, <<c::utf8>>])
  defp classes(<<>>, acc), do: IO.iodata_to_binary(acc)

  # after its `[`: {[{its text, the classes in it}, …] (one for each side of a `&&`), negated?, the rest}
  defp class(<<"^", rest::binary>>), do: with({parts, _, rest} <- class(rest), do: {parts, true, rest})
  defp class(<<"]", rest::binary>>), do: class(rest, "\\]", [], [])
  defp class(src), do: class(src, "", [], [])

  defp class(<<"]", rest::binary>>, text, inner, parts), do: {Enum.reverse([{text, Enum.reverse(inner)} | parts]), false, rest}
  defp class(<<"&&", rest::binary>>, text, inner, parts), do: class(rest, "", [], [{text, Enum.reverse(inner)} | parts])

  defp class(<<"[:", rest::binary>> = src, text, inner, parts) do
    case Regex.run(~r/\A\[:\^?[a-z]+:\]/, src) do
      [name] -> class(binary_part(src, byte_size(name), byte_size(src) - byte_size(name)), text <> name, inner, parts)
      nil -> nested(":" <> rest, text, inner, parts)
    end
  end

  defp class(<<"[", rest::binary>>, text, inner, parts), do: nested(rest, text, inner, parts)
  defp class(<<"\\", c::utf8, rest::binary>>, text, inner, parts), do: class(rest, <<text::binary, "\\", c::utf8>>, inner, parts)
  defp class(<<c::utf8, rest::binary>>, text, inner, parts), do: class(rest, <<text::binary, c::utf8>>, inner, parts)
  defp class(_, _, _, _), do: nil

  defp nested(rest, text, inner, parts) do
    with {p, neg, rest} <- class(rest), do: class(rest, text, [one_class(p, neg) | inner], parts)
  end

  defp one_class([{text, []}], neg), do: "[#{if neg, do: "^"}#{text}]"
  defp one_class(parts, true), do: "(?:(?!#{one_class(parts, false)})[\\s\\S])"
  defp one_class([part], false), do: either(part)

  defp one_class(parts, false) do
    {seen, [last]} = Enum.split(parts, -1)
    "(?:#{Enum.map_join(seen, &"(?=#{either(&1)})")}#{either(last)})"
  end

  defp either({"", []}), do: "(?!)"
  defp either({text, []}), do: "[#{text}]"
  defp either({"", inner}), do: "(?:#{Enum.join(inner, "|")})"
  defp either({text, inner}), do: "(?:[#{text}]|#{Enum.join(inner, "|")})"

  # Ruby's POSIX bracket classes are Unicode-aware; PCRE's (without UCP) are ASCII
  @posix %{
    "alpha" => "\\p{L}\\p{M}", "alnum" => "\\p{L}\\p{M}\\p{Nd}", "upper" => "\\p{Lu}",
    "lower" => "\\p{Ll}", "digit" => "\\p{Nd}", "space" => "\\s\\p{Z}\\x{85}",
    "word" => "\\w\\p{L}\\p{M}\\p{Nd}\\p{Pc}", "punct" => "\\p{P}$+<=>^`|~",
    "blank" => "\\p{Zs}\\t", "cntrl" => "\\p{Cc}", "xdigit" => "0-9A-Fa-f",
    "print" => "\\P{C}", "graph" => "^\\p{Z}\\p{C}"
  }

  defp posix(src) do
    if String.contains?(src, "[:") do
      Regex.replace(~r/\[:(\^?)(alpha|alnum|upper|lower|digit|space|word|punct|blank|cntrl|xdigit|print):\]/, src, fn
        _, "", name -> @posix[name]
        all, "^", _ -> all
      end)
    else
      src
    end
  end

  # `\p{Word}`, `\P{Alnum}`, `\p{^Digit}`: PCRE knows the properties of Unicode alone (`\p{Lu}`).
  # Each becomes a class of its own, inside a class too (see classes/1).
  @named Map.merge(@posix, %{"graph" => "^\\s\\p{Z}\\p{Cc}\\p{Cn}\\p{Cs}", "print" => "^\\p{Cc}\\p{Cn}\\p{Cs}", "ascii" => "\\x00-\\x7F", "word" => @posix["word"] <> "\\x{200C}\\x{200D}"})

  defp properties(src) do
    if String.contains?(src, ["\\p{", "\\P{"]) do
      Regex.replace(~r/((?<!\\)(?:\\\\)*)\\(p|P)\{(\^?)([A-Za-z]+)\}/, src, fn all, before, p, no, name ->
        case @named[String.downcase(name)] do
          nil -> all
          set -> before <> "[" <> set_or_not(set, (p == "P") != (no == "^")) <> "]"
        end
      end)
    else
      src
    end
  end

  defp set_or_not(set, false), do: set
  defp set_or_not("^" <> set, true), do: set
  defp set_or_not(set, true), do: "^" <> set

  # Ruby's \uXXXX and \u{X Y} are PCRE's \x{XXXX}
  defp unicode_escapes(src) do
    if String.contains?(src, "\\u"), do: uesc(src, []), else: src
  end

  defp uesc(<<"\\u{", rest::binary>>, acc) do
    [cps, rest] = String.split(rest, "}", parts: 2)
    uesc(rest, [acc | Enum.map(String.split(cps), &["\\x{", &1, "}"])])
  end

  defp uesc(<<"\\u", hex::binary-size(4), rest::binary>>, acc), do: uesc(rest, [acc, "\\x{", hex, "}"])
  defp uesc(<<"\\", c::utf8, rest::binary>>, acc), do: uesc(rest, [acc, "\\", <<c::utf8>>])
  defp uesc(<<c::utf8, rest::binary>>, acc), do: uesc(rest, [acc, <<c::utf8>>])
  defp uesc(<<>>, acc), do: IO.iodata_to_binary(acc)

  # Ruby's \b/\B use Unicode word characters (unlike its \w)
  @wc"[\\w\\p{L}\\p{M}\\p{Nd}\\p{Pc}]"
  @word_b "(?:(?<=#{@wc})(?!#{@wc})|(?<!#{@wc})(?=#{@wc}))"
  @word_nb "(?:(?<=#{@wc})(?=#{@wc})|(?<!#{@wc})(?!#{@wc}))"

  defp boundaries(src) do
    if String.contains?(src, ["\\b", "\\B"]), do: boundaries(src, false, []), else: src
  end

  defp boundaries(<<"\\b", rest::binary>>, false, acc), do: boundaries(rest, false, [acc, @word_b])
  defp boundaries(<<"\\B", rest::binary>>, false, acc), do: boundaries(rest, false, [acc, @word_nb])
  defp boundaries(<<"\\", c::utf8, rest::binary>>, cls, acc), do: boundaries(rest, cls, [acc, "\\", <<c::utf8>>])
  defp boundaries(<<"[", rest::binary>>, false, acc), do: boundaries(rest, true, [acc, "["])
  defp boundaries(<<"]", rest::binary>>, true, acc), do: boundaries(rest, false, [acc, "]"])
  defp boundaries(<<c::utf8, rest::binary>>, cls, acc), do: boundaries(rest, cls, [acc, <<c::utf8>>])
  defp boundaries(<<>>, _, acc), do: IO.iodata_to_binary(acc)

  defp uncapture(src), do: uncapture(src, false, [])

  defp uncapture(<<"\\", c::utf8, rest::binary>>, cls, acc), do: uncapture(rest, cls, [acc, "\\", <<c::utf8>>])
  defp uncapture(<<"[", rest::binary>>, false, acc), do: uncapture(rest, true, [acc, "["])
  defp uncapture(<<"]", rest::binary>>, true, acc), do: uncapture(rest, false, [acc, "]"])
  defp uncapture(<<"(?", rest::binary>>, false, acc), do: uncapture(rest, false, [acc, "(?"])
  defp uncapture(<<"(", rest::binary>>, false, acc), do: uncapture(rest, false, [acc, "(?:"])
  defp uncapture(<<c::utf8, rest::binary>>, cls, acc), do: uncapture(rest, cls, [acc, <<c::utf8>>])
  defp uncapture(<<>>, _, acc), do: IO.iodata_to_binary(acc)

  def new(src, flags \\ "")
  def new({:regex, _, _} = re, _), do: re
  def new(src, flags) when is_binary(src), do: {:regex, src, flags}

  def escape(s), do: Regex.escape(s) |> String.replace("\\-", "-")

  # Ruby's to_s: "(?mi-x:src)", embeddable in another regexp.
  def to_s({:regex, src, flags}) do
    on = Enum.filter(["m", "i", "x"], &String.contains?(flags, &1)) |> Enum.join()
    off = Enum.reject(["m", "i", "x"], &String.contains?(flags, &1)) |> Enum.join()
    "(?#{on}#{if off != "", do: "-" <> off, else: ""}:#{src})"
  end

  # an unescaped / in the source is shown escaped, as Ruby does
  def inspect({:regex, src, flags}),
    do: "/#{Regex.replace(~r{(?<!\\)((?:\\\\)*)/}, src, "\\1\\/")}/" <> Enum.join(Enum.filter(["m", "i", "x"], &String.contains?(flags, &1)))

  # ------------------------------------------------------------------
  # Matching
  # ------------------------------------------------------------------

  @doc "Regexp#match? of a string, without match data (as Ruby: $~ is left alone)"
  def match_p({:regex, _, _} = re, str, _env) when is_binary(str) do
    case cached(re) do
      {_, _, _, {lit, false, false}} -> :binary.match(str, lit) != :nomatch
      {_, _, _, {:prog, _}} = entry -> first(entry, str, 0) != :nomatch
      entry -> re_run(str, entry, [{:capture, :none}]) == :match
    end
  end

  def match_p(re, x, env), do: RuBEAM.Builtins.call(re, "match?", [x], nil, env)

  @doc "String#=~: where the first match starts, in characters, or nil; leaves no last match"
  def index(re, str) do
    case first(cached(re), str, 0) do
      :nomatch -> nil
      [{b, _} | _] -> char_index(str, b)
    end
  end

  defp index_from(s, re, start) do
    case set_last(match(re, s, start)) do
      nil -> nil
      {:match, _, [{b, _} | _], _} -> char_index(s, b)
    end
  end

  @doc "Runs `fun` with the last match put back after it"
  def quietly(fun) do
    saved = last()

    try do
      fun.()
    after
      restore(saved)
    end
  end

  @doc "First match at or after character index `pos`, as a MatchData value (or nil)."
  def match(re, str, pos \\ 0) do
    {_, names, _, _} = entry = cached(re)
    offset = char_to_byte(str, pos)

    case first(entry, str, offset) do
      :nomatch -> nil
      idxs -> {:match, str, idxs, named(entry, names, str, offset, idxs)}
    end
  end

  defp named(_entry, [], _str, _offset, _idxs), do: []

  # `(?<at>\d+)|(?<at>[a-z]+)`: the last of a name's groups that matched. (Only named
  # groups capture in such a regexp, so they're numbered as they're written)
  defp named(_entry, {:twice, names}, _str, _offset, [_ | groups]) do
    all = names |> Enum.with_index() |> Enum.map(fn {n, i} -> {n, Enum.at(groups, i, {-1, 0})} end)
    for n <- Enum.uniq(names), of = for({^n, at} <- all, do: at), do: {n, of |> Enum.reverse() |> Enum.find({-1, 0}, &(elem(&1, 0) >= 0))}
  end

  defp named(entry, names, str, offset, _idxs) do
    case re_run(str, entry, [{:offset, offset}, {:capture, names, :index}]) do
      {:match, idxs} -> Enum.zip(names, idxs)
      :nomatch -> []
    end
  end

  # A plain first match is much cheaper than :re's global machinery, and most
  # gsub/scan calls (e.g. rule tables) don't match at all.
  defp run_all({_, _, _, {lit, false, false}}, str),
    do: Enum.map(:binary.matches(str, lit), &[&1])

  # (one match after another; PCRE's rules for an empty match are its own)
  defp run_all({_, _, _, {:prog, p}} = entry, str) do
    if RuBEAM.Regexp.Simple.can_be_empty?(p),
      do: run_all(put_elem(entry, 3, nil), str),
      else: (try do prog_all(p, str, 0) catch :fallback -> run_all(put_elem(entry, 3, nil), str) end)
  end

  defp run_all(entry, str) do
    case first(entry, str, 0) do
      :nomatch ->
        []

      # an anchored literal matches once per line: once without newlines
      [_] = m when elem(entry, 3) != nil ->
        if :binary.match(str, "\n") == :nomatch,
          do: [m],
          else: every(entry, str)

      _ ->
        every(entry, str)
    end
  end

  defp every(entry, str) do
    {:match, all} = re_run(str, entry, [:global, {:capture, :all, :index}])
    n = group_count(elem(entry, 0))
    if n == 0, do: all, else: Enum.map(all, &all_groups(&1, n))
  end

  defp prog_all(p, str, offset) do
    case RuBEAM.Regexp.Simple.first(p, str, offset) do
      :nomatch -> []
      :fallback -> throw(:fallback)
      [{b, l}] = m -> [m | prog_all(p, str, b + l)]
    end
  end

  def set_last(m), do: (PD.put(@last, m); m)
  def last, do: PD.get(@last)
  def restore(saved), do: PD.put(@last, saved)

  @doc "`$1`…: group n of the last match."
  def last_group(n) do
    case last() do
      nil -> nil
      m -> group(m, n)
    end
  end

  @doc "`$&`, `` $` ``, `$'`, `$+`."
  def last_ref(name) do
    case {last(), name} do
      {nil, _} -> nil
      {m, "$&"} -> group(m, 0)
      {m, "$`"} -> pre_match(m)
      {m, "$'"} -> post_match(m)
      {{:match, _, idxs, _} = m, "$+"} -> group(m, idxs |> Enum.with_index() |> Enum.reduce(0, fn {{at, _}, i}, last -> if(at >= 0, do: i, else: last) end))
    end
  end

  def group({:match, str, idxs, _}, n) when is_integer(n) do
    case Enum.at(idxs, n) do
      {s, l} when s >= 0 -> binary_part(str, s, l)
      _ -> nil
    end
  end

  def group({:match, str, _, named}, name) when is_binary(name) do
    case List.keyfind(named, name, 0) do
      {_, {s, l}} when s >= 0 -> binary_part(str, s, l)
      {_, _} -> nil
      nil -> RubyError.raise!("IndexError", "undefined group name reference: #{name}")
    end
  end

  def pre_match({:match, str, [{s, _} | _], _}), do: binary_part(str, 0, s)
  def post_match({:match, str, [{s, l} | _], _}), do: binary_part(str, s + l, byte_size(str) - s - l)

  # (codepoints: String.length takes "\r\n" and an emoji of several for one. In a
  # string that isn't UTF-8 each byte is one, also before the first that isn't)
  defp char_index(_str, 0), do: 0
  defp char_index(str, byte), do: if(Str.ascii_prefix?(str, byte) or not Str.valid?(str), do: byte, else: Str.length(binary_part(str, 0, byte)))

  defp char_to_byte(_str, 0), do: 0

  defp char_to_byte(str, pos) when pos < 0, do: char_to_byte(str, max(Str.length(str) + pos, 0))

  defp char_to_byte(str, pos) do
    Str.offset(str, pos)
  end

  # ------------------------------------------------------------------
  # String methods taking a regexp
  # ------------------------------------------------------------------

  def str(s, "=~", [re], _, _) do
    case set_last(match(re, s)) do
      nil -> nil
      {:match, _, [{b, _} | _], _} -> char_index(s, b)
    end
  end

  def str(s, "!~", [re], blk, env), do: str(s, "=~", [re], blk, env) == nil
  def str(s, "match", [re], blk, env), do: re |> match(s) |> set_last() |> matched(blk, env)
  def str(s, "match", [re, pos], blk, env), do: re |> match(s, pos) |> set_last() |> matched(blk, env)
  def str(s, "match?", [re | rest], _, _), do: match(re, s, List.first(rest) || 0) != nil

  def str(s, n, [re], _, _) when n in ["[]", "slice"] do
    case set_last(match(re, s)) do
      nil -> nil
      m -> group(m, 0)
    end
  end

  def str(s, n, [re, g], _, _) when n in ["[]", "slice"] do
    case set_last(match(re, s)) do
      nil -> nil
      m -> group(m, if(is_tuple(g), do: elem(g, 1), else: g))
    end
  end

  def str(s, "index", [re], _, _), do: index_from(s, re, 0)

  def str(s, "index", [re, start], _, env) do
    start = RuBEAM.CoreArgs.int(start, env)
    len = if start != 0, do: Str.length(s), else: 0
    start = if start < 0, do: len + start, else: start
    if start < 0 or start > len, do: set_last(nil), else: index_from(s, re, start)
  end

  def str(s, "start_with?", [re], _, _) do
    case match(re, s) do
      {:match, _, [{0, _} | _], _} = m -> set_last(m) && true
      _ -> false
    end
  end

  def str(s, "scan", [re], blk, env) do
    {_, names, _, _} = entry = cached(re)
    all = run_all(entry, s)

    item = fn
      [_] = idxs -> group({:match, s, idxs, []}, 0)
      [_ | groups] = idxs -> (m = {:match, s, idxs, []}; Enum.map(1..length(groups), &group(m, &1)))
    end

    found = fn [{b, _} | _] = idxs -> set_last({:match, s, idxs, named(entry, names, s, b, idxs)}) end

    # ($1 in the block is about the match it was called with)
    values =
      if blk,
        do: (Enum.each(all, fn idxs -> found.(idxs); Interpreter.call_block(blk, [item.(idxs)], env) end); s),
        else: Enum.map(all, item)

    if all == [], do: set_last(nil), else: found.(List.last(all))
    values
  end

  def str(s, "split", [{:regex, src, flags} = re | rest], blk, env) do
    if String.valid?(s) do
      split(s, re, List.first(rest) || 0)
    else
      # (bytes that aren't UTF-8, as characters: see bytes_pattern)
      if utf8_only?(src, flags), do: RubyError.raise!("ArgumentError", "invalid byte sequence in UTF-8")

      s
      |> :unicode.characters_to_binary(:latin1, :utf8)
      |> str("split", [re | rest], blk, env)
      |> Enum.map(&:unicode.characters_to_binary(&1, :utf8, :latin1))
    end
  end

  def str(s, op, [re, rep], nil, env) when op in ["sub", "gsub"], do: replace(s, op, re, {:rep, rep}, env)
  def str(s, op, [re], blk, env) when op in ["sub", "gsub"] and blk != nil, do: replace(s, op, re, {:blk, blk}, env)

  defp split("", _re, _limit), do: []

  defp split(s, re, limit) do
    entry = cached(re)

    parts =
      cond do
        has_groups?(re) -> split_groups(run_all(entry, s), s, 0, limit)
        true -> (case re_run(s, entry, [:global, {:capture, :first, :index}]) do {:match, ms} -> split_at(ms, s, 0, limit); :nomatch -> [s] end)
      end

    if limit == 0, do: parts |> Enum.reverse() |> Enum.drop_while(&(&1 == "")) |> Enum.reverse(), else: parts
  end

  # (Regex.split doesn't tell a match given up from none.) An empty match where the last
  # piece ended doesn't split
  defp split_at([], s, from, _), do: [binary_part(s, from, byte_size(s) - from)]
  defp split_at(_, s, from, 1), do: [binary_part(s, from, byte_size(s) - from)]
  defp split_at([[{b, l}] | ms], s, from, limit) when b < from or (b == from and l == 0), do: split_at(ms, s, from, limit)
  defp split_at([[{b, l}] | ms], s, from, limit), do: [binary_part(s, from, b - from) | split_at(ms, s, b + l, limit - 1)]

  defp has_groups?({:regex, src, _}), do: String.contains?(src, "(") and Regex.match?(~r/\((?!\?)|\(\?<[a-zA-Z_]/, src)

  # what the groups captured goes between the pieces (Regex.split's captures are
  # the whole match); an empty match at either end doesn't split
  defp split_groups(_, s, from, 1), do: [binary_part(s, from, byte_size(s) - from)]
  defp split_groups([], s, from, _), do: [binary_part(s, from, byte_size(s) - from)]
  defp split_groups([[{b, 0} | _] | ms], s, from, limit) when b == from or b == byte_size(s), do: split_groups(ms, s, from, limit)

  defp split_groups([[{b, l} | groups] | ms], s, from, limit) do
    captured = for {gb, gl} <- groups, gb >= 0, do: binary_part(s, gb, gl)
    [binary_part(s, from, b - from) | captured ++ split_groups(ms, s, b + l, limit - 1)]
  end

  defp replace(s, op, re, how, env) do
    {_, names, _, _} = entry = cached(re)

    matches =
      if op == "gsub" do
        run_all(entry, s)
      else
        case first(entry, s, 0) do
          :nomatch -> []
          idxs -> [idxs]
        end
      end

    if matches == [] do
      s
    else
      {out, pos} =
        Enum.reduce(matches, {[], 0}, fn [{b, l} | _] = idxs, {acc, pos} ->
          m = {:match, s, idxs, named(entry, names, s, b, idxs)}
          set_last(m)
          r = replacement(how, m, env)
          {[acc, binary_part(s, pos, b - pos), r], b + l}
        end)

      IO.iodata_to_binary([out, binary_part(s, pos, byte_size(s) - pos)])
    end
  end

  defp replacement({:blk, blk}, m, env), do: Interpreter.to_s(Interpreter.call_block(blk, [group(m, 0)], env), env)

  defp replacement({:rep, {:hash, pairs}}, m, env) do
    case Values.h_get(pairs, group(m, 0)) do
      {:ok, v} -> Interpreter.to_s(v, env)
      :error -> ""
    end
  end

  # (a hash with a default, or a large one)
  defp replacement({:rep, {t, _, _} = h}, m, env) when t in [:dhash, :mhash],
    do: Interpreter.to_s(RuBEAM.Builtins.call(h, :"[]", "[]", [group(m, 0)], nil, env), env)

  defp replacement({:rep, rep}, m, _env) when is_binary(rep) do
    if :binary.match(rep, "\\") == :nomatch, do: rep, else: expand(rep, m)
  end

  # Ruby replacement escapes: \1..\9, \0 / \&, \k<name>, \` \' \\
  defp expand(rep, m) do
    Regex.replace(elem(cached({:regex, "\\\\(\\d|&|`|'|\\\\|k<(\\w+)>)", ""}), 2), rep, fn
      _, "\\", _ -> "\\"
      _, "&", _ -> group(m, 0) || ""
      _, "`", _ -> pre_match(m)
      _, "'", _ -> post_match(m)
      _, "k<" <> _, name -> group(m, name) || ""
      _, d, _ -> group(m, String.to_integer(d)) || ""
    end)
  end

  # ------------------------------------------------------------------
  # Regexp and MatchData methods
  # ------------------------------------------------------------------

  # `match` with a block: what the block gives for the match, and nil without one
  defp matched(m, blk, _env) when m == nil or blk == nil, do: m
  defp matched(m, blk, env), do: Interpreter.call_block(blk, [m], env)

  # a Symbol matches as its name
  def re(re, n, [{:sym, s} | rest], blk, env) when n in ["=~", "!~", "match", "match?", "==="],
    do: re(re, n, [s | rest], blk, env)

  # and a String subclass's object as its string (Arel's SqlLiteral)
  def re(re, n, [%RuBEAM.Obj{ivars: %{__value__: s}} | rest], blk, env) when n in ["=~", "!~", "match", "match?", "==="] and is_binary(s),
    do: re(re, n, [s | rest], blk, env)

  def re(re, "=~", [s], blk, env) when is_binary(s), do: str(s, "=~", [re], blk, env)
  def re(_re, "=~", [nil], _, _), do: set_last(nil)
  def re(_re, "=~", [x], _, _), do: RubyError.raise!("TypeError", "no implicit conversion of #{Values.class_of(x)} into String")
  def re(re, "!~", [s], blk, env), do: re(re, "=~", [s], blk, env) == nil
  def re(re, "match", [s | rest], blk, env) when is_binary(s), do: re |> match(s, List.first(rest) || 0) |> set_last() |> matched(blk, env)
  def re(_re, "match", [nil], _, _), do: set_last(nil)
  def re(re, "match?", [s | rest], _, _) when is_binary(s), do: match(re, s, List.first(rest) || 0) != nil
  def re(_re, "match", [x | _], _, _), do: RubyError.raise!("TypeError", "no implicit conversion of #{Values.class_of(x)} into String")
  def re(_re, "match?", [nil], _, _), do: false

  def re(re, "===", [s], _, _) do
    if is_binary(s), do: set_last(match(re, s)) != nil, else: false
  end

  def re({:regex, src, _}, "source", [], _, _), do: src

  def re({:regex, _, flags}, "options", [], _, _) do
    Enum.sum(for {c, n} <- [{"i", 1}, {"x", 2}, {"m", 4}], String.contains?(flags, c), do: n)
  end
  def re(re, "to_s", [], _, _), do: to_s(re)
  def re(re, "inspect", [], _, _), do: inspect(re)
  def re({:regex, _, flags}, "casefold?", [], _, _), do: String.contains?(flags, "i")
  def re({:regex, src, flags} = re, "named_captures", [], _, _) do
    if elem(cached(re), 1) == [], do: {:hash, []}, else: {:hash, src |> written_names(String.contains?(flags, "x")) |> Enum.with_index(1) |> then(fn all -> for n <- all |> Enum.map(&elem(&1, 0)) |> Enum.uniq(), do: {n, for({^n, i} <- all, do: i)} end)}
  end

  def re(re, "names", [], _, _), do: (with {:twice, names} <- elem(cached(re), 1), do: Enum.uniq(names))
  def re(a, "==", [b], _, _), do: a == b
  def re(re, "freeze", [], _, _), do: re
  def re(re, n, _, _, _), do: RubyError.raise!("NoMethodError", "undefined method '#{n}' for #{inspect(re)}:Regexp")

  # (none was set: there's no `Regexp.timeout=`)
  def klass("timeout", []), do: nil

  def klass("new", [src | rest]) do
    {rest, limit} = own_limit(rest)
    check_limit(limit)
    new(src, opts(List.first(rest)))
  end

  def klass("compile", args), do: klass("new", args)
  def klass(n, [s]) when n in ["escape", "quote"], do: escape(s)

  # (of nothing: matches nothing)
  def klass("union", none) when none in [[], [[]]], do: klass("new", ["(?!)"])
  def klass("union", [{:regex, _, _} = r]), do: r
  def klass("union", [[{:regex, _, _} = r]]), do: r

  def klass("union", args) do
    items = if match?([l] when is_list(l), args), do: hd(args), else: args
    src = Enum.map_join(items, "|", fn {:regex, _, _} = r -> to_s(r); s -> escape(s) end)
    {:regex, src, ""}
  end

  # `Regexp.new(src, timeout: 1.0)`: every match is given up in under a second (see
  # Regexp::TimeoutError), which keeps a limit of a second or more
  defp own_limit(rest) do
    case List.last(rest) do
      {:hash, [{{:sym, "timeout"}, limit}]} -> {Enum.drop(rest, -1), limit}
      _ -> {rest, nil}
    end
  end

  defp check_limit(nil), do: :ok
  defp check_limit(t) when is_number(t) and t >= 1, do: :ok
  defp check_limit(t) when is_number(t) and t <= 0, do: RubyError.raise!("ArgumentError", "invalid timeout: #{t}")

  defp check_limit(t) when is_number(t),
    do: RubyError.raise!("ArgumentError", "timeout: #{t} is shorter than RuBEAM's own limit, which gives up a match in under a second and can't be changed: leave timeout: out, or give 1 or more")

  defp check_limit(t), do: RubyError.raise!("TypeError", "can't convert #{Values.class_of(t)} into Float")

  defp opts(nil), do: ""
  defp opts(false), do: ""
  defp opts(true), do: "i"
  defp opts(s) when is_binary(s), do: s
  defp opts(n) when is_integer(n),
    do: (if Bitwise.band(n, 1) != 0, do: "i", else: "") <> (if Bitwise.band(n, 2) != 0, do: "x", else: "") <> (if Bitwise.band(n, 4) != 0, do: "m", else: "")

  def md(m, "[]", [n], _, _) when is_integer(n), do: group(m, n)

  # `m.integer_at(:year)`, `m.integer_at(2, 16)`: the group as a number, nil when it isn't there
  def md(m, "integer_at", [n | base], blk, env) do
    with s when is_binary(s) <- md(m, "[]", [n], blk, env),
         do: RuBEAM.Interpreter.call(s, "to_i", base, nil, nil, env)
  end

  def md(m, "[]", [{:sym, n}], _, _), do: group(m, n)
  def md(m, "[]", [n], _, _) when is_binary(n), do: group(m, n)
  def md({:match, _, idxs, _} = m, n, [], _, _) when n in ["to_a"], do: Enum.map(0..(length(idxs) - 1), &group(m, &1))
  def md({:match, _, idxs, _} = m, "captures", [], _, _), do: if(length(idxs) > 1, do: Enum.map(1..(length(idxs) - 1), &group(m, &1)), else: [])
  def md({:match, _, _, named} = m, "named_captures", [], _, _), do: {:hash, Enum.map(named, fn {k, _} -> {k, group(m, k)} end)}
  def md({:match, _, _, named}, "names", [], _, _), do: Enum.map(named, &elem(&1, 0))
  # m[1, 3], m[1..2]: Array#[] on to_a
  def md(m, "[]", args, blk, env) when length(args) == 2 or (length(args) == 1 and is_tuple(hd(args)) and elem(hd(args), 0) == :range),
    do: RuBEAM.Builtins.call(md(m, "to_a", [], nil, env), "[]", args, blk, env)

  def md(m, "deconstruct", [], blk, env), do: md(m, "captures", [], blk, env)
  def md(m, "match", [n], _, _), do: group(m, n)
  def md(m, "match_length", [n], _, _), do: (g = group(m, n); g && Str.length(g))
  def md(m, "string", [], _, _), do: elem(m, 1)
  def md(m, "pre_match", [], _, _), do: pre_match(m)
  def md(m, "offset", [n], blk, env), do: [md(m, "begin", [n], blk, env), md(m, "end", [n], blk, env)]
  def md(m, "post_match", [], _, _), do: post_match(m)
  def md(m, "to_s", [], _, _), do: group(m, 0)
  def md({:match, _, idxs, _}, n, [], _, _) when n in ["size", "length"], do: length(idxs)
  def md({:match, s, _, _} = m, "begin", [n], _, _), do: (case place(m, n) do {b, _} when b >= 0 -> char_index(s, b); _ -> nil end)
  def md({:match, s, _, _} = m, "end", [n], _, _), do: (case place(m, n) do {b, l} when b >= 0 -> char_index(s, b + l); _ -> nil end)
  def md(m, "values_at", ns, _, _), do: Enum.map(ns, &group(m, with({:sym, n} <- &1, do: n)))

  # (`in {year:, month:}`: up to the first name asked for that there isn't)
  def md({:match, _, _, named} = m, "deconstruct_keys", [nil], _, _), do: {:hash, Enum.map(named, fn {n, _} -> {{:sym, n}, group(m, n)} end)}

  def md({:match, _, _, named} = m, "deconstruct_keys", [keys], _, _) when is_list(keys) do
    names =
      Enum.take_while(if(length(keys) > length(named), do: [], else: keys), fn
        {:sym, n} -> List.keymember?(named, n, 0)
        k -> RubyError.raise!("TypeError", "wrong argument type #{Values.class_of(k)} (expected Symbol)")
      end)

    {:hash, names |> Enum.uniq() |> Enum.map(fn {:sym, n} = k -> {k, group(m, n)} end)}
  end

  def md(_, "deconstruct_keys", [x], _, _), do: RubyError.raise!("TypeError", "wrong argument type #{Values.class_of(x)} (expected Array)")

  def md({:match, _, idxs, named} = m, "inspect", [], _, env) do
    # (which name is which group: by where they matched)
    {groups, _} =
      Enum.map_reduce(1..(length(idxs) - 1)//1, named, fn i, left ->
        at = Enum.at(idxs, i)
        name = Enum.find(left, &(elem(&1, 1) == at))
        {" #{if name, do: elem(name, 0), else: i}:#{Interpreter.inspect_value(group(m, i), env)}", List.delete(left, name)}
      end)

    "#<MatchData #{Interpreter.inspect_value(group(m, 0), env)}#{groups}>"
  end

  # anything else is an Object method (nil?, is_a?, …): see Builtins.call
  def md(_, _, _, _, _), do: :__not_md__

  # where a group matched, by its number or name
  defp place({:match, _, idxs, _}, n) when is_integer(n), do: Enum.at(idxs, n)
  defp place(m, {:sym, n}), do: place(m, n)

  defp place({:match, _, _, named}, n) do
    case List.keyfind(named, n, 0) do
      {_, at} -> at
      nil -> RubyError.raise!("IndexError", "undefined group name reference: #{n}")
    end
  end

  # (their places are the groups' numbers: a name missed here would read another group)
  defp all_written(src, flags, count) do
    names = written_names(src, String.contains?(flags, "x"))
    if length(names) != count, do: RubyError.raise!("NotImplementedError", "a name given to several groups of /#{src}/, whose groups RuBEAM can't tell apart: give each its own name")
    names
  end

  # `\k<x>` where several groups are named x: Ruby takes the last of them that fits, PCRE the first that matched
  defp any_of_name(source, names) do
    Regex.replace(~r/\\(?:k(?:<([^>\\()]+)>|'([^'\\()]+)')|.)/su, source, fn all, a, b ->
      case for({n, i} <- Enum.with_index(names, 1), n == a <> b, do: "\\g{#{i}}") do
        [_, _ | _] = several -> "(?>#{several |> Enum.reverse() |> Enum.join("|")})"
        _ -> all
      end
    end)
  end

  # The names of a pattern's groups, as they're written: not those in a class, a comment or after a backslash
  defp written_names(src, x?), do: group_names(src, x?, 0, [], [])

  # (outer: whether whitespace and comments are left out, in each group that's open: `(?-x:…)`, `(?x)`)
  defp group_names(<<>>, _, _, _, acc), do: Enum.reverse(acc)
  defp group_names(<<?\\, _::utf8, rest::binary>>, x?, class, outer, acc), do: group_names(rest, x?, class, outer, acc)
  defp group_names("[" <> rest, x?, class, outer, acc), do: group_names(rest, x?, class + 1, outer, acc)
  defp group_names("]" <> rest, x?, class, outer, acc) when class > 0, do: group_names(rest, x?, class - 1, outer, acc)
  defp group_names("(?#" <> rest, x?, 0, outer, acc), do: rest |> after_first(")") |> group_names(x?, 0, outer, acc)
  defp group_names("#" <> rest, true, 0, outer, acc), do: rest |> after_first("\n") |> group_names(true, 0, outer, acc)

  defp group_names("(?'" <> rest, x?, 0, outer, acc),
    do: (case :binary.split(rest, "'") do [name, rest] -> group_names(rest, x?, 0, [x? | outer], [name | acc]); [_] -> Enum.reverse(acc) end)

  defp group_names("(?<" <> rest, x?, 0, outer, acc) do
    case rest do
      <<c, _::binary>> when c in [?=, ?!] -> group_names(rest, x?, 0, [x? | outer], acc)
      _ -> (case :binary.split(rest, ">") do [name, rest] -> group_names(rest, x?, 0, [x? | outer], [name | acc]); [_] -> Enum.reverse(acc) end)
    end
  end

  defp group_names("(" <> rest, x?, 0, outer, acc) do
    case Regex.run(~r/\A\?([a-z]*)(?:-([a-z]*))?([:)])/, rest) do
      [all, on, off, ends] ->
        now = if String.contains?(off, "x"), do: false, else: x? or String.contains?(on, "x")
        rest = binary_part(rest, byte_size(all), byte_size(rest) - byte_size(all))
        # (`(?x)`: to the end of the group it's in)
        group_names(rest, now, 0, if(ends == ":", do: [x? | outer], else: outer), acc)

      nil ->
        group_names(rest, x?, 0, [x? | outer], acc)
    end
  end

  defp group_names(")" <> rest, _, 0, [before | outer], acc), do: group_names(rest, before, 0, outer, acc)
  defp group_names(<<_, rest::binary>>, x?, class, outer, acc), do: group_names(rest, x?, class, outer, acc)

  defp after_first(s, sep), do: (case :binary.split(s, sep) do [_, rest] -> rest; [_] -> "" end)
end
