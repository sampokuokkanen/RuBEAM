defmodule RuBEAM.Lexer do
  @moduledoc """
  Hand-written lexer for Ruby syntax.

  Tokens are `{type, value, line, space_before?}`. Types:

    :int :float :ident :const :ivar :cvar :gvar :label :sym :kw :op :nl :eof
    :str     value = {parts, interpolated?}   parts: [{:s, text} | {:code, src, line}]
    :dsym    value = parts
    :regex   value = {parts, flags}
    :words / :symbols   value = [parts], a word each
    :xstr    value = parts
  """

  defmodule Error do
    defexception [:message, :line]
  end

  @keywords ~w(alias and begin BEGIN break case class def defined? do else elsif end END ensure
               false for if in module next nil not or redo rescue retry return self super then
               true undef unless until when while yield __FILE__ __LINE__)

  @ops ~w(**= <=> === ... <<= >>= &&= ||= ** == != >= <= && || << >> =~ !~ .. :: -> => += -= *= /= %= |= &= ^= &.
          + - * / % = < > ! & | ^ ~ ? : , . ; \( \) [ ] { } @)

  # A newline after one of these doesn't end the statement.
  @continuation ~w(+ - * / % ** == != < > <= >= <=> === =~ !~ && || & | ^ << >> = += -= *= /= %= **= ||= &&= |= &= ^= <<= >>=
                   , \( [ { . &. :: -> => ? : !)

  @value_end_ops [")", "]", "}"]
  @value_end_kws ~w(end self nil true false)

  def tokenize(src, line \\ 1) do
    st = %{line: line, sp: false, toks: [], skip: 0, bol: true}

    src
    |> lex(st)
    |> Enum.reverse()
    |> cleanup_newlines()
  end

  defp err(st, msg), do: raise(Error, message: msg, line: st.line)

  defp emit(st, type, val, line \\ nil),
    do: %{st | toks: [{type, val, line || st.line, st.sp} | st.toks], sp: false, bol: false}

  # ---------------------------------------------------------------------
  defp lex("", st), do: emit(st, :nl, nil) |> emit(:eof, nil) |> Map.fetch!(:toks)

  defp lex("__END__" <> rest, %{bol: true} = st) when rest == "" or binary_part(rest, 0, 1) == "\n",
    do: lex("", st)

  defp lex("=begin" <> rest, %{bol: true} = st) do
    case :binary.match(rest, "\n=end") do
      {i, _} ->
        skipped = binary_part(rest, 0, i)
        after_end = binary_part(rest, i + 5, byte_size(rest) - i - 5)
        after_end = after_end |> String.split("\n", parts: 2) |> Enum.at(1, "")
        lex(after_end, %{st | line: st.line + count_nl(skipped) + 2, bol: true})

      :nomatch ->
        err(st, "embedded document meets end of file")
    end
  end

  defp lex("\\\n" <> rest, st), do: lex(rest, %{st | line: st.line + 1, sp: true})
  defp lex("\\\r\n" <> rest, st), do: lex(rest, %{st | line: st.line + 1, sp: true})
  defp lex(<<c, rest::binary>>, st) when c in [?\s, ?\t, ?\r], do: lex(rest, %{st | sp: true})

  defp lex("#" <> rest, st) do
    case :binary.match(rest, "\n") do
      {i, _} -> lex(binary_part(rest, i, byte_size(rest) - i), st)
      :nomatch -> lex("", st)
    end
  end

  defp lex("\n" <> rest, st) do
    st = emit(st, :nl, nil)
    lex(rest, %{st | line: st.line + 1 + st.skip, skip: 0, sp: true, bol: true})
  end

  # --- numbers ---
  defp lex(<<c, _::binary>> = bin, st) when c in ?0..?9, do: lex_number(bin, st)

  # --- identifiers, constants, keywords, labels ---
  defp lex(<<c::utf8, _::binary>> = bin, st) when c in ?a..?z or c == ?_ or c > 127 do
    {name, rest} = take_ident(bin)
    # (`self::class` too)
    after_dot = prev_is_dot?(st) or match?([{:op, "::", _, _} | _], st.toks)

    {name, rest} =
      case rest do
        <<s, "=", n, _::binary>> when s in [??, ?!] and n in [?=, ?~] -> {name <> <<s>>, binary_part(rest, 1, byte_size(rest) - 1)}
        <<s, "=", _::binary>> when s in [??, ?!] -> {name, rest}
        <<s, _::binary>> when s in [??, ?!] -> {name <> <<s>>, binary_part(rest, 1, byte_size(rest) - 1)}
        _ -> {name, rest}
      end

    cond do
      label?(rest, st) and not after_dot -> lex(drop1(rest), emit(st, :label, name))
      name in @keywords and not after_dot -> lex(rest, emit(st, :kw, name))
      true -> lex(rest, emit(st, :ident, name))
    end
  end

  defp lex(<<c, _::binary>> = bin, st) when c in ?A..?Z do
    {name, rest} = take_ident(bin)

    # (`def Integer?`, `NIL? ? a : b`: a method's name)
    {name, rest, method} =
      case rest do
        <<s, n, _::binary>> when s in [??, ?!] and n not in [?=, ?~] -> {name <> <<s>>, drop1(rest), true}
        _ -> {name, rest, false}
      end

    cond do
      method -> lex(rest, emit(st, :ident, name))
      label?(rest, st) -> lex(drop1(rest), emit(st, :label, name))
      prev_is_dot?(st) and match?(<<"(", _::binary>>, rest) -> lex(rest, emit(st, :ident, name))
      true -> lex(rest, emit(st, :const, name))
    end
  end

  defp lex(<<"@@", c, _::binary>> = bin, st) when c in ?a..?z or c in ?A..?Z or c == ?_ do
    {name, rest} = take_ident(binary_part(bin, 2, byte_size(bin) - 2))
    lex(rest, emit(st, :cvar, "@@" <> name))
  end

  defp lex(<<"@", c, _::binary>> = bin, st) when c in ?a..?z or c in ?A..?Z or c == ?_ do
    {name, rest} = take_ident(drop1(bin))
    lex(rest, emit(st, :ivar, "@" <> name))
  end

  defp lex(<<"$", c, _::binary>> = bin, st) when c in ?a..?z or c in ?A..?Z or c == ?_ do
    {name, rest} = take_ident(drop1(bin))
    lex(rest, emit(st, :gvar, "$" <> name))
  end

  # $1 … $99
  defp lex(<<"$", c, d, rest::binary>>, st) when c in ?1..?9 and d in ?0..?9,
    do: lex(rest, emit(st, :gvar, <<"$", c, d>>))

  # `$-I`, `$-w`: the interpreter's option variables
  defp lex(<<"$-", c, rest::binary>>, st) when c in ?a..?z or c in ?A..?Z,
    do: lex(rest, emit(st, :gvar, <<"$-", c>>))

  defp lex(<<"$", c, rest::binary>>, st) when c in ~c"!@&`'+~=/\\,;.<>_0123456789*$?:\"",
    do: lex(rest, emit(st, :gvar, <<"$", c>>))

  # --- strings ---
  defp lex("\"" <> rest, st), do: string_token(rest, "\"", nil, :dq, st)
  defp lex("'" <> rest, st), do: string_token(rest, "'", nil, :sq, st)

  defp lex("`" <> rest, st) do
    {parts, rest, line} = scan(rest, "`", nil, :dq, st.line)
    lex(rest, %{emit(st, :xstr, parts) | line: line})
  end

  # --- symbols ---
  # (`c ? "'":'"'`)
  defp lex(<<":", q, _::binary>> = bin, %{sp: false, toks: [{t, _, _, _} | _]} = st) when q in [?", ?'] and t in [:str, :int, :ident, :const, :ivar] do
    if ternary_open?(st), do: lex_op(bin, st), else: quoted_symbol(bin, st)
  end

  defp lex(<<":", q, _::binary>> = bin, st) when q in [?", ?'], do: quoted_symbol(bin, st)

  defp lex(<<":", c::utf8, _::binary>> = bin, st)
       when (c in ?a..?z or c in ?A..?Z or c == ?_ or c == ?@ or c == ?$ or c > 127) do
    rest = drop1(bin)
    {prefix, rest} =
      case rest do
        "@@" <> r -> {"@@", r}
        "@" <> r -> {"@", r}
        "$" <> r -> {"$", r}
        r -> {"", r}
      end

    {name, rest} = take_ident(rest)

    {name, rest} =
      case rest do
        <<s, n, _::binary>> when s in [??, ?!] and n != ?= -> {name <> <<s>>, drop1(rest)}
        <<s>> when s in [??, ?!] -> {name <> <<s>>, ""}
        <<"=", n, _::binary>> when n not in [?=, ?~, ?>] and prefix == "" -> {name <> "=", drop1(rest)}
        _ -> {name, rest}
      end

    lex(rest, emit(st, :sym, prefix <> name))
  end

  defp lex(<<":", rest::binary>> = bin, st) do
    op_sym =
      if not match?("::" <> _, bin) and literal_ok?(st, rest),
        do: Enum.find(~w([]= [] <=> === == =~ != !~ ** << >> <= >= +@ -@ + - * / % < > ! & | ^ ~), &String.starts_with?(rest, &1))

    case op_sym do
      nil -> lex_op(bin, st)
      op -> lex(binary_part(rest, byte_size(op), byte_size(rest) - byte_size(op)), emit(st, :sym, op))
    end
  end

  # --- percent literals ---
  defp lex(<<"%", t, d, rest::binary>>, st) when t in ~c"wWiIqQrxs" and d in ~c"([{<|!/^\"'#@~:,.-+$%`;*&=?" do
    if literal_ok?(st, <<t>>) and not names?(st), do: percent(t, d, rest, st), else: lex_op(<<"%", t, d, rest::binary>>, st)
  end

  defp lex(<<"%", d, rest::binary>> = bin, st) when d in ~c"([{<|!^" do
    if literal_ok?(st, <<d>>), do: percent(?Q, d, rest, st), else: lex_op(bin, st)
  end

  # (`x %"a"` may divide)
  defp lex(<<"%", d, rest::binary>> = bin, st) when d in ~c"\"'/" do
    if literal_ok?(st, <<d>>) and not match?([{:ident, _, _, _} | _], st.toks) and not names?(st), do: percent(?Q, d, rest, st), else: lex_op(bin, st)
  end

  # --- regex ---
  defp lex("/" <> rest, st) do
    # `c /= 10`: after an identifier, `/= ` is the operator (as Ruby decides for a local)
    op_assign = match?(<<"= ", _::binary>>, rest) and match?([{:ident, _, _, _} | _], st.toks)

    if not op_assign and not names?(st) and not divides?(st, rest) and (literal_ok?(st, rest) or body_here?(st, rest)) do
      {parts, rest, line} = scan(rest, "/", nil, :regex, st.line)
      {flags, rest} = take_while(rest, &(&1 in ~c"imxonesu"))
      lex(rest, %{emit(st, :regex, {parts, flags}) | line: line})
    else
      lex_op("/" <> rest, st)
    end
  end

  # --- heredocs ---
  defp lex(<<"<<", k, c, _::binary>> = bin, st)
       when k in [?~, ?-] and (c in ?A..?Z or c in ?a..?z or c == ?_ or c in [?", ?']),
       do: heredoc(binary_part(bin, 3, byte_size(bin) - 3), k, <<c>>, st)

  defp lex(<<"<<", c, _::binary>> = bin, st) when c in ?A..?Z or c in [?", ?'] do
    if literal_ok?(st, drop1(drop1(bin))),
      do: heredoc(binary_part(bin, 2, byte_size(bin) - 2), nil, <<c>>, st),
      else: lex_op(bin, st)
  end

  # --- character literal ?a ---
  # (escaped: ?\n, ?\s, ?\\, ?\C-a)
  defp lex(<<"?\\", c::utf8, rest::binary>> = bin, st) do
    if literal_ok?(st, "\\") do
      line = st.line
      {text, rest, _} = escape(:dq, c, rest, nil, nil, line)
      lex(rest, emit(st, :str, {[{:s, text}], false}))
    else
      lex_op(bin, st)
    end
  end

  defp lex(<<"?", c::utf8, rest::binary>>, st)
       when c not in [?\s, ?\n, ?\t, ?\r] do
    next_is_word = match?(<<n, _::binary>> when n in ?a..?z or n in ?A..?Z or n in ?0..?9 or n == ?_, rest)

    if literal_ok?(st, <<c::utf8>>) and not next_is_word,
      do: lex(rest, emit(st, :str, {[{:s, <<c::utf8>>}], false})),
      else: lex_op("?" <> <<c::utf8, rest::binary>>, st)
  end

  defp lex(bin, st), do: lex_op(bin, st)

  # ---------------------------------------------------------------------
  # the operator the text starts with (in @ops' order: longest first)
  for op <- @ops, do: defp(op(<<unquote(op), _::binary>>), do: unquote(op))
  defp op(_), do: nil

  defp quoted_symbol(<<":", q, rest::binary>>, st) do
    {parts, rest, line} = scan(rest, <<q>>, nil, if(q == ?", do: :dq, else: :sq), st.line)
    lex(rest, %{emit(st, :dsym, parts) | line: line})
  end

  defp lex_op(bin, st) do
    case op(bin) do
      nil ->
        err(st, "unexpected character #{inspect(String.first(bin))}")

      ";" ->
        lex(drop1(bin), emit(st, :nl, nil))

      op ->
        lex(binary_part(bin, byte_size(op), byte_size(bin) - byte_size(op)), emit(st, :op, op))
    end
  end

  defp lex_number(bin, st) do
    {tok, rest} =
      case bin do
        <<"0", x, _::binary>> when x in [?x, ?X] -> radix(drop1(drop1(bin)), 16)
        <<"0", x, _::binary>> when x in [?b, ?B] -> radix(drop1(drop1(bin)), 2)
        <<"0", x, _::binary>> when x in [?o, ?O] -> radix(drop1(drop1(bin)), 8)
        <<"0", x, _::binary>> when x in [?d, ?D] -> radix(drop1(drop1(bin)), 10)
        _ -> decimal(bin)
      end

    lex(rest, emit(st, elem(tok, 0), elem(tok, 1)))
  end

  defp radix(bin, base) do
    {digits, rest} = take_while(bin, &(&1 in ?0..?9 or &1 in ?a..?f or &1 in ?A..?F or &1 == ?_))
    {{:int, String.to_integer(String.replace(digits, "_", ""), base)}, rest}
  end

  defp decimal(bin) do
    {int, rest} = take_while(bin, &(&1 in ?0..?9 or &1 == ?_))

    {frac, rest} =
      case rest do
        <<".", d, _::binary>> when d in ?0..?9 ->
          {f, r} = take_while(drop1(rest), &(&1 in ?0..?9 or &1 == ?_))
          {"." <> f, r}

        _ ->
          {"", rest}
      end

    {exp, rest} =
      case rest do
        <<e, s, d, _::binary>> when e in [?e, ?E] and s in [?+, ?-] and d in ?0..?9 ->
          {x, r} = take_while(binary_part(rest, 2, byte_size(rest) - 2), &(&1 in ?0..?9))
          {<<e, s>> <> x, r}

        <<e, d, _::binary>> when e in [?e, ?E] and d in ?0..?9 ->
          {x, r} = take_while(drop1(rest), &(&1 in ?0..?9))
          {"e" <> x, r}

        _ ->
          {"", rest}
      end

    clean = String.replace(int <> frac, "_", "")

    if exp == "" and match?(<<"r", _::binary>>, rest) and not match?(<<"r", c, _::binary>> when c in ?a..?z or c in ?0..?9 or c == ?_, rest) do
      digits = String.replace(clean, ".", "")
      {{:rational, {String.to_integer(digits), Integer.pow(10, max(byte_size(frac |> String.replace("_", "")) - 1, 0))}}, drop1(rest)}
    else
      decimal(clean, frac, exp, rest)
    end
  end

  defp decimal(clean, frac, exp, rest) do
    if frac == "" and exp == "" do
      {{:int, String.to_integer(clean, if(match?(<<"0", _, _::binary>>, clean), do: 8, else: 10))}, rest}
    else
      f = if frac == "", do: clean <> ".0", else: clean
      {{:float, String.to_float(f <> String.downcase(exp))}, rest}
    end
  end

  defp string_token(rest, close, open, mode, st) do
    line0 = st.line
    {parts, rest, line} = scan(rest, close, open, mode, st.line)

    # `"limit=": v` — a quoted hash key / keyword label
    plain = Enum.all?(parts, &match?({:s, _}, &1))

    cond do
      not label?(rest, st) ->
        st = emit(st, :str, {parts, mode == :dq}, line0)
        lex(rest, %{st | line: line})

      plain ->
        name = Enum.map_join(parts, fn {:s, s} -> s end)
        lex(drop1(rest), %{emit(st, :label, name, line0) | line: line})

      # `"#{name}_blob": v` is `:"#{name}_blob" => v`
      true ->
        st = %{emit(st, :dsym, parts, line0) | line: line}
        lex(drop1(rest), emit(st, :op, "=>"))
    end
  end

  @pairs %{?( => ?), ?[ => ?], ?{ => ?}, ?< => ?>}

  defp percent(t, d, rest, st) do
    {open, close} =
      case Map.fetch(@pairs, d) do
        {:ok, c} -> {<<d>>, <<c>>}
        :error -> {nil, <<d>>}
      end

    line0 = st.line

    {tok, val, rest, line} =
      case t do
        w when w in [?w, ?W, ?i, ?I] ->
          {parts, rest, line} = scan(rest, close, open, if(w in [?w, ?i], do: :sq_words, else: :dq_words), st.line)
          words = parts |> Enum.chunk_by(&(&1 == :space)) |> Enum.reject(&(hd(&1) in [:space, {:s, ""}]))
          {if(w in [?w, ?W], do: :words, else: :symbols), words, rest, line}

        ?q ->
          {parts, rest, line} = scan(rest, close, open, :sq, st.line)
          {:str, {parts, false}, rest, line}

        # `%s(a b)`: a symbol
        ?s ->
          {parts, rest, line} = scan(rest, close, open, :sq, st.line)
          {:dsym, parts, rest, line}

        ?Q ->
          {parts, rest, line} = scan(rest, close, open, :dq, st.line)
          {:str, {parts, true}, rest, line}

        # `%x{stty size}`: a command, as between backticks
        ?x ->
          {parts, rest, line} = scan(rest, close, open, :dq, st.line)
          {:xstr, parts, rest, line}

        ?r ->
          {parts, rest, line} = scan(rest, close, open, :regex, st.line)
          {flags, rest} = take_while(rest, &(&1 in ~c"imxonesu"))
          {:regex, {parts, flags}, rest, line}
      end

    st = emit(st, tok, val, line0)
    lex(rest, %{st | line: line})
  end

  # Heredoc body starts on the next line; we splice it out of the source and
  # remember how many lines to skip when we reach that newline.
  defp heredoc(bin, kind, first, st) do
    {mode, id, rest} =
      case first do
        q when q in ["\"", "'"] ->
          [id, rest] = String.split(drop1(bin), q, parts: 2)
          {if(q == "'", do: :sq_raw, else: :dq), id, rest}

        _ ->
          {id, rest} = take_ident(bin)
          {:dq, id, rest}
      end

    {line_rest, after_nl} =
      case String.split(rest, "\n", parts: 2) do
        [a, b] -> {a, b}
        [a] -> {a, ""}
      end

    lines = String.split(after_nl, "\n")

    {body, remaining} =
      Enum.split_while(lines, fn l ->
        if kind in [?~, ?-], do: String.trim(l) != id, else: l != id
      end)

    if remaining == [], do: err(st, "can't find string \"#{id}\" anywhere before EOF")
    remaining = tl(remaining)

    body = if kind == ?~, do: dedent(body), else: body
    text = if body == [], do: "", else: Enum.join(body, "\n") <> "\n"

    {parts, _, _} =
      case mode do
        :sq_raw -> {[{:s, text}], "", 0}
        :dq -> scan(text, nil, nil, :dq, st.line + 1)
      end

    st = emit(st, :str, {parts, mode == :dq})
    new_src = line_rest <> "\n" <> Enum.join(remaining, "\n")
    lex(new_src, %{st | skip: st.skip + length(body) + 1})
  end

  defp dedent(lines) do
    indent =
      lines
      |> Enum.reject(&(String.trim(&1) == ""))
      |> Enum.map(fn l -> byte_size(l) - byte_size(String.trim_leading(l, " ")) end)
      |> Enum.min(fn -> 0 end)

    Enum.map(lines, fn l ->
      if byte_size(l) >= indent, do: binary_part(l, indent, byte_size(l) - indent), else: String.trim_leading(l)
    end)
  end

  # ---------------------------------------------------------------------
  # String scanning. mode: :dq (escapes + #{}), :sq (only \\ and \close), :regex (raw + #{})
  # close == nil scans to end of input (heredoc bodies).
  # Returns {parts, rest_after_close, line}.

  def scan(bin, close, open, mode, line), do: do_scan(bin, close, open, mode, line, 0, [], [])

  defp do_scan("", nil, _open, _mode, line, _d, buf, parts), do: {finish(buf, parts), "", line}

  defp do_scan("", _close, _open, _mode, line, _d, _buf, _parts),
    do: raise(Error, message: "unterminated string meets end of file", line: line)

  defp do_scan(<<"\\", c::utf8, rest::binary>>, close, open, mode, line, d, buf, parts) do
    {text, rest, line} = escape(mode, c, rest, close, open, line)
    do_scan(rest, close, open, mode, line, d, [buf, text], parts)
  end

  # (`%w[a b\ c]`: what stands between two words)
  defp do_scan(<<c, rest::binary>>, close, open, mode, line, d, buf, parts) when mode in [:sq_words, :dq_words] and c in ~c" \t\r\n\f\v",
    do: do_scan(rest, close, open, mode, if(c == ?\n, do: line + 1, else: line), d, [], [:space | flush(buf, parts)])

  defp do_scan(<<"\#{", rest::binary>>, close, open, mode, line, d, buf, parts) when mode in [:dq, :dq_words, :regex] do
    {code, rest, line2} = scan_code(rest, line, 1, [])
    do_scan(rest, close, open, mode, line2, d, [], [{:code, code, line} | flush(buf, parts)])
  end

  defp do_scan(<<"#", c, _::binary>> = bin, close, open, mode, line, d, buf, parts)
       when mode in [:dq, :dq_words] and c in [?@, ?$] do
    rest = drop1(bin)
    {sigil, r} = if match?("@@" <> _, rest), do: {"@@", binary_part(rest, 2, byte_size(rest) - 2)}, else: {<<c>>, drop1(rest)}
    {name, r2} = take_ident(r)

    if name == "",
      do: do_scan(rest, close, open, mode, line, d, [buf, "#"], parts),
      else: do_scan(r2, close, open, mode, line, d, [], [{:code, sigil <> name, line} | flush(buf, parts)])
  end

  defp do_scan(<<c::utf8, rest::binary>>, close, open, mode, line, d, buf, parts) do
    ch = <<c::utf8>>

    cond do
      open != nil and ch == open ->
        do_scan(rest, close, open, mode, line, d + 1, [buf, ch], parts)

      ch == close and d > 0 ->
        do_scan(rest, close, open, mode, line, d - 1, [buf, ch], parts)

      ch == close ->
        {finish(buf, parts), rest, line}

      ch == "\n" ->
        do_scan(rest, close, open, mode, line + 1, d, [buf, ch], parts)

      true ->
        do_scan(rest, close, open, mode, line, d, [buf, ch], parts)
    end
  end

  defp flush(buf, parts) do
    case IO.iodata_to_binary(buf) do
      "" -> parts
      s -> [{:s, s} | parts]
    end
  end

  defp finish(buf, parts) do
    case flush(buf, parts) |> Enum.reverse() do
      [] -> [{:s, ""}]
      ps -> ps
    end
  end

  defp escape(mode, c, rest, _close, _open, line) when mode in [:sq_words, :dq_words] and c in ~c" \t\r\n\f\v",
    do: {<<c>>, rest, if(c == ?\n, do: line + 1, else: line)}

  defp escape(:sq_words, c, rest, close, open, line), do: escape(:sq, c, rest, close, open, line)
  defp escape(:dq_words, c, rest, close, open, line), do: escape(:dq, c, rest, close, open, line)

  defp escape(:dq, c, rest, _close, _open, line) do
    case c do
      ?n -> {"\n", rest, line}
      ?t -> {"\t", rest, line}
      ?s -> {" ", rest, line}
      ?r -> {"\r", rest, line}
      # up to three octal digits: "\0", "\033", "\211"
      _ when c in ?0..?7 ->
        {more, _} = take_while(binary_part(rest, 0, min(2, byte_size(rest))), &(&1 in ?0..?7))
        {<<String.to_integer(<<c>> <> more, 8)>>, binary_part(rest, byte_size(more), byte_size(rest) - byte_size(more)), line}

      ?e -> {<<27>>, rest, line}
      ?a -> {<<7>>, rest, line}
      ?b -> {<<8>>, rest, line}
      ?f -> {<<12>>, rest, line}
      ?v -> {<<11>>, rest, line}
      ?\n -> {"", rest, line + 1}
      ?u -> unicode_escape(rest, line)
      # \C-a and \ca (control), \M-a (the high bit)
      ?C when binary_part(rest, 0, 1) == "-" -> modified(drop1(rest), line, &control/1)
      ?c -> modified(rest, line, &control/1)
      ?M when binary_part(rest, 0, 1) == "-" -> modified(drop1(rest), line, &Bitwise.bor(&1, 0x80))
      ?x -> hex_escape(rest, line)
      _ -> {<<c::utf8>>, rest, if(c == ?\n, do: line + 1, else: line)}
    end
  end

  defp escape(:sq, c, rest, close, open, line) do
    ch = <<c::utf8>>
    if ch == "\\" or ch == close or ch == open, do: {ch, rest, line}, else: {"\\" <> ch, rest, line + if(c == ?\n, do: 1, else: 0)}
  end

  # (a line that goes on: neither is a part of the regexp)
  defp escape(:regex, ?\n, rest, _, _, line), do: {"", rest, line + 1}

  defp escape(:regex, c, rest, close, _open, line) do
    ch = <<c::utf8>>
    if ch == close and close == "/", do: {ch, rest, line}, else: {"\\" <> ch, rest, line}
  end

  defp modified(rest, line, fun) do
    {<<c>>, rest, line} =
      case rest do
        <<"\\", c::utf8, rest::binary>> -> escape(:dq, c, rest, nil, nil, line)
        <<c, rest::binary>> -> {<<c>>, rest, line}
      end

    {<<fun.(c)>>, rest, line}
  end

  defp control(??), do: 127
  defp control(c), do: Bitwise.band(c, 0x9F)

  defp unicode_escape("{" <> rest, line) do
    [hexes, rest] = String.split(rest, "}", parts: 2)
    chars = hexes |> String.split() |> Enum.map(&<<String.to_integer(&1, 16)::utf8>>)
    {Enum.join(chars), rest, line}
  end

  defp unicode_escape(<<h::binary-size(4), rest::binary>>, line),
    do: {<<String.to_integer(h, 16)::utf8>>, rest, line}

  defp hex_escape(rest, line) do
    {h, rest} = take_while(rest, &(&1 in ?0..?9 or &1 in ?a..?f or &1 in ?A..?F))
    {h, extra} = String.split_at(h, 2)
    {<<String.to_integer(h, 16)>>, extra <> rest, line}
  end

  # Raw source inside #{ ... }, honoring nested braces and string literals.
  defp scan_code("", line, _d, _acc), do: raise(Error, message: "unterminated interpolation", line: line)
  defp scan_code("}" <> rest, line, 1, acc), do: {IO.iodata_to_binary(Enum.reverse(acc)), rest, line}
  defp scan_code("}" <> rest, line, d, acc), do: scan_code(rest, line, d - 1, ["}" | acc])
  defp scan_code("{" <> rest, line, d, acc), do: scan_code(rest, line, d + 1, ["{" | acc])
  defp scan_code("\n" <> rest, line, d, acc), do: scan_code(rest, line + 1, d, ["\n" | acc])

  # (an escaped character, in a regexp: `#{d.gsub(/[\\\"\[\]]/, …)}` in optparse.rb,
  # where the \" doesn't start a string)
  defp scan_code(<<"\\", c::utf8, rest::binary>>, line, d, acc) when c != ?\n,
    do: scan_code(rest, line, d, [<<"\\", c::utf8>> | acc])

  # ($' and $/ are variables)
  defp scan_code(<<"$", c, rest::binary>>, line, d, acc) when c in [?', ?", ?/], do: scan_code(rest, line, d, [<<"$", c>> | acc])

  defp scan_code(<<q, rest::binary>>, line, d, acc) when q in [?", ?'] do
    {lit, rest} = raw_string(rest, q, [<<q>>])
    scan_code(rest, line, d, [lit | acc])
  end

  # (`#{base.sub(%r{/+\z}, "")}`, `%q('})`: up to its own bracket)
  defp scan_code(<<"%", t, o, rest::binary>>, line, d, acc) when t in ~c"rqQwWiIx" and is_map_key(@pairs, o) do
    with true <- regexp_here?(acc), {lit, rest} <- raw_percent(rest, o, @pairs[o], 0, [<<"%", t, o>>]) do
      scan_code(rest, line + count_nl(lit), d, [lit | acc])
    else
      _ -> scan_code(<<t, o, rest::binary>>, line, d, ["%" | acc])
    end
  end

  # (a regexp's quotes and braces: `#{s.gsub(/'[^']*'/, "")}`. After a value, `/` divides)
  defp scan_code("/" <> rest, line, d, acc) do
    with true <- regexp_here?(acc), {lit, rest} <- raw_regexp(rest, ["/"]) do
      scan_code(rest, line, d, [lit | acc])
    else
      _ -> scan_code(rest, line, d, ["/" | acc])
    end
  end

  defp scan_code(<<c::utf8, rest::binary>>, line, d, acc), do: scan_code(rest, line, d, [<<c::utf8>> | acc])

  defp regexp_here?([c | acc]) when c in [" ", "\t", "\n"], do: regexp_here?(acc)
  defp regexp_here?([]), do: true
  defp regexp_here?([c | _]), do: c in ["(", ",", "=", "~", "!", "|", "&", "{", "[", ";", "?", ":"]

  defp raw_percent(<<"\\", c::utf8, rest::binary>>, o, cl, d, acc), do: raw_percent(rest, o, cl, d, [<<"\\", c::utf8>> | acc])
  defp raw_percent(<<cl, rest::binary>>, _, cl, 0, acc), do: {IO.iodata_to_binary(Enum.reverse([<<cl>> | acc])), rest}
  defp raw_percent(<<cl, rest::binary>>, o, cl, d, acc), do: raw_percent(rest, o, cl, d - 1, [<<cl>> | acc])
  defp raw_percent(<<o, rest::binary>>, o, cl, d, acc), do: raw_percent(rest, o, cl, d + 1, [<<o>> | acc])
  defp raw_percent(<<c::utf8, rest::binary>>, o, cl, d, acc), do: raw_percent(rest, o, cl, d, [<<c::utf8>> | acc])
  defp raw_percent(_, _, _, _, _), do: nil

  # up to the closing slash, on this line (nil: there's none, so it was no regexp).
  # An unescaped slash closes it inside `[…]` too, as in CRuby.
  defp raw_regexp(<<"\\", c::utf8, rest::binary>>, acc), do: raw_regexp(rest, [<<"\\", c::utf8>> | acc])
  defp raw_regexp("/" <> rest, acc), do: {IO.iodata_to_binary(Enum.reverse(["/" | acc])), rest}
  defp raw_regexp(<<c::utf8, rest::binary>>, acc) when c != ?\n, do: raw_regexp(rest, [<<c::utf8>> | acc])
  defp raw_regexp(_, _), do: nil

  defp raw_string("", _q, acc), do: {IO.iodata_to_binary(Enum.reverse(acc)), ""}
  defp raw_string(<<"\\", c::utf8, rest::binary>>, q, acc), do: raw_string(rest, q, [<<"\\", c::utf8>> | acc])
  defp raw_string(<<q, rest::binary>>, q, acc), do: {IO.iodata_to_binary(Enum.reverse([<<q>> | acc])), rest}
  defp raw_string(<<c::utf8, rest::binary>>, q, acc), do: raw_string(rest, q, [<<c::utf8>> | acc])

  # ---------------------------------------------------------------------
  defp take_ident(bin), do: take_while(bin, &(&1 in ?a..?z or &1 in ?A..?Z or &1 in ?0..?9 or &1 == ?_ or &1 > 127))

  defp take_while(bin, f), do: take_while(bin, f, 0)

  defp take_while(bin, f, n) do
    case bin do
      <<_::binary-size(^n), c::utf8, _::binary>> ->
        if f.(c), do: take_while(bin, f, n + byte_size(<<c::utf8>>)), else: split(bin, n)

      _ ->
        split(bin, n)
    end
  end

  defp split(bin, n), do: {binary_part(bin, 0, n), binary_part(bin, n, byte_size(bin) - n)}
  defp drop1(<<_::utf8, rest::binary>>), do: rest
  defp count_nl(s), do: s |> :binary.matches("\n") |> length()

  defp label?(<<":", c, _::binary>>, st) when c != ?:, do: not ternary_open?(st)
  defp label?(":", st), do: not ternary_open?(st)
  defp label?(_, _), do: false

  # `a ? b : c` — don't read `b :` as a label while a ternary is open on this
  # line at this bracket depth (`c ? f(x, k: v) : y`: `k:` is a label).
  defp ternary_open?(st), do: ternary_open?(st.toks, 0, 0)

  defp ternary_open?([], _depth, n), do: n > 0
  defp ternary_open?([{:nl, _, _, _} | _], _depth, n), do: n > 0
  defp ternary_open?([{:op, c, _, _} | rest], depth, n) when c in [")", "]", "}"], do: ternary_open?(rest, depth + 1, n)
  defp ternary_open?([{:op, o, _, _} | _], 0, n) when o in ["(", "[", "{"], do: n > 0
  defp ternary_open?([{:op, o, _, _} | rest], depth, n) when o in ["(", "[", "{"], do: ternary_open?(rest, depth - 1, n)
  defp ternary_open?([{:op, "?", _, _} | rest], 0, n), do: ternary_open?(rest, 0, n + 1)
  defp ternary_open?([{:op, ":", _, _} | rest], 0, n), do: ternary_open?(rest, 0, n - 1)
  defp ternary_open?([_ | rest], depth, n), do: ternary_open?(rest, depth, n)

  defp prev_is_dot?(%{toks: [{:op, op, _, _} | _]}) when op in [".", "&."], do: true
  defp prev_is_dot?(%{toks: [{:kw, "def", _, _} | _]}), do: true
  defp prev_is_dot?(_), do: false

  # `alias / search`, `alias % at`: a method's name follows
  defp names?(%{toks: [{:kw, k, _, _} | _]}), do: k in ["alias", "undef"]
  defp names?(_), do: false

  # `def pattern(s) /[#{s}]/ end`: the body, after its parameters
  defp body_here?(%{toks: [{:op, ")", _, _} | toks], sp: true}, <<c, _::binary>>) when c not in [?\s, ?\n, ?=], do: def_params?(toks, 0)
  defp body_here?(_, _), do: false

  defp def_params?([{:op, "(", _, _}, _, {:kw, "def", _, _} | _], 0), do: true
  defp def_params?([{:op, "(", _, _} | _], 0), do: false
  defp def_params?([{:op, "(", _, _} | rest], d), do: def_params?(rest, d - 1)
  defp def_params?([{:op, ")", _, _} | rest], d), do: def_params?(rest, d + 1)
  defp def_params?([{:nl, _, _, _} | _], _), do: false
  defp def_params?([_ | rest], d), do: def_params?(rest, d)
  defp def_params?([], _), do: false

  # `y /z`, with y a parameter or assigned above in this method: a division, as Ruby decides by the locals
  defp divides?(%{sp: true, toks: [{:ident, n, _, _} | before]}, _), do: assigned?(before, n, [])
  defp divides?(_, _), do: false

  # (`since`: what comes after the token, for the def's parameters)
  defp assigned?([{:kw, "def", _, _} | _], n, since) do
    since |> Enum.take_while(&(not match?({:op, ")", _, _}, &1) and elem(&1, 0) != :nl)) |> Enum.drop(1) |> Enum.any?(&match?({t, ^n, _, _} when t in [:ident, :label], &1))
  end

  defp assigned?([{:op, o, _, _}, {:ident, n, _, _} | _], n, _) when o in ["=", "+=", "-=", "*=", "||="], do: true
  defp assigned?([t | rest], n, since), do: assigned?(rest, n, [t | since])
  defp assigned?([], _, _), do: false

  # Can a literal (regex, %w, heredoc, :op symbol, unary op) start here?
  defp literal_ok?(st, next) do
    space_after = match?(<<c, _::binary>> when c in [?\s, ?\n, ?\t], next) or next == ""

    case st.toks do
      [] -> true
      [{:nl, _, _, _} | _] -> true
      # a method name: `def /(other)`, `def self.%(x)`, `x./(y)`
      [{:kw, "def", _, _} | _] -> false
      [{:op, op, _, _} | _] when op in [".", "&."] -> false
      [{:op, op, _, _} | _] -> op not in @value_end_ops
      [{:kw, kw, _, _} | _] -> kw not in @value_end_kws
      [{:label, _, _, _} | _] -> true
      [{:ident, _, _, _} | _] -> st.sp and not space_after
      # `alias :eql? :==`
      [{:sym, _, _, _}, {:kw, "alias", _, _} | _] -> st.sp and not space_after
      _ -> false
    end
  end

  # Drop newlines that can't end a statement: after binary operators / commas /
  # openers, and before a leading `.method` chain.
  defp cleanup_newlines(toks), do: cleanup(toks, [])

  defp cleanup([], acc), do: Enum.reverse(acc)

  # (runs collapse first: comment lines inside a `.method` chain leave several)
  defp cleanup([{:nl, _, _, _} = nl, {:nl, _, _, _} | rest], acc), do: cleanup([nl | rest], acc)
  defp cleanup([{:nl, _, _, _} | rest], [{:nl, _, _, _} | _] = acc), do: cleanup(rest, acc)
  defp cleanup([{:nl, _, _, _} | rest], []), do: cleanup(rest, [])

  defp cleanup([{:nl, _, _, _} = nl | rest], [prev | _] = acc) do
    # (`def !`: a name)
    named = match?([_, {:kw, "def", _, _} | _], acc)

    cont =
      case prev do
        {:op, _, _, _} when named -> false
        # `render x, &` at the end of a line: the method's block, passed on
        {:op, "&", _, _} -> not match?([_, {:op, o, _, _} | _] when o in [",", "("], acc)
        {:op, op, _, _} -> op in @continuation
        {:kw, kw, _, _} -> kw in ~w(and or not)
        _ -> false
      end

    leading_dot = match?([{:op, op, _, _} | _] when op in [".", "&."], rest)

    if cont or leading_dot, do: cleanup(rest, acc), else: cleanup(rest, [nl | acc])
  end

  defp cleanup([t | rest], acc), do: cleanup(rest, [t | acc])
end
