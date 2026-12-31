defmodule RuBEAM.Native.Markdown do
  @moduledoc """
  Redcarpet's parser and its HTML renderers (`shims/redcarpet.rb`): a port of the
  C of redcarpet 3.6.1 (markdown.c, html.c, autolink.c, houdini_*.c, html_smartypants.c),
  Copyright (c) 2009, Natacha Porté; Copyright (c) 2015, Vicent Marti; MIT license.

  It keeps the C's shape, function by function and with its quirks, as the output
  has to be the same byte for byte. Rendering can't be a pass after parsing: what
  a span's callback returns decides how the text after it is read (nil: "not a
  link after all"), and some constructs take back bytes already written.

  A callback is one of the C's own (`:c`; `:toc` for HTML_TOC's), or a method of
  a Ruby renderer (`:ruby`), called through the lambda the shim gives. The
  renderer is a value: each call returns it as the method left it, and it's
  threaded through the parse in `st`.

    * `cx`: what stays the same for a document (extensions, callbacks, references)
    * `st`: what changes: the renderer, the footnotes used, the table of contents
    * a buffer (`ob`) is `[bytes | pieces, last first]`
    * text is `bin, p, e`: a binary, and where to start and stop in it
    * `d`: the working buffers the C would have in use, which is its nesting limit

  Characters are classed as in the C locale. (CRuby on macOS asks the user's,
  where bytes over 127 can be letters; on Linux a UTF-8 locale has none.)
  """
  import Bitwise
  alias RuBEAM.{Interpreter, Obj, RubyError, Values}

  @max_nesting 16
  # the C's buffers don't grow past this: what doesn't fit is left out, so a
  # document can't be made that fills the memory
  @max_buffer 16 * 1024 * 1024

  # extensions, in the order of shims/redcarpet.rb
  @no_intra 1
  @tables 2
  @fenced 4
  @no_indented 8
  @autolink 16
  @strikethrough 32
  @underline 64
  @highlight 128
  @quote 256
  @lax 512
  @space_headers 1024
  @superscript 2048
  @footnotes 4096

  # options of the HTML renderers, likewise
  @escape 1
  @skip_html 2
  @skip_images 4
  @skip_links 8
  @prettify 16
  @skip_style 32
  @safelink 64
  @toc 128
  @hard_wrap 256
  @xhtml 512

  @html ~w(block_code block_quote block_html header hrule list list_item paragraph table table_row table_cell footnotes
    footnote_def autolink codespan double_emphasis emphasis underline highlight quote image linebreak link raw_html
    triple_emphasis strikethrough superscript footnote_ref normal_text)a
  @html_toc ~w(footnotes footnote_def codespan double_emphasis emphasis underline highlight quote triple_emphasis
    strikethrough superscript footnote_ref)a
  @names Map.new(@html ++ ~w(entity doc_header doc_footer)a, &{Atom.to_string(&1), &1})

  @block_tags ~w(p dl del form footer details div figure ul fieldset figcaption header h6 pre math video script section
    noscript blockquote hgroup hr h1 style center summary nav audio iframe ol ins table article aside canvas dd abbr
    output h5 tfoot h4 h3 h2 address)

  defguardp is_digit(c) when c in ?0..?9
  defguardp is_alpha(c) when c in ?a..?z or c in ?A..?Z
  defguardp is_alnum(c) when is_alpha(c) or is_digit(c)
  defguardp is_space(c) when c == ?\s or c in 9..13
  defguardp is_punct(c) when c in 33..47 or c in 58..64 or c in 91..96 or c in 123..126
  # markdown.c's own _isspace: tabs and returns are gone by then
  defguardp is_blank(c) when c == ?\s or c == ?\n

  @doc """
  `[output, renderer]`. `kind`: "html", "html_toc" or "base"; `mine`: names of the
  callbacks that are the renderer's own methods; `attrs`: the attributes of every
  link, as text (nil: none).
  """
  def render(text, ext, [kind, flags, mine, attrs, toc_min, toc_max], renderer, call) do
    cb = callbacks(kind, flags, mine)
    {doc, refs, notes} = references(text, ext)

    cx = %{
      cb: cb,
      call: call,
      flags: flags,
      attrs: attrs,
      toc: {toc_min, toc_max},
      active: active(cb, ext),
      refs: refs,
      notes: notes,
      no_intra: on?(ext, @no_intra),
      tables: on?(ext, @tables),
      fenced: on?(ext, @fenced),
      indented: not on?(ext, @no_indented),
      underline: on?(ext, @underline),
      lax: on?(ext, @lax),
      space_headers: on?(ext, @space_headers),
      footnotes: on?(ext, @footnotes)
    }

    st = %{rndr: renderer, in_link: false, used: [], nums: %{}, level: 0, offset: 0}

    {ob, st} = block(:doc_header, new(), st, cx, [])
    {ob, st} = blocks(ob, st, cx, doc, 0, byte_size(doc), 0)
    {ob, st} = footnote_list(ob, st, cx)
    {ob, st} = block(:doc_footer, ob, st, cx, [])
    [flat(ob), st.rndr]
  end

  defp on?(flags, bit), do: (flags &&& bit) != 0

  defp callbacks(kind, flags, mine) do
    own =
      case kind do
        "html" -> Map.new(@html, &{&1, :c}) |> Map.drop(skipped(flags))
        "html_toc" -> Map.new(@html_toc, &{&1, :c}) |> Map.merge(%{header: :toc, link: :toc, doc_footer: :toc})
        "base" -> %{}
      end

    Enum.reduce(mine, own, fn name, cb -> Map.put(cb, Map.fetch!(@names, name), :ruby) end)
  end

  defp skipped(flags) do
    if(on?(flags, @skip_images), do: [:image], else: []) ++
      if(on?(flags, @skip_links), do: [:link, :autolink], else: []) ++
      if(on?(flags, @skip_html ||| @escape), do: [:block_html], else: [])
  end

  # the characters that start something, by byte: a tuple, as every byte of the text is looked up
  defp active(cb, ext) do
    emph? = is_map_key(cb, :emphasis) or is_map_key(cb, :double_emphasis) or is_map_key(cb, :triple_emphasis)
    link? = is_map_key(cb, :image) or is_map_key(cb, :link)

    on =
      [{?<, :langle, true}, {?\\, :escape, true}, {?&, :entity, true}, {?*, :emphasis, emph?}, {?_, :emphasis, emph?},
       {?~, :emphasis, emph? and on?(ext, @strikethrough)}, {?=, :emphasis, emph? and on?(ext, @highlight)},
       {?", :quote, emph? and on?(ext, @quote)}, {?`, :codespan, is_map_key(cb, :codespan)},
       {?\n, :linebreak, is_map_key(cb, :linebreak)}, {?[, :link, link?}, {?:, :url, on?(ext, @autolink)},
       {?@, :email, on?(ext, @autolink)}, {?w, :www, on?(ext, @autolink)}, {?^, :superscript, on?(ext, @superscript)}]

    :erlang.make_tuple(256, nil, for({c, action, true} <- on, do: {c + 1, action}))
  end

  # ------------------------------------------------------------------ buffers

  defp new, do: [0]

  defp put(ob, ""), do: ob
  defp put([n | pieces], s) when is_binary(s) and n + byte_size(s) <= @max_buffer, do: [n + byte_size(s), s | pieces]
  defp put(ob, s) when is_binary(s), do: ob

  defp put([n | pieces] = ob, io) do
    case IO.iodata_to_binary(io) do
      "" -> ob
      s when n + byte_size(s) <= @max_buffer -> [n + byte_size(s), s | pieces]
      # (what fits of it, as the C writes one after the other)
      _ -> Enum.reduce(io, ob, &put(&2, if(is_integer(&1), do: <<&1>>, else: &1)))
    end
  end

  defp flat([_]), do: ""
  defp flat([_, s]), do: s
  defp flat([_ | pieces]), do: pieces |> :lists.reverse() |> IO.iodata_to_binary()

  defp last_byte([_]), do: nil
  defp last_byte([_, s | _]), do: :binary.last(s)

  defp drop([_] = ob, _), do: ob
  defp drop(ob, 0), do: ob

  defp drop([n, s | pieces], k) do
    case byte_size(s) do
      size when size <= k -> drop([n - size | pieces], k - size)
      size -> [n - k, binary_part(s, 0, size - k) | pieces]
    end
  end

  defp drop_spaces(ob), do: if(last_byte(ob) == ?\s, do: ob |> drop(1) |> drop_spaces(), else: ob)

  # ------------------------------------------------------------------ reading

  # past the end it's 0, as after a C string
  defp at(bin, i) do
    case bin do
      <<_::binary-size(^i), c, _::binary>> -> c
      _ -> 0
    end
  end

  defp from(bin, i) do
    case bin do
      <<_::binary-size(^i), rest::binary>> -> rest
      _ -> ""
    end
  end

  defp slice(bin, p, e) when e > p, do: binary_part(bin, p, e - p)
  defp slice(_, _, _), do: ""

  # The loops over text start with a clause that matches a byte: that way the
  # compiler makes no binary of the rest at each step

  # where the first `c` is from p on, or e. (The BIF takes 0.12 us however far that
  # is, the loop 3.5 ns a byte)
  defp find(bin, p, e, c) when e - p > 24 do
    case :binary.match(bin, <<c>>, scope: {p, e - p}) do
      {i, 1} -> i
      :nomatch -> e
    end
  end

  defp find(bin, p, e, c), do: find_(from(bin, p), p, e, c)
  defp find_(<<x, rest::binary>>, p, e, c) when p < e, do: if(x == c, do: p, else: find_(rest, p + 1, e, c))
  defp find_(_, _, e, _), do: e

  # the start of the next line, or e
  defp next_line(bin, p, e), do: min(find(bin, p, e, ?\n) + 1, e)

  # past every `c`
  defp skip(bin, p, e, c), do: skip_(from(bin, p), p, e, c)
  defp skip_(<<c, rest::binary>>, p, e, c) when p < e, do: skip_(rest, p + 1, e, c)
  defp skip_(_, p, _, _), do: p

  defp skip_blank(bin, p, e), do: if(p < e and is_blank(at(bin, p)), do: skip_blank(bin, p + 1, e), else: p)
  defp skip_digits(bin, p, e), do: if(p < e and is_digit(at(bin, p)), do: skip_digits(bin, p + 1, e), else: p)
  defp skip_alnum(bin, p, e), do: if(p < e and is_alnum(at(bin, p)), do: skip_alnum(bin, p + 1, e), else: p)

  # back from e over every `c`, no further than p
  defp back(bin, p, e, c), do: if(e > p and at(bin, e - 1) == c, do: back(bin, p, e - 1, c), else: e)
  defp back_blank(bin, p, e), do: if(e > p and is_blank(at(bin, e - 1)), do: back_blank(bin, p, e - 1), else: e)

  # up to 3 spaces
  defp indent(bin, p, e, max \\ 3)
  defp indent(bin, p, e, max) when max > 0 and p < e, do: if(at(bin, p) == ?\s, do: indent(bin, p + 1, e, max - 1), else: p)
  defp indent(_, p, _, _), do: p

  # ------------------------------------------------------------------ callbacks

  # a renderer's method, its answer put in ob: {answered?, ob, st}
  defp ruby(name, ob, st, cx, args) do
    {a, b, c} =
      case args do
        [] -> {nil, nil, nil}
        [a] -> {a, nil, nil}
        [a, b] -> {a, b, nil}
        [a, b, c] -> {a, b, c}
      end

    [answer, rndr] = Interpreter.call_block(cx.call, [st.rndr, Atom.to_string(name), a, b, c], nil)
    st = %{st | rndr: rndr}

    case answer do
      nil -> {false, ob, st}
      s when is_binary(s) -> {true, put(ob, s), st}
      # (a SafeBuffer)
      %Obj{ivars: %{__value__: s}} when is_binary(s) -> {true, put(ob, s), st}
      other -> RubyError.raise!("TypeError", "wrong argument type #{shown(other)} (expected String)")
    end
  end

  defp shown(x) when is_boolean(x), do: Atom.to_string(x)
  defp shown(x), do: Values.class_of(x)

  # a callback whose answer doesn't matter to the parser
  defp block(name, ob, st, cx, args) do
    case cx.cb do
      %{^name => :c} ->
        {html(name, ob, cx, args), st}

      %{^name => :ruby} ->
        {_, ob, st} = ruby(name, ob, st, cx, args)
        {ob, st}

      %{^name => :toc} ->
        toc(name, ob, st, cx, args)

      _ ->
        {ob, st}
    end
  end

  # one that can refuse: {false, …}, and the text is read again as it stands. One
  # that isn't there refuses too (the C jumps to a null pointer: a renderer
  # derived from Base with double_emphasis but not emphasis)
  defp span(name, ob, st, cx, args) do
    case cx.cb do
      %{^name => :c} ->
        case html(name, ob, cx, args) do
          nil -> {false, ob, st}
          ob -> {true, ob, st}
        end

      %{^name => :ruby} ->
        ruby(name, ob, st, cx, args)

      %{^name => :toc} ->
        {ob, st} = toc(name, ob, st, cx, args)
        {true, ob, st}

      _ ->
        {false, ob, st}
    end
  end

  defp text(ob, st, %{cb: %{normal_text: :c}}, bin, p, e), do: {if(e > p, do: put(ob, escape(slice(bin, p, e))), else: ob), st}
  # (called for an empty text too, between two spans)
  defp text(ob, st, %{cb: %{normal_text: :ruby}} = cx, bin, p, e), do: block(:normal_text, ob, st, cx, [slice(bin, p, e)])
  defp text(ob, st, _, bin, p, e), do: {put(ob, slice(bin, p, e)), st}

  # ------------------------------------------------------------------ spans

  defp inline(ob, st, _, _, _, _, d) when d > @max_nesting, do: {ob, st}
  defp inline(ob, st, cx, bin, p, e, d), do: inline(ob, st, cx, bin, p, p, p, e, d)

  # i: what's written so far; from: where to look for the next active character;
  # consumed: where the last construct ended
  defp inline(ob, st, cx, bin, i, from, consumed, e, d) when i < e do
    {stop, action} = next_active(from(bin, from), from, e, cx.active)
    {ob, st} = text(ob, st, cx, bin, i, stop)

    if action == nil do
      {ob, st}
    else
      case char(action, ob, st, cx, bin, stop, stop - consumed, e, d) do
        {nil, ob, st} -> inline(ob, st, cx, bin, stop, stop + 1, consumed, e, d)
        {next, ob, st} -> inline(ob, st, cx, bin, next, next, next, e, d)
      end
    end
  end

  defp inline(ob, st, _, _, _, _, _, _, _), do: {ob, st}

  defp next_active(<<c, rest::binary>>, i, e, active) when i < e do
    case elem(active, c) do
      nil -> next_active(rest, i + 1, e, active)
      action -> {i, action}
    end
  end

  defp next_active(_, _, e, _), do: {e, nil}

  # char(action, …, p, offset, e, d): the construct starting at p, with `offset`
  # bytes before it that are still text. {where it ends or nil, ob, st}

  defp char(:emphasis, ob, st, cx, bin, p, offset, e, d) do
    c = at(bin, p)
    size = e - p
    n = min(skip(bin, p, min(e, p + 4), c) - p, 4)
    after_it = at(bin, p + n)

    cond do
      cx.no_intra and offset > 0 and is_alnum(at(bin, p - 1)) -> {nil, ob, st}
      # (strikethrough and highlight take two characters)
      size > 2 and n == 1 and (c in [?~, ?=] or is_blank(after_it)) -> {nil, ob, st}
      size > 2 and n == 1 -> emph1(ob, st, cx, bin, p + 1, e, c, d)
      size > 3 and n == 2 and not is_blank(after_it) -> emph2(ob, st, cx, bin, p + 2, e, c, d)
      size > 4 and n == 3 and c not in [?~, ?=] and not is_blank(after_it) -> emph3(ob, st, cx, bin, p + 3, p + 3, e, c, d)
      true -> {nil, ob, st}
    end
  end

  defp char(:codespan, ob, st, cx, bin, p, _, e, _), do: fenced_span(:codespan, ob, st, cx, bin, p, e, ?`)
  defp char(:quote, ob, st, cx, bin, p, _, e, _), do: fenced_span(:quote, ob, st, cx, bin, p, e, ?")

  # a newline after two spaces
  defp char(:linebreak, ob, st, cx, bin, p, offset, _, _) do
    if offset >= 2 and at(bin, p - 1) == ?\s and at(bin, p - 2) == ?\s do
      {done?, ob, st} = span(:linebreak, drop_spaces(ob), st, cx, [])
      {if(done?, do: p + 1), ob, st}
    else
      {nil, ob, st}
    end
  end

  defp char(:escape, ob, st, cx, bin, p, _, e, _) do
    cond do
      p + 1 >= e -> {p + 2, put(ob, "\\"), st}
      # (0: the C looks the character up with strchr, which finds the string's end)
      at(bin, p + 1) not in ~c"\\`*_{}[]()#+-.!:|&<>^~=\0" -> {nil, ob, st}
      true ->
        {ob, st} = text(ob, st, cx, bin, p + 1, p + 2)
        {p + 2, ob, st}
    end
  end

  defp char(:entity, ob, st, cx, bin, p, _, e, _) do
    q = if p + 1 < e and at(bin, p + 1) == ?#, do: p + 2, else: p + 1
    q = skip_alnum(bin, q, e)

    cond do
      q >= e or at(bin, q) != ?; ->
        {nil, ob, st}

      is_map_key(cx.cb, :entity) ->
        {ob, st} = block(:entity, ob, st, cx, [slice(bin, p, q + 1)])
        {q + 1, ob, st}

      true ->
        {q + 1, put(ob, slice(bin, p, q + 1)), st}
    end
  end

  defp char(:langle, ob, st, cx, bin, p, _, e, _) do
    case tag_end(bin, p, e) do
      {next, type} when next - p > 2 ->
        {done?, ob, st} =
          if type != nil and is_map_key(cx.cb, :autolink),
            do: span(:autolink, ob, st, cx, [unescape(slice(bin, p + 1, next - 1)), {:sym, type}]),
            else: span(:raw_html, ob, st, cx, [slice(bin, p, next)])

        {if(done?, do: next), ob, st}

      _ ->
        {nil, ob, st}
    end
  end

  defp char(:url, ob, st, cx, bin, p, offset, e, _) do
    with true <- autolinks?(cx, st, :autolink), {next, start} <- url(bin, p, offset, e),
      do: autolinked(ob, st, cx, bin, p, start, next, "url"),
      else: (_ -> {nil, ob, st})
  end

  defp char(:email, ob, st, cx, bin, p, offset, e, _) do
    with true <- autolinks?(cx, st, :autolink), {next, start} <- email(bin, p, offset, e),
      do: autolinked(ob, st, cx, bin, p, start, next, "email"),
      else: (_ -> {nil, ob, st})
  end

  defp char(:www, ob, st, cx, bin, p, offset, e, _) do
    with true <- autolinks?(cx, st, :link), next when is_integer(next) <- www(bin, p, offset, e) do
      {content, st} = text(new(), st, cx, bin, p, next)
      # (what the callback answers isn't asked, here and for the other two)
      {_, ob, st} = span(:link, ob, st, cx, ["http://" <> slice(bin, p, next), nil, flat(content)])
      {next, ob, st}
    else
      _ -> {nil, ob, st}
    end
  end

  defp char(:superscript, ob, st, cx, bin, p, _, e, d) do
    paren? = at(bin, p + 1) == ?(

    cond do
      not is_map_key(cx.cb, :superscript) or e - p < 2 ->
        {nil, ob, st}

      paren? ->
        case superscript_end(from(bin, p + 2), p + 2, e, ?() do
          ^e -> {nil, ob, st}
          q when q == p + 2 -> {p + 3, ob, st}
          q -> superscript(ob, st, cx, bin, p + 2, q, q + 1, d)
        end

      true ->
        case until_blank(from(bin, p + 1), p + 1, e) do
          q when q == p + 1 -> {nil, ob, st}
          q -> superscript(ob, st, cx, bin, p + 1, q, q, d)
        end
    end
  end

  defp char(:link, ob, st, cx, bin, p, offset, e, d) do
    img? = offset > 0 and at(bin, p - 1) == ?!

    with true <- is_map_key(cx.cb, if(img?, do: :image, else: :link)),
         # (a [ with no ] after it at all is quickly seen: a text can be nothing else)
         {_, 1} <- :binary.match(bin, "]", scope: {p, e - p}),
         {close, newline?} <- closing_bracket(from(bin, p + 1), p + 1, e, ?[, 1, false) do
      if cx.footnotes and at(bin, p + 1) == ?^,
        do: footnote(ob, st, cx, bin, p, close),
        else: link(ob, st, cx, bin, p, close, newline?, img?, e, d)
    else
      _ -> {nil, ob, st}
    end
  end

  # ---- emphasis

  # The next `c` after p that isn't escaped or in a link, or nil. (When what
  # looked like a link isn't one, the first `c` seen in it.) One after a space
  # closes nothing, so it's passed here, with `step` - 1 characters after it: in
  # "*a *a *a" every star looks at all the others
  defp emph_char(bin, p, e, c, step), do: emph_from(bin, p + 1, e, c, step)

  defp emph_from(bin, p, e, c, step) do
    case emph_stop(from(bin, p), p, e, c, at(bin, p - 1), step) do
      nil -> nil
      {:link, i} -> emph_past_link(bin, i, e, c, step)
      i -> i
    end
  end

  defp emph_stop(<<x, rest::binary>>, i, e, c, prev, step) when i < e do
    cond do
      x != c and x != ?[ -> emph_stop(rest, i + 1, e, c, x, step)
      prev == ?\\ -> emph_stop(rest, i + 1, e, c, x, step)
      x == ?[ -> {:link, i}
      not is_blank(prev) -> i
      step == 1 -> emph_stop(rest, i + 1, e, c, x, step)
      true -> with <<x, rest::binary>> <- rest, do: emph_stop(rest, i + 2, e, c, x, step), else: (_ -> nil)
    end
  end

  defp emph_stop(_, _, _, _, _, _), do: nil

  defp emph_past_link(bin, i, e, c, step) do
    {i, seen} = find_noting(from(bin, i + 1), i + 1, e, ?], c, nil)
    i = skip_blank(bin, i + 1, e)

    close =
      case i < e and at(bin, i) do
        ?[ -> ?]
        ?( -> ?)
        _ -> nil
      end

    cond do
      i >= e -> seen
      close == nil and seen != nil -> seen
      close == nil -> emph_from(bin, i, e, c, step)
      true ->
        {i, seen} = find_noting(from(bin, i + 1), i + 1, e, close, c, seen)
        if i >= e, do: seen, else: emph_from(bin, i + 1, e, c, step)
    end
  end

  # where `stop` is, or e, and the first `c` before it
  defp find_noting(<<x, rest::binary>>, p, e, stop, c, seen) when p < e do
    cond do
      x == stop -> {p, seen}
      x == c and seen == nil -> find_noting(rest, p + 1, e, stop, c, p)
      true -> find_noting(rest, p + 1, e, stop, c, seen)
    end
  end

  defp find_noting(_, _, e, _, _, seen), do: {e, seen}

  # up to a `c` that no space comes before
  defp emph1(ob, st, cx, bin, p, e, c, d) do
    # (one more to skip when it comes from emph3)
    i = if e - p > 1 and at(bin, p) == c and at(bin, p + 1) == c, do: p + 1, else: p

    case emph1_end(cx, bin, i, e, c) do
      nil ->
        {nil, ob, st}

      i ->
        {work, st} = inline(new(), st, cx, bin, p, i, d + 1)
        {done?, ob, st} = span(if(cx.underline and c == ?_, do: :underline, else: :emphasis), ob, st, cx, [flat(work)])
        {if(done?, do: i + 1), ob, st}
    end
  end

  defp emph1_end(cx, bin, i, e, c) do
    case emph_char(bin, i, e, c, 1) do
      nil -> nil
      i when i >= e -> nil
      i -> if is_blank(at(bin, i - 1)) or (cx.no_intra and i + 1 < e and is_alnum(at(bin, i + 1))), do: emph1_end(cx, bin, i, e, c), else: i
    end
  end

  defp emph2(ob, st, cx, bin, p, e, c, d) do
    case emph2_end(bin, p, e, c) do
      nil ->
        {nil, ob, st}

      i ->
        {work, st} = inline(new(), st, cx, bin, p, i, d + 1)
        name = case c do ?~ -> :strikethrough; ?= -> :highlight; _ -> :double_emphasis end
        {done?, ob, st} = span(name, ob, st, cx, [flat(work)])
        {if(done?, do: i + 2), ob, st}
    end
  end

  defp emph2_end(bin, i, e, c) when i < e do
    case emph_char(bin, i, e, c, 2) do
      nil -> nil
      i -> if i + 1 < e and at(bin, i + 1) == c and not is_blank(at(bin, i - 1)), do: i, else: emph2_end(bin, i + 1, e, c)
    end
  end

  defp emph2_end(_, _, _, _), do: nil

  # after three: the first that closes says what they were
  defp emph3(ob, st, cx, bin, p, from, e, c, d) do
    case emph_char(bin, from, e, c, 1) do
      nil ->
        {nil, ob, st}

      i ->
        two? = i + 1 < e and at(bin, i + 1) == c

        cond do
          is_blank(at(bin, i - 1)) ->
            emph3(ob, st, cx, bin, p, i, e, c, d)

          two? and i + 2 < e and at(bin, i + 2) == c and is_map_key(cx.cb, :triple_emphasis) ->
            {work, st} = inline(new(), st, cx, bin, p, i, d + 1)
            {done?, ob, st} = span(:triple_emphasis, ob, st, cx, [flat(work)])
            {if(done?, do: i + 3), ob, st}

          two? ->
            emph1(ob, st, cx, bin, p - 2, e, c, d)

          true ->
            emph2(ob, st, cx, bin, p - 1, e, c, d)
        end
    end
  end

  # ---- `code` and "quotes": as many characters as opened it, spaces inside dropped

  defp fenced_span(name, ob, st, cx, bin, p, e, c) do
    start = skip(bin, p, e, c)
    n = start - p

    case closing_run(from(bin, start), start, e, c, n, 0) do
      nil ->
        {nil, ob, st}

      next ->
        b = skip(bin, start, next, ?\s)
        f = back(bin, start, next - n, ?\s)
        {done?, ob, st} = span(name, ob, st, cx, [if(b < f, do: slice(bin, b, f))])
        {if(done?, do: next), ob, st}
    end
  end

  defp closing_run(<<x, rest::binary>>, i, e, c, n, seen) when i < e do
    cond do
      x != c -> closing_run(rest, i + 1, e, c, n, 0)
      seen + 1 == n -> i + 1
      true -> closing_run(rest, i + 1, e, c, n, seen + 1)
    end
  end

  defp closing_run(_, _, _, _, _, _), do: nil

  # ---- ^superscript

  defp superscript(ob, st, cx, bin, p, e, next, d) do
    {work, st} = inline(new(), st, cx, bin, p, e, d + 1)
    {_, ob, st} = span(:superscript, ob, st, cx, [flat(work)])
    {next, ob, st}
  end

  defp superscript_end(<<c, rest::binary>>, i, e, prev) when i < e and c != ?) and prev != ?\\, do: superscript_end(rest, i + 1, e, c)
  defp superscript_end(_, i, _, _), do: i

  defp until_blank(<<c, rest::binary>>, i, e) when i < e and not is_blank(c), do: until_blank(rest, i + 1, e)
  defp until_blank(_, i, _), do: i

  # ---- <tags> and <http://autolinks>

  # {end, "url" | "email" | nil}, or nil when no tag starts at p
  defp tag_end(bin, p, e) do
    i = if at(bin, p + 1) == ?/, do: p + 2, else: p + 1

    if e - p < 3 or not is_alnum(at(bin, i)) do
      nil
    else
      i = scheme_end(from(bin, i), i, e)

      with true <- i < e and i - p > 1 and at(bin, i) == ?@, next when next != nil <- mail_end(from(bin, i), i, e, 0) do
        {next, "email"}
      else
        _ -> if i < e and i - p > 2 and at(bin, i) == ?:, do: uri_end(bin, i + 1, e), else: tag_close(bin, i, e)
      end
    end
  end

  defp scheme_end(<<c, rest::binary>>, i, e) when i < e and (is_alnum(c) or c in [?., ?+, ?-]), do: scheme_end(rest, i + 1, e)
  defp scheme_end(_, i, _), do: i

  defp mail_end(<<?>, _::binary>>, i, e, 1) when i < e, do: i + 1
  defp mail_end(<<?@, rest::binary>>, i, e, n) when i < e, do: mail_end(rest, i + 1, e, n + 1)
  defp mail_end(<<c, rest::binary>>, i, e, n) when i < e and (is_alnum(c) or c in [?-, ?., ?_]), do: mail_end(rest, i + 1, e, n)
  defp mail_end(_, _, _, _), do: nil

  defp uri_end(bin, start, e) do
    case uri_stop(bin, start, e) do
      i when i >= e -> nil
      i -> if i > start and at(bin, i) == ?>, do: {i + 1, "url"}, else: tag_close(bin, i, e)
    end
  end

  defp uri_stop(bin, i, e) when i < e do
    case at(bin, i) do
      ?\\ -> uri_stop(bin, i + 2, e)
      c when c in [?>, ?', ?", ?\s, ?\n] -> i
      _ -> uri_stop(bin, i + 1, e)
    end
  end

  defp uri_stop(_, i, _), do: i

  defp tag_close(bin, i, e) when i < e do
    case :binary.match(bin, ">", scope: {i, e - i}) do
      {at, 1} -> {at + 1, nil}
      :nomatch -> nil
    end
  end

  defp tag_close(_, _, _), do: nil

  # ---- bare addresses (autolink.c)

  defp autolinks?(cx, st, name), do: is_map_key(cx.cb, name) and not st.in_link

  # (what of the address was written as text before p is taken back)
  defp autolinked(ob, st, cx, bin, p, start, next, type) do
    {_, ob, st} = span(:autolink, drop(ob, p - start), st, cx, [slice(bin, start, next), {:sym, type}])
    {next, ob, st}
  end

  defp www(bin, p, offset, e) do
    before = if offset > 0, do: at(bin, p - 1), else: ?\s

    with true <- is_punct(before) or is_space(before),
         true <- e - p >= 4 and slice(bin, p, p + 4) == "www.",
         i when i != nil <- domain_end(bin, p, e, false),
         next when next > p <- trim_link(bin, p, until_space(from(bin, i), i, e)) do
      next
    else
      _ -> nil
    end
  end

  # {end, start}: the address starts before its @, or its ://
  defp email(bin, p, offset, e) do
    start = back_email(bin, p - offset, p)

    with true <- start < p,
         {i, 1, dots} when dots > 0 and i - p >= 2 <- email_end(from(bin, p), p, e, 0, 0),
         next when next > p <- trim_link(bin, p, i) do
      {next, start}
    else
      _ -> nil
    end
  end

  defp back_email(bin, low, i) when i > low do
    c = at(bin, i - 1)
    if is_alnum(c) or c in [?., ?+, ?-, ?_, 0], do: back_email(bin, low, i - 1), else: i
  end

  defp back_email(_, _, i), do: i

  defp email_end(<<c, rest::binary>>, i, e, ats, dots) when i < e do
    cond do
      is_alnum(c) or c in [?-, ?_] -> email_end(rest, i + 1, e, ats, dots)
      # (two are too many: no need to read on)
      c == ?@ -> if ats == 0, do: email_end(rest, i + 1, e, 1, dots), else: nil
      c == ?. and i < e - 1 -> email_end(rest, i + 1, e, ats, dots + 1)
      true -> {i, ats, dots}
    end
  end

  defp email_end(_, i, _, ats, dots), do: {i, ats, dots}

  defp url(bin, p, offset, e) do
    with true <- e - p >= 4 and at(bin, p + 1) == ?/ and at(bin, p + 2) == ?/,
         start = back_alpha(bin, p - offset, p),
         true <- safe?(bin, start, e),
         i when i != nil <- domain_end(bin, p + 3, e, true),
         next when next > p <- trim_link(bin, p, until_space(from(bin, i), i, e)) do
      {if(at(bin, next - 1) == ?., do: next - 1, else: next), start}
    else
      _ -> nil
    end
  end

  defp back_alpha(bin, low, i), do: if(i > low and is_alpha(at(bin, i - 1)), do: back_alpha(bin, low, i - 1), else: i)

  defp until_space(<<c, rest::binary>>, i, e) when i < e and not is_space(c), do: until_space(rest, i + 1, e)
  defp until_space(_, i, _), do: i

  defp domain_end(bin, p, e, short?) do
    if is_alnum(at(bin, p)) do
      {i, dots} = domain(from(bin, p + 1), p + 1, e - 1, 0)
      if short? or dots > 0, do: i
    end
  end

  defp domain(<<c, rest::binary>>, i, e, dots) when i < e and c in [?., ?:, 0], do: domain(rest, i + 1, e, dots + 1)
  defp domain(<<c, rest::binary>>, i, e, dots) when i < e and (is_alnum(c) or c == ?-), do: domain(rest, i + 1, e, dots)
  defp domain(_, i, _, dots), do: {i, dots}

  # sd_autolink_issafe
  defp safe?(bin, p, e) do
    Enum.any?(["#", "/", "http://", "https://", "ftp://", "mailto:"], fn uri ->
      q = p + byte_size(uri)
      e > q and is_alnum(at(bin, q)) and ascii_downcase(slice(bin, p, q)) == uri
    end)
  end

  defp safe?(link), do: safe?(link, 0, byte_size(link))

  defp ascii_downcase(s), do: for(<<c <- s>>, into: "", do: <<downcase(c)>>)
  defp downcase(c) when c in ?A..?Z, do: c + 32
  defp downcase(c), do: c

  # autolink_delim: punctuation at the end isn't the address's, nor a bracket
  # that doesn't close one in it. Where it ends (p: nothing's left)
  defp trim_link(bin, p, e) do
    e = trim_punct(bin, p, find(bin, p, e, ?<))

    open =
      case e > p and at(bin, e - 1) do
        ?" -> ?"
        ?' -> ?'
        ?) -> ?(
        ?] -> ?[
        ?} -> ?{
        _ -> nil
      end

    if open != nil and not balanced?(slice(bin, p, e), open, at(bin, e - 1), 0), do: e - 1, else: e
  end

  defp trim_punct(bin, p, e) when e > p do
    case at(bin, e - 1) do
      c when c in [??, ?!, ?., ?,, 0] ->
        trim_punct(bin, p, e - 1)

      ?; ->
        amp = entity_start(bin, p, e - 2)
        trim_punct(bin, p, if(amp < e - 2 and at(bin, amp) == ?&, do: amp, else: e - 1))

      _ ->
        e
    end
  end

  defp trim_punct(_, p, _), do: p

  defp entity_start(bin, p, i), do: if(i > p and is_alpha(at(bin, i)), do: entity_start(bin, p, i - 1), else: i)

  # (a quote both opens and closes: it only counts as opening)
  defp balanced?(<<c, rest::binary>>, c, close, n), do: balanced?(rest, c, close, n + 1)
  defp balanced?(<<c, rest::binary>>, open, c, n), do: balanced?(rest, open, c, n - 1)
  defp balanced?(<<_, rest::binary>>, open, close, n), do: balanced?(rest, open, close, n)
  defp balanced?(<<>>, _, _, n), do: n == 0

  # ---- [links](…) and ![images](…)

  # {where, whether there's a newline before it} of the ] that closes, or nil
  defp closing_bracket(<<c, rest::binary>>, i, e, prev, level, newline?) when i < e do
    cond do
      c == ?\n -> closing_bracket(rest, i + 1, e, c, level, true)
      prev == ?\\ -> closing_bracket(rest, i + 1, e, c, level, newline?)
      c == ?[ -> closing_bracket(rest, i + 1, e, c, level + 1, newline?)
      c == ?] and level == 1 -> {i, newline?}
      c == ?] -> closing_bracket(rest, i + 1, e, c, level - 1, newline?)
      true -> closing_bracket(rest, i + 1, e, c, level, newline?)
    end
  end

  defp closing_bracket(_, _, _, _, _, _), do: nil

  defp footnote(ob, st, cx, bin, p, close) do
    id = close - p >= 3 and hash(slice(bin, p + 2, close))

    case cx.notes do
      %{^id => contents} ->
        # (numbered in the order they're first referred to)
        {num, st} =
          case st.nums do
            %{^id => num} -> {num, st}
            nums -> num = map_size(nums) + 1; {num, %{st | nums: Map.put(nums, id, num), used: [{num, contents} | st.used]}}
          end

        {done?, ob, st} = span(:footnote_ref, ob, st, cx, [num])
        {if(done?, do: close + 1), ob, st}

      _ ->
        {nil, ob, st}
    end
  end

  defp link(ob, st, cx, bin, p, close, newline?, img?, e, d) do
    i = skip_blank(bin, close + 1, e)

    # {link, title, where it all ends, working buffers used for them}
    found =
      case i < e and at(bin, i) do
        ?( -> inline_target(bin, skip_blank(bin, i + 1, e), e)
        ?[ -> reference(cx, bin, p, close, newline?, i + 1, find(bin, i + 1, e, ?]), e)
        _ -> with {link, title, _, used} <- reference(cx, bin, p, close, newline?, i, i, e + 1), do: {link, title, close + 1, used}
      end

    case found do
      nil ->
        {nil, ob, st}

      {link, title, next, used} ->
        {content, st} =
          cond do
            close == p + 1 ->
              {nil, st}

            img? ->
              {slice(bin, p + 1, close), st}

            true ->
              # no autolinks in a link's text (but after a link in it there are: the C has one flag, and no count)
              {work, st} = inline(new(), %{st | in_link: true}, cx, bin, p + 1, close, d + used + 1)
              {flat(work), %{st | in_link: false}}
          end

        ob = if img? and last_byte(ob) == ?!, do: drop(ob, 1), else: ob
        {done?, ob, st} = span(if(img?, do: :image, else: :link), ob, st, cx, [link && unescape(link), title, content])
        {if(done?, do: next), ob, st}
    end
  end

  # [text][id], [text][] and [text]
  defp reference(cx, bin, p, close, newline?, b, f, e) do
    {id, used} =
      cond do
        f > b -> {slice(bin, b, f), 0}
        newline? -> {one_line(slice(bin, p + 1, close), ?[, []), 1}
        true -> {slice(bin, p + 1, close), 0}
      end

    if f < e do
      case cx.refs[hash(id)] do
        nil -> nil
        {link, title} -> {link, title, f + 1, used}
      end
    end
  end

  # its newlines are spaces, unless one is there already
  defp one_line(<<?\n, rest::binary>>, ?\s, acc), do: one_line(rest, ?\n, acc)
  defp one_line(<<?\n, rest::binary>>, _, acc), do: one_line(rest, ?\n, [?\s | acc])
  defp one_line(<<c, rest::binary>>, _, acc), do: one_line(rest, c, [c | acc])
  defp one_line(<<>>, _, acc), do: acc |> :lists.reverse() |> :erlang.list_to_binary()

  # (link "title"), from the link on
  defp inline_target(bin, b, e) do
    case target_end(from(bin, b), b, e, 0, at(bin, b - 1)) do
      i when i >= e ->
        nil

      i ->
        titled =
          if at(bin, i) in [?', ?"] do
            case title_end(bin, i + 1, e, at(bin, i), true) do
              close when close >= e ->
                :unclosed

              close ->
                f = back_title(bin, i + 1, close - 1)
                if at(bin, f) in [?', ?"], do: {i, slice(bin, i + 1, f), close}, else: {close, "", close}
            end
          else
            {i, "", i}
          end

        with {f, title, close} <- titled do
          f = back_blank(bin, b, f)
          # <angle brackets> around it
          b = if at(bin, b) == ?<, do: b + 1, else: b
          f = if at(bin, f - 1) == ?>, do: f - 1, else: f
          link = if f > b, do: slice(bin, b, f)
          title = if title != "", do: title
          {link, title, close + 1, if(link, do: 1, else: 0) + if(title, do: 1, else: 0)}
        else
          _ -> nil
        end
    end
  end

  defp target_end(<<c, rest::binary>>, i, e, open, prev) when i < e do
    case c do
      ?\\ -> with <<c, rest::binary>> <- rest, do: target_end(rest, i + 2, e, open, c), else: (_ -> e)
      ?( -> target_end(rest, i + 1, e, open + 1, c)
      ?) when open == 0 -> i
      ?) -> target_end(rest, i + 1, e, open - 1, c)
      c when c in [?', ?"] and is_blank(prev) -> i
      _ -> target_end(rest, i + 1, e, open, c)
    end
  end

  defp target_end(_, _, e, _, _), do: e

  # the ) after the title's last quote
  defp title_end(bin, i, e, mark, inside?) when i < e do
    case at(bin, i) do
      ?\\ -> title_end(bin, i + 2, e, mark, inside?)
      ^mark -> title_end(bin, i + 1, e, mark, false)
      ?) when not inside? -> i
      _ -> title_end(bin, i + 1, e, mark, inside?)
    end
  end

  defp title_end(_, i, _, _, _), do: i

  defp back_title(bin, b, i), do: if(i > b and is_blank(at(bin, i)), do: back_title(bin, b, i - 1), else: i)

  defp unescape(s), do: if(:binary.match(s, "\\") == :nomatch, do: s, else: unescape(s, []))
  defp unescape(<<?\\, c, rest::binary>>, acc), do: unescape(rest, [c | acc])
  defp unescape(<<c, rest::binary>>, acc) when c != ?\\, do: unescape(rest, [c | acc])
  # (a backslash at the end is dropped)
  defp unescape(_, acc), do: acc |> :lists.reverse() |> :erlang.list_to_binary()

  # A reference is known by this alone, as in the C: two names with one hash are one
  defp hash(name), do: hash(name, 0)
  defp hash(<<c, rest::binary>>, h), do: hash(rest, downcase(c) + h * 65599 &&& 0xFFFFFFFF)
  defp hash(<<>>, h), do: h

  # ------------------------------------------------------------------ lines

  # Each says how long what it looks for is at p (0: it isn't there)

  # a line of spaces, with its newline
  defp empty(bin, p, e), do: empty_(from(bin, p), p, p, e)
  defp empty_(<<?\s, rest::binary>>, i, p, e) when i < e, do: empty_(rest, i + 1, p, e)
  defp empty_(<<c, _::binary>>, i, _, e) when i < e and c != ?\n, do: 0
  defp empty_(_, i, p, _), do: i + 1 - p

  defp hrule?(bin, p, e) do
    i = indent(bin, p, e)
    c = at(bin, i)
    e - p >= 3 and i + 2 < e and c in [?*, ?-, ?_] and hrule(from(bin, i), i, e, c, 0)
  end

  defp hrule(<<c, rest::binary>>, i, e, c, n) when i < e, do: hrule(rest, i + 1, e, c, n + 1)
  defp hrule(<<?\s, rest::binary>>, i, e, c, n) when i < e, do: hrule(rest, i + 1, e, c, n)
  defp hrule(<<x, _::binary>>, i, e, _, _) when i < e and x != ?\n, do: false
  defp hrule(_, _, _, _, n), do: n >= 3

  # {length, the fence, what's after it} of a line with a code fence, or nil.
  # `fence`: {character, how many} of the one to close, or nil
  defp codefence(bin, p, e, fence) do
    i = indent(bin, p, e)

    if e - p >= 3 and i + 2 < e and at(bin, i) in [?~, ?`] do
      {c, least} = fence || {at(bin, i), 3}
      after_it = skip(bin, i, e, c)
      n = after_it - i
      if n >= least, do: fence_info(bin, p, skip(bin, after_it, e, ?\s), e, fence, {c, n})
    end
  end

  defp fence_info(bin, p, i, e, fence, this) do
    info =
      if i < e and at(bin, i) == ?{ do
        close = until_brace(from(bin, i + 1), i + 1, e)

        if close < e and at(bin, close) == ?} do
          b = skip_blank(bin, i + 1, close)
          {slice(bin, b, back_blank(bin, b, close)), close + 1}
        end
      else
        close = until_blank(from(bin, i), i, e)
        {slice(bin, i, close), close}
      end

    with {lang, i} <- info,
         # a closing fence has nothing after it
         true <- fence == nil or lang == "",
         stop = skip(bin, i, e, ?\s),
         true <- stop >= e or at(bin, stop) == ?\n do
      {min(stop, e) + 1 - p, this, lang}
    else
      _ -> nil
    end
  end

  defp until_brace(<<c, rest::binary>>, i, e) when i < e and c not in [?}, ?\n], do: until_brace(rest, i + 1, e)
  defp until_brace(_, i, _), do: i

  defp atx?(cx, bin, p, e) do
    at(bin, p) == ?# and (not cx.space_headers or space_or_end?(bin, atx_level(bin, p, e), e))
  end

  defp space_or_end?(bin, i, e), do: i >= e or at(bin, i) == ?\s

  defp atx_level(bin, p, e), do: skip(bin, p, min(e, p + 6), ?#)

  # the level a line of = or - gives the text above it, or 0
  defp underline(bin, p, e) do
    case at(bin, p) do
      c when c in [?=, ?-] ->
        i = skip(bin, skip(bin, p, e, c), e, ?\s)
        if i >= e or at(bin, i) == ?\n, do: if(c == ?=, do: 1, else: 2), else: 0

      _ ->
        0
    end
  end

  defp next_underline?(bin, p, e) do
    i = find(bin, p, e, ?\n) + 1
    i < e and underline(bin, i, e) != 0
  end

  defp quote_prefix(bin, p, e) do
    i = indent(bin, p, e)

    cond do
      i >= e or at(bin, i) != ?> -> 0
      i + 1 < e and at(bin, i + 1) == ?\s -> i + 2 - p
      true -> i + 1 - p
    end
  end

  defp code_prefix(bin, p, e), do: if(e - p > 3 and slice(bin, p, p + 4) == "    ", do: 4, else: 0)

  defp ol_prefix(bin, p, e) do
    b = indent(bin, p, e)
    i = skip_digits(bin, b, e)

    if i > b and i + 1 < e and at(bin, i) == ?. and at(bin, i + 1) == ?\s and not next_underline?(bin, i, e),
      do: i + 2 - p,
      else: 0
  end

  defp ul_prefix(bin, p, e) do
    i = indent(bin, p, e)

    if i + 1 < e and at(bin, i) in [?*, ?+, ?-] and at(bin, i + 1) == ?\s and not next_underline?(bin, i, e),
      do: i + 2 - p,
      else: 0
  end

  # ------------------------------------------------------------------ blocks

  defp blocks(ob, st, _, _, p, e, d) when p >= e or d > @max_nesting, do: {ob, st}

  defp blocks(ob, st, cx, bin, p, e, d) do
    {next, ob, st} = one_block(ob, st, cx, bin, p, e, d)
    blocks(ob, st, cx, bin, next, e, d)
  end

  # the block at p: {where the next one starts, ob, st}
  defp one_block(ob, st, cx, bin, p, e, d) do
    cond do
      atx?(cx, bin, p, e) ->
        atx_header(ob, st, cx, bin, p, e, d)

      (n = html_block(cx, bin, p, e)) > 0 ->
        {ob, st} = block(:block_html, ob, st, cx, [slice(bin, p, p + n)])
        {p + n, ob, st}

      (n = empty(bin, p, e)) > 0 ->
        {p + n, ob, st}

      hrule?(bin, p, e) ->
        {ob, st} = block(:hrule, ob, st, cx, [])
        {find(bin, p, e, ?\n) + 1, ob, st}

      (open = cx.fenced && codefence(bin, p, e, nil)) not in [nil, false] ->
        fenced_code(ob, st, cx, bin, p, e, open)

      (head = cx.tables && table_header(bin, p, e)) not in [nil, false] ->
        table(ob, st, cx, bin, p, e, d, head)

      quote_prefix(bin, p, e) > 0 ->
        block_quote(ob, st, cx, bin, p, e, d)

      cx.indented and code_prefix(bin, p, e) > 0 ->
        indented_code(ob, st, cx, bin, p, e)

      ul_prefix(bin, p, e) > 0 ->
        list(ob, st, cx, bin, p, e, d, false)

      ol_prefix(bin, p, e) > 0 ->
        list(ob, st, cx, bin, p, e, d, true)

      true ->
        paragraph(ob, st, cx, bin, p, e, d)
    end
  end

  defp block_quote(ob, st, cx, bin, p, e, d) do
    {next, work} = quoted(bin, p, e, new())
    work = flat(work)
    {out, st} = blocks(new(), st, cx, work, 0, byte_size(work), d + 1)
    {ob, st} = block(:block_quote, ob, st, cx, [flat(out)])
    {next, ob, st}
  end

  # its lines without their prefix; a line without one goes on with it, unless a blank one is before
  defp quoted(bin, p, e, work) when p < e do
    next = next_line(bin, p, e)
    prefix = quote_prefix(bin, p, next)

    if prefix == 0 and empty(bin, p, next) > 0 and (next >= e or (quote_prefix(bin, next, e) == 0 and empty(bin, next, e) == 0)),
      do: {next, work},
      else: quoted(bin, next, e, put(work, slice(bin, p + prefix, next)))
  end

  defp quoted(_, p, _, work), do: {p, work}

  defp paragraph(ob, st, cx, bin, p, e, d) do
    {stop, next, level} = paragraph_end(cx, bin, p, e, true)
    stop = back(bin, p, stop, ?\n)

    if level == 0 do
      {ob, st} = text_block(ob, st, cx, bin, p, stop, d)
      {next, ob, st}
    else
      # only its last line is the header's
      line = last_line(bin, p, stop)
      above = back(bin, p, max(line - 1, p), ?\n)
      {ob, st} = if above > p, do: text_block(ob, st, cx, bin, p, above, d), else: {ob, st}
      {work, st} = inline(new(), st, cx, bin, if(above > p, do: line, else: p), stop, d + 1)
      {ob, st} = block(:header, ob, st, cx, [flat(work), level])
      {next, ob, st}
    end
  end

  defp text_block(ob, st, cx, bin, p, e, d) do
    {work, st} = inline(new(), st, cx, bin, p, e, d + 1)
    block(:paragraph, ob, st, cx, [flat(work)])
  end

  # (a newline that is the text's first byte doesn't count)
  defp last_line(bin, p, e), do: if(e > p + 1, do: last_line_(bin, p, e - 1), else: p)
  defp last_line_(_, p, p), do: p
  defp last_line_(bin, p, i), do: if(at(bin, i) == ?\n, do: i + 1, else: last_line_(bin, p, i - 1))

  # {where its text ends, where the next block starts, the header level its last line gives it}
  defp paragraph_end(_, _, p, e, _) when p >= e, do: {p, p, 0}

  defp paragraph_end(cx, bin, p, e, first?) do
    next = next_line(bin, p, e)
    level = if first?, do: 0, else: underline(bin, p, e)

    cond do
      empty(bin, p, e) > 0 -> {p, next, 0}
      level > 0 -> {p, next, level}
      atx?(cx, bin, p, e) or hrule?(bin, p, e) or quote_prefix(bin, p, e) > 0 -> {p, p, 0}
      cx.lax and not is_alpha(at(bin, p)) and lax_end?(cx, bin, p, e) -> {p, p, 0}
      true -> paragraph_end(cx, bin, next, e, false)
    end
  end

  defp lax_end?(cx, bin, p, e) do
    ol_prefix(bin, p, e) > 0 or ul_prefix(bin, p, e) > 0 or html_block(cx, bin, p, e) > 0 or (cx.fenced and codefence(bin, p, e, nil) != nil)
  end

  defp fenced_code(ob, st, cx, bin, p, e, {n, fence, lang}) do
    {next, work} = fenced_lines(bin, p + n, e, fence, new())
    work = if last_byte(work) in [nil, ?\n], do: work, else: put(work, "\n")
    {ob, st} = block(:block_code, ob, st, cx, [flat(work), if(lang != "", do: lang)])
    {next, ob, st}
  end

  defp fenced_lines(bin, p, e, fence, work) when p < e do
    case codefence(bin, p, e, fence) do
      nil ->
        next = next_line(bin, p, e)
        fenced_lines(bin, next, e, fence, put_code(work, bin, p, next))

      {n, _, _} ->
        {p + n, work}
    end
  end

  defp fenced_lines(_, p, _, _, work), do: {p, work}

  defp put_code(work, bin, p, e), do: put(work, if(empty(bin, p, e) > 0, do: "\n", else: slice(bin, p, e)))

  defp indented_code(ob, st, cx, bin, p, e) do
    {next, work} = indented_lines(bin, p, e, new())
    {ob, st} = block(:block_code, ob, st, cx, [flat(work |> drop_newlines() |> put("\n")), nil])
    {next, ob, st}
  end

  defp drop_newlines(ob), do: if(last_byte(ob) == ?\n, do: ob |> drop(1) |> drop_newlines(), else: ob)

  defp indented_lines(bin, p, e, work) when p < e do
    next = next_line(bin, p, e)
    prefix = code_prefix(bin, p, next)

    cond do
      prefix == 0 and empty(bin, p, next) == 0 -> {p, work}
      p + prefix < next -> indented_lines(bin, next, e, put_code(work, bin, p + prefix, next))
      true -> indented_lines(bin, next, e, work)
    end
  end

  defp indented_lines(_, p, _, work), do: {p, work}

  defp atx_header(ob, st, cx, bin, p, e, d) do
    level = atx_level(bin, p, e)
    b = skip(bin, level, e, ?\s)
    next = find(bin, b, e, ?\n)
    f = back(bin, p, back(bin, p, next, ?#), ?\s)

    if f > b do
      {work, st} = inline(new(), st, cx, bin, b, f, d + 1)
      {ob, st} = block(:header, ob, st, cx, [flat(work), level - p])
      {next, ob, st}
    else
      {next, ob, st}
    end
  end

  # ---- lists

  defp list(ob, st, cx, bin, p, e, d, ordered?) do
    {next, work, st} = list_items(new(), st, cx, bin, p, e, d + 1, ordered?, false)
    {ob, st} = block(:list, ob, st, cx, [flat(work), list_type(ordered?)])
    {next, ob, st}
  end

  defp list_type(ordered?), do: {:sym, if(ordered?, do: "ordered", else: "unordered")}

  # block?: an item with a blank line in it has paragraphs, and so have those after it
  defp list_items(ob, st, cx, bin, p, e, d, ordered?, block?) do
    case list_prefix(bin, p, e) do
      0 ->
        {p, ob, st}

      n ->
        next = next_line(bin, p + n, e)
        item = %{work: put(new(), slice(bin, p + n, next)), sublist: 0, indent: indent(bin, p, e) - p, ordered: ordered?, block: block?, end: false, fence: nil}
        {next, item} = item_lines(cx, bin, next, e, item, false)
        work = flat(item.work)
        size = byte_size(work)
        {inter, st} = item_content(st, cx, work, size, item, d + 2)
        {ob, st} = block(:list_item, ob, st, cx, [flat(inter), list_type(ordered?)])

        if item.end,
          do: {next, ob, st},
          else: list_items(ob, st, cx, bin, next, e, d, ordered?, item.block)
    end
  end

  defp list_prefix(bin, p, e) do
    case ul_prefix(bin, p, e) do
      0 -> ol_prefix(bin, p, e)
      n -> n
    end
  end

  defp item_content(st, cx, work, size, %{sublist: sub, block: block?}, d) do
    if sub > 0 and sub < size do
      {inter, st} = if block?, do: blocks(new(), st, cx, work, 0, sub, d), else: inline(new(), st, cx, work, 0, sub, d)
      blocks(inter, st, cx, work, sub, size, d)
    else
      if block?, do: blocks(new(), st, cx, work, 0, size, d), else: inline(new(), st, cx, work, 0, size, d)
    end
  end

  # the lines after an item's first that are its own
  defp item_lines(cx, bin, p, e, item, empty?) when p < e do
    next = next_line(bin, p, e)

    if empty(bin, p, next) > 0 do
      item_lines(cx, bin, next, e, item, true)
    else
      i = indent(bin, p, next, 4)

      item =
        case cx.fenced && codefence(bin, i, next, item.fence) do
          {_, fence, _} -> %{item | fence: if(item.fence, do: nil, else: fence)}
          _ -> item
        end

      # (no items in a fenced code block)
      ul? = item.fence == nil and ul_prefix(bin, i, next) > 0
      ol? = item.fence == nil and ol_prefix(bin, i, next) > 0
      line = slice(bin, i, next)

      cond do
        # the other kind of list
        empty? and if(item.ordered, do: ul?, else: ol?) ->
          {p, %{item | end: true}}

        (ul? and not hrule?(bin, i, next)) or ol? ->
          item = if empty?, do: %{item | block: true}, else: item

          if i - p == item.indent do
            {p, item}
          else
            item = if item.sublist == 0, do: %{item | sublist: hd(item.work)}, else: item
            item_lines(cx, bin, next, e, %{item | work: put(item.work, line)}, false)
          end

        # only what's indented goes on after a blank line
        empty? and i - p < 4 ->
          {p, %{item | end: true}}

        empty? ->
          item_lines(cx, bin, next, e, %{item | work: item.work |> put("\n") |> put(line), block: true}, false)

        true ->
          item_lines(cx, bin, next, e, %{item | work: put(item.work, line)}, false)
      end
    end
  end

  defp item_lines(_, _, p, _, item, _), do: {p, item}

  # ---- tables

  # {columns' alignments, where the header row ends, where the rows start}, or nil
  defp table_header(bin, p, e) do
    nl = find(bin, p, e, ?\n)
    pipes = if find(bin, p, nl, ?|) < nl, do: count(from(bin, p), nl - p, ?|, 0), else: 0

    if nl < e and pipes > 0 do
      stop = back_blank(bin, p, nl)
      pipes = if at(bin, p) == ?|, do: pipes - 1, else: pipes
      pipes = if stop > p and at(bin, stop - 1) == ?|, do: pipes - 1, else: pipes
      i = if nl + 1 < e and at(bin, nl + 1) == ?|, do: nl + 2, else: nl + 1
      under = find(bin, i, max(i, e), ?\n)

      case alignments(bin, i, under, pipes + 1, []) do
        nil -> nil
        columns -> {columns, stop, under + 1}
      end
    end
  end

  defp count(<<c, rest::binary>>, left, c, n) when left > 0, do: count(rest, left - 1, c, n + 1)
  defp count(<<_, rest::binary>>, left, c, n) when left > 0, do: count(rest, left - 1, c, n)
  defp count(_, _, _, n), do: n

  # :--- | :---: | ---: under the header, one for each column
  defp alignments(_, _, _, 0, acc), do: :lists.reverse(acc)

  defp alignments(bin, i, e, left, acc) when i < e do
    b = skip(bin, i, e, ?\s)
    left? = at(bin, b) == ?:
    dashes = if left?, do: b + 1, else: b
    i = skip(bin, dashes, e, ?-)
    right? = i < e and at(bin, i) == ?:
    f = if right?, do: i + 1, else: i
    i = skip(bin, f, e, ?\s)

    if f == b or (i < e and at(bin, i) not in [?|, ?+]),
      do: nil,
      else: alignments(bin, i + 1, e, left - 1, [align(left?, right?) | acc])
  end

  defp alignments(_, _, _, _, _), do: nil

  defp align(true, true), do: {:sym, "center"}
  defp align(true, _), do: {:sym, "left"}
  defp align(_, true), do: {:sym, "right"}
  defp align(_, _), do: nil

  defp table(ob, st, cx, bin, p, e, d, {columns, stop, rows}) do
    {header, st} = table_row(new(), st, cx, bin, p, stop, columns, true, d + 2)
    {next, body, st} = table_rows(new(), st, cx, bin, rows, e, columns, d + 2)
    {ob, st} = block(:table, ob, st, cx, [flat(header), flat(body)])
    {next, ob, st}
  end

  defp table_rows(ob, st, cx, bin, p, e, columns, d) do
    nl = find(bin, p, e, ?\n)

    if p < e and nl < e and find(bin, p, nl, ?|) < nl do
      # (a full buffer takes no more: many columns by many rows, most of them not
      # in the text, are cells the C writes out for nothing)
      {ob, st} = if hd(ob) > @max_buffer - 64, do: {ob, st}, else: table_row(ob, st, cx, bin, p, nl, columns, false, d)
      table_rows(ob, st, cx, bin, nl + 1, e, columns, d)
    else
      {p, ob, st}
    end
  end

  defp table_row(ob, st, %{cb: cb} = cx, bin, p, e, columns, header?, d) when is_map_key(cb, :table_cell) and is_map_key(cb, :table_row) do
    p = if p < e and at(bin, p) == ?|, do: p + 1, else: p
    {row, st} = table_cells(new(), st, cx, bin, p, e, columns, header?, d + 2)
    block(:table_row, ob, st, cx, [flat(row)])
  end

  defp table_row(ob, st, _, _, _, _, _, _, _), do: {ob, st}

  defp table_cells(row, st, _, _, _, _, [], _, _), do: {row, st}

  defp table_cells(row, st, cx, bin, p, e, [align | columns], header?, d) do
    b = skip_blank(bin, p, e)
    f = find(bin, b, max(b, e), ?|)
    {cell, st} = inline(new(), st, cx, bin, b, back_blank(bin, b, f), d)
    {row, st} = block(:table_cell, row, st, cx, [flat(cell), align, header?])
    table_cells(row, st, cx, bin, f + 1, e, columns, header?, d)
  end

  # ---- HTML

  # The length of the block of HTML at p, up to the blank line after it; 0 when
  # it's none, or when blocks of HTML aren't told apart
  defp html_block(cx, bin, p, e) do
    if at(bin, p) == ?< and e - p >= 2 and is_map_key(cx.cb, :block_html) do
      i = tag_name_end(from(bin, p + 1), p + 1, e)
      tag = if i < e and i - p <= 11, do: ascii_downcase(slice(bin, p + 1, i))

      if tag in @block_tags,
        do: closed_block(bin, p, e, tag),
        else: comment(bin, p, e) || hr(bin, p, e) || 0
    else
      0
    end
  end

  defp tag_name_end(<<c, rest::binary>>, i, e) when i < e and c not in [?>, ?\s], do: tag_name_end(rest, i + 1, e)
  defp tag_name_end(_, i, _), do: i

  defp comment(bin, p, e) do
    with true <- e - p > 5 and slice(bin, p, p + 4) == "<!--",
         {q, 3} <- :binary.match(bin, "-->", scope: {p + 3, e - p - 3}),
         do: blank_after(bin, p, q + 3, e),
         else: (_ -> nil)
  end

  # (anything that starts with <hr)
  defp hr(bin, p, e) do
    if e - p > 4 and at(bin, p + 1) in [?h, ?H] and at(bin, p + 2) in [?r, ?R] do
      i = find(bin, p + 3, e, ?>)
      if i + 1 < e, do: blank_after(bin, p, i + 1, e)
    end
  end

  defp blank_after(bin, p, i, e) do
    n = if i < e, do: empty(bin, i, e), else: 0
    if n > 0, do: i + n - p
  end

  # up to </tag> at the start of a line, or on the first one; failing that up to
  # any, but for ins and del. A blank line has to follow
  defp closed_block(bin, p, e, tag) do
    newline = find(bin, p + 2, e, ?\n)

    case closing_tag(bin, p, p + 1, e, tag, newline) do
      0 when tag not in ["ins", "del"] -> closing_tag(bin, p, p + 1, e, tag, nil)
      n -> n
    end
  end

  # newline: the first, when only closing tags at the start of a line count after it
  defp closing_tag(bin, p, i, e, tag, newline) do
    size = byte_size(tag)

    case i < e && :binary.match(bin, "</", scope: {i, e - i}) do
      {q, 2} ->
        cond do
          newline != nil and newline < q and at(bin, q - 1) != ?\n -> closing_tag(bin, p, q + 1, e, tag, newline)
          q + 3 + size >= e -> 0
          (n = closes(bin, q, e, tag, size)) > 0 -> q + n - p
          true -> closing_tag(bin, p, q + 1, e, tag, newline)
        end

      _ ->
        0
    end
  end

  defp closes(bin, q, e, tag, size) do
    i = q + size + 3
    n = if at(bin, i - 1) == ?> and ascii_downcase(slice(bin, q + 2, i - 1)) == tag, do: empty(bin, i, e), else: 0

    cond do
      n == 0 -> 0
      i + n < e -> i + n + empty(bin, i + n, e) - q
      true -> i + n - q
    end
  end

  # ---- footnotes

  defp footnote_list(ob, %{used: []} = st, _), do: {ob, st}

  defp footnote_list(ob, st, cx) do
    {work, st} = footnote_defs(new(), st, cx, 0)
    block(:footnotes, ob, st, cx, [flat(work)])
  end

  # (a footnote's text can refer to others, which then follow)
  defp footnote_defs(ob, st, cx, done) do
    case st.used |> Enum.take(length(st.used) - done) |> Enum.reverse() do
      [] ->
        {ob, st}

      more ->
        {ob, st} =
          Enum.reduce(more, {ob, st}, fn {num, contents}, {ob, st} ->
            {work, st} = blocks(new(), st, cx, contents, 0, byte_size(contents), 2)
            block(:footnote_def, ob, st, cx, [flat(work), num])
          end)

        footnote_defs(ob, st, cx, done + length(more))
    end
  end

  # ------------------------------------------------------------------ first pass

  # {the text without the definitions of links and footnotes, with \n for every
  # newline and spaces for tabs; the links; the footnotes}
  defp references(text, ext) do
    p = if match?(<<0xEF, 0xBB, 0xBF, _::binary>>, text), do: 3, else: 0
    {out, refs, notes} = first_pass(text, p, byte_size(text), {on?(ext, @fenced), on?(ext, @footnotes), :binary.match(text, "\r") != :nomatch}, nil, [], %{}, %{})
    doc = out |> :lists.reverse() |> IO.iodata_to_binary()
    doc = if doc == "" or :binary.last(doc) in [?\n, ?\r], do: doc, else: doc <> "\n"
    {doc, refs, notes}
  end

  defp first_pass(text, p, e, {fenced?, footnotes?, _} = on, fence, out, refs, notes) when p < e do
    fence =
      case fenced? && codefence(text, p, e, fence) do
        {_, opened, _} -> if fence, do: nil, else: opened
        _ -> fence
      end

    # (at most three spaces, then a bracket)
    definition? = fence == nil and p + 3 < e and at(text, indent(text, p, e)) == ?[

    with true <- definition?,
         nil <- if(footnotes?, do: footnote_def(text, p, e)),
         nil <- link_def(text, p, e) do
      line(text, p, e, on, fence, out, refs, notes)
    else
      false -> line(text, p, e, on, fence, out, refs, notes)
      # (of two footnotes with one name the first counts, of two links the last)
      {:footnote, id, contents, next} -> first_pass(text, next, e, on, fence, out, refs, Map.put_new(notes, id, contents))
      {:link, id, link, next} -> first_pass(text, next, e, on, fence, out, Map.put(refs, id, link), notes)
    end
  end

  defp first_pass(_, _, _, _, _, out, refs, notes), do: {out, refs, notes}

  defp line(text, p, e, on, fence, out, refs, notes) do
    i = if elem(on, 2), do: line_end(from(text, p), p, e), else: find(text, p, e, ?\n)
    {next, out} = newlines(text, i, e, [expand_tabs(slice(text, p, i)) | out])
    first_pass(text, next, e, on, fence, out, refs, notes)
  end

  defp line_end(<<c, rest::binary>>, i, e) when i < e and c not in [?\n, ?\r], do: line_end(rest, i + 1, e)
  defp line_end(_, i, _), do: i

  defp newlines(text, i, e, out) when i < e do
    case at(text, i) do
      ?\n -> newlines(text, i + 1, e, ["\n" | out])
      ?\r -> newlines(text, i + 1, e, if(i + 1 < e and at(text, i + 1) != ?\n, do: ["\n" | out], else: out))
      _ -> {i, out}
    end
  end

  defp newlines(_, i, _, out), do: {i, out}

  defp expand_tabs(line) do
    case :binary.split(line, "\t", [:global]) do
      [_] ->
        line

      parts ->
        {last, cells} = List.pop_at(parts, -1)
        # (a tab goes to the next multiple of four, in bytes: every part starts at one)
        [Enum.map(cells, fn s -> [s, binary_part("    ", 0, 4 - rem(byte_size(s), 4))] end), last]
    end
  end

  # [^id]: text, and the indented lines after it
  defp footnote_def(text, p, e) do
    b = indent(text, p, e) + 1

    with true <- b < e and at(text, b) == ?^,
         close = bracket(from(text, b + 1), b + 1, e),
         true <- close + 1 < e and at(text, close) == ?] and at(text, close + 1) == ?: do
      {next, contents} = footnote_lines(text, close + 2, e, close + 2, false, [])
      {:footnote, hash(slice(text, b + 1, close)), contents |> :lists.reverse() |> IO.iodata_to_binary(), next}
    else
      _ -> nil
    end
  end

  defp bracket(<<c, rest::binary>>, i, e) when i < e and c not in [?\n, ?\r, ?]], do: bracket(rest, i + 1, e)
  defp bracket(_, i, _), do: i

  defp footnote_lines(text, p, e, first, empty?, out) when p < e do
    i = line_end(from(text, p), p, e)

    if empty(text, p, i) > 0 do
      footnote_lines(text, one_newline(text, i, e), e, first, true, out)
    else
      b = indent(text, p, e, 4)

      # (the first line may have a tab for its space, which stays)
      if b == p and not (p == first and at(text, p) == ?\t) do
        {p, out}
      else
        out = if empty? and b > p, do: ["\n" | out], else: out
        out = [slice(text, b, i) | out]
        footnote_lines(text, one_newline(text, i, e), e, first, false, if(i < e, do: ["\n" | out], else: out))
      end
    end
  end

  defp footnote_lines(_, p, _, _, _, out), do: {p, out}

  defp one_newline(text, i, e) do
    cond do
      i >= e -> i
      at(text, i) == ?\r and i + 1 < e and at(text, i + 1) == ?\n -> i + 2
      true -> i + 1
    end
  end

  # [id]: link "title", the title on the same line or the next
  defp link_def(text, p, e) do
    b = indent(text, p, e) + 1
    close = bracket(from(text, b), b, e)

    with true <- close + 1 < e and at(text, close) == ?] and at(text, close + 1) == ?:,
         i = def_newline(text, skip_tabs(text, close + 2, e), e),
         i = skip_tabs(text, i, e),
         true <- i < e do
      from = if at(text, i) == ?<, do: i + 1, else: i
      i = def_link_end(from(text, from), from, e)
      to = if at(text, i - 1) == ?>, do: i - 1, else: i
      i = skip_tabs(text, i, e)
      c = at(text, i)

      if i >= e or c in [?\n, ?\r, ?', ?", ?(] do
        line_end =
          cond do
            i + 1 < e and c == ?\n and at(text, i + 1) == ?\r -> i + 1
            i >= e or c in [?\n, ?\r] -> i
            true -> nil
          end

        i = if line_end, do: skip_tabs(text, line_end + 1, e), else: i
        {title, line_end} = def_title(text, i, e, line_end)
        if line_end != nil and to != from, do: {:link, hash(slice(text, b, close)), {slice(text, from, to), title}, line_end}
      end
    else
      _ -> nil
    end
  end

  defp def_newline(text, i, e) do
    cond do
      i >= e or at(text, i) not in [?\n, ?\r] -> i
      i + 1 < e and at(text, i) == ?\n and at(text, i + 1) == ?\r -> i + 2
      true -> i + 1
    end
  end

  defp skip_tabs(text, i, e), do: if(i < e and at(text, i) in [?\s, ?\t, 0], do: skip_tabs(text, i + 1, e), else: i)

  defp def_link_end(<<c, rest::binary>>, i, e) when i < e and c not in [?\s, ?\n, ?\r], do: def_link_end(rest, i + 1, e)
  defp def_link_end(_, i, _), do: i

  defp def_title(text, i, e, line_end) do
    if i + 1 < e and at(text, i) in [?', ?", ?(] do
      b = i + 1
      eol = line_end(from(text, b), b, e)
      eol = if eol + 1 < e and at(text, eol) == ?\n and at(text, eol + 1) == ?\r, do: eol + 1, else: eol
      f = title_close(text, b, line_end(from(text, b), b, e) - 1)

      if f > b and at(text, f) in [?', ?", ?)],
        do: {slice(text, b, f), eol},
        # (not closed: it's the title all the same if the link's line was over, and it stays in the text too)
        else: {if(eol > b, do: slice(text, b, eol)), line_end}
    else
      {nil, line_end}
    end
  end

  defp title_close(text, b, i), do: if(i > b and at(text, i) == ?\s, do: title_close(text, b, i - 1), else: i)

  # ------------------------------------------------------------------ HTML (html.c)

  # each returns ob with what it writes, or nil to refuse a span

  defp html(:normal_text, ob, _, [text]), do: put(ob, escape(text))

  defp html(:paragraph, ob, cx, [text]) do
    ob = newline(ob)

    case trim_space(text) do
      "" -> ob
      text -> put(ob, ["<p>", if(on?(cx.flags, @hard_wrap), do: hard_wrap(text, br(cx)), else: text), "</p>\n"])
    end
  end

  defp html(:header, ob, cx, [text, level]) do
    {low, high} = cx.toc
    id = if on?(cx.flags, @toc) and level >= low and level <= high, do: [~s( id="), anchor(text), ?"], else: []
    n = Integer.to_string(level)
    ob |> newline() |> put(["<h", n, id, ">", text, "</h", n, ">\n"])
  end

  defp html(:block_code, ob, cx, [text, lang]) do
    pretty? = on?(cx.flags, @prettify)

    open =
      cond do
        lang not in [nil, ""] -> [if(pretty?, do: ~s(<pre><code class="prettyprint lang-), else: ~s(<pre><code class=")), classes(lang), ~s(">)]
        pretty? -> ~s(<pre><code class="prettyprint">)
        true -> "<pre><code>"
      end

    ob |> newline() |> put([open, escape(text), "</code></pre>\n"])
  end

  defp html(:block_quote, ob, _, [text]), do: ob |> newline() |> put(["<blockquote>\n", text, "</blockquote>\n"])

  defp html(:block_html, ob, cx, [text]) do
    f = back(text, 0, byte_size(text), ?\n)
    b = skip(text, 0, f, ?\n)

    if on?(cx.flags, @skip_style) and tag(slice(text, 0, f), "style") != nil,
      do: ob,
      else: ob |> newline() |> put([slice(text, b, f), ?\n])
  end

  defp html(:hrule, ob, cx, []), do: ob |> newline() |> put(hr(cx))

  defp html(:list, ob, _, [text, {:sym, type}]) do
    tag = if type == "ordered", do: "ol", else: "ul"
    ob |> newline() |> put(["<", tag, ">\n", text, "</", tag, ">\n"])
  end

  defp html(:list_item, ob, _, [text, _]), do: put(ob, ["<li>", slice(text, 0, back(text, 0, byte_size(text), ?\n)), "</li>\n"])
  defp html(:table, ob, _, [header, body]), do: ob |> newline() |> put(["<table><thead>\n", header, "</thead><tbody>\n", body, "</tbody></table>\n"])
  defp html(:table_row, ob, _, [text]), do: put(ob, ["<tr>\n", text, "</tr>\n"])

  defp html(:table_cell, ob, _, [text, align, header?]) do
    tag = if header?, do: "th", else: "td"
    style = case align do {:sym, a} -> [~s( style="text-align: ), a, ?"]; nil -> [] end
    put(ob, ["<", tag, style, ">", text, "</", tag, ">\n"])
  end

  defp html(:footnotes, ob, cx, [text]), do: ob |> newline() |> put([~s(<div class="footnotes">\n), hr(cx), "<ol>\n", text, "\n</ol>\n</div>\n"])

  # the way back goes at the end of its first paragraph
  defp html(:footnote_def, ob, _, [text, num]) do
    n = Integer.to_string(num)

    body =
      case paragraph_close(text, 0) do
        nil -> text
        i -> [slice(text, 0, i), ~s(&nbsp;<a href="#fnref), n, ~s(">&#8617;</a>), from(text, i)]
      end

    put(ob, [~s(\n<li id="fn), n, ~s(">\n), body, "</li>\n"])
  end

  defp html(:footnote_ref, ob, _, [num]) do
    n = Integer.to_string(num)
    put(ob, [~s(<sup id="fnref), n, ~s("><a href="#fn), n, ~s(">), n, "</a></sup>"])
  end

  defp html(:codespan, ob, cx, [text]) do
    put(ob, [if(on?(cx.flags, @prettify), do: ~s(<code class="prettyprint">), else: "<code>"), escape(text || ""), "</code>"])
  end

  defp html(:linebreak, ob, cx, []), do: put(ob, br(cx))
  # (a text that came to nothing: "not emphasis after all")
  defp html(name, _, _, [text]) when text in [nil, ""] and name in [:emphasis, :double_emphasis, :triple_emphasis, :underline, :strikethrough, :highlight, :quote, :superscript], do: nil
  defp html(:emphasis, ob, _, [text]), do: put(ob, ["<em>", text, "</em>"])
  defp html(:double_emphasis, ob, _, [text]), do: put(ob, ["<strong>", text, "</strong>"])
  defp html(:triple_emphasis, ob, _, [text]), do: put(ob, ["<strong><em>", text, "</em></strong>"])
  defp html(:underline, ob, _, [text]), do: put(ob, ["<u>", text, "</u>"])
  defp html(:strikethrough, ob, _, [text]), do: put(ob, ["<del>", text, "</del>"])
  defp html(:highlight, ob, _, [text]), do: put(ob, ["<mark>", text, "</mark>"])
  defp html(:superscript, ob, _, [text]), do: put(ob, ["<sup>", text, "</sup>"])
  defp html(:quote, ob, cx, [text]), do: put(ob, ["<q>", if(on?(cx.flags, @escape), do: escape(text), else: text), "</q>"])

  defp html(:link, ob, cx, [link, title, content]) do
    if link == nil or allowed?(cx, link),
      do: put(ob, [~s(<a href="), escape_href(link || ""), titled(title), ?", attributes(cx), ">", content || "", "</a>"])
  end

  defp html(:image, ob, cx, [link, title, alt]) do
    if link == nil or allowed?(cx, link) do
      close = if on?(cx.flags, @xhtml), do: ~s("/>), else: ~s(">)
      put(ob, [~s(<img src="), escape_href(link || ""), ~s(" alt="), escape(alt || ""), titled(title), close])
    end
  end

  defp html(:autolink, ob, cx, [link, {:sym, type}]) do
    if link != "" and (type == "email" or allowed?(cx, link)) do
      # (mailto: isn't shown)
      text = case link do "mailto:" <> address -> address; _ -> link end
      put(ob, [~s(<a href="), if(type == "email", do: "mailto:", else: ""), escape_href(link), ?", attributes(cx), ">", escape(text), "</a>"])
    end
  end

  defp html(:raw_html, ob, cx, [text]) do
    flags = cx.flags

    cond do
      on?(flags, @escape) -> put(ob, escape(text))
      on?(flags, @skip_html) -> ob
      on?(flags, @skip_style) and tag(text, "style") != nil -> ob
      on?(flags, @skip_links) and tag(text, "a") != nil -> ob
      on?(flags, @skip_images) and tag(text, "img") != nil -> ob
      true -> put(ob, text)
    end
  end

  defp newline([0]), do: [0]
  defp newline(ob), do: put(ob, "\n")
  defp br(cx), do: if(on?(cx.flags, @xhtml), do: "<br/>\n", else: "<br>\n")
  defp hr(cx), do: if(on?(cx.flags, @xhtml), do: "<hr/>\n", else: "<hr>\n")
  defp titled(title), do: if(title in [nil, ""], do: "", else: [~s(" title="), escape(title)])
  defp allowed?(cx, link), do: not on?(cx.flags, @safelink) or safe?(link)

  # (link_attributes that isn't a Hash is only an error once there's a link)
  defp attributes(%{attrs: nil}), do: ""
  defp attributes(%{attrs: s}) when is_binary(s), do: s
  defp attributes(%{attrs: [name]}), do: RubyError.raise!("TypeError", "wrong argument type #{name} (expected Hash)")

  defp trim_space(<<c, rest::binary>>) when is_space(c), do: trim_space(rest)
  defp trim_space(s), do: s

  # (a newline that is the last character breaks nothing, and goes)
  defp hard_wrap(text, br), do: (if(:binary.last(text) == ?\n, do: slice(text, 0, byte_size(text) - 1), else: text)) |> :binary.replace("\n", br, [:global])

  # a class for each word; the dot of ".ruby" goes
  defp classes(lang) do
    lang |> words(0, byte_size(lang), []) |> Enum.map_intersperse(" ", fn "." <> word -> escape(word); word -> escape(word) end)
  end

  defp words(s, i, e, acc) do
    b = skip_space(s, i, e)
    if b < e, do: (f = until_space(from(s, b), b, e); words(s, f + 1, e, [slice(s, b, f) | acc])), else: :lists.reverse(acc)
  end

  defp skip_space(s, i, e), do: if(i < e and is_space(at(s, i)), do: skip_space(s, i + 1, e), else: i)

  defp paragraph_close(t, i) do
    cond do
      i + 3 >= byte_size(t) -> nil
      at(t, i) != ?< -> paragraph_close(t, i + 1)
      at(t, i + 1) != ?/ -> paragraph_close(t, i + 2)
      # (the C asks for the P one character on)
      at(t, i + 2) != ?p and at(t, i + 3) != ?P -> paragraph_close(t, i + 3)
      at(t, i + 3) != ?> -> paragraph_close(t, i + 3)
      true -> i
    end
  end

  # sdhtml_is_tag: :open, :close or nil
  defp tag(s, name) do
    {kind, i} = if at(s, 1) == ?/, do: {:close, 2}, else: {:open, 1}
    f = i + byte_size(name)
    if at(s, 0) == ?< and byte_size(s) > f and slice(s, i, f) == name and (is_space(at(s, f)) or at(s, f) == ?>), do: kind
  end

  @not_in_anchor ~c" -&+$,/:;=?@\"\#{}|^~[]`\\*()%.!'\0"

  # an id from a header's text: its ASCII letters, a dash for what's between
  defp anchor(text) do
    case anchor(text, [], false) do
      [] when text == "" -> ""
      # nothing in it to use (Japanese): djb2's hash of it
      [] -> "part-" <> (for(<<c <- text>>, reduce: 5381, do: (h -> h * 33 + c &&& 0xFFFFFFFFFFFFFFFF)) |> Integer.to_string(16) |> String.downcase())
      acc -> :lists.reverse(acc)
    end
  end

  # dash?: something was left out since the last character
  defp anchor(<<>>, acc, _), do: acc

  defp anchor(<<c, rest::binary>> = text, acc, dash?) do
    cond do
      c == ?< -> anchor(after_char(text, ?>), acc, dash?)
      c == ?& and entity_ahead?(rest) -> anchor(after_char(text, ?;), acc, dash?)
      c > 127 or c in @not_in_anchor -> anchor(rest, acc, acc != [])
      dash? -> anchor(rest, [downcase(c), ?- | acc], false)
      true -> anchor(rest, [downcase(c) | acc], false)
    end
  end

  defp after_char(s, c) do
    case :binary.split(s, <<c>>) do
      [_, rest] -> rest
      _ -> ""
    end
  end

  defp entity_ahead?(<<?;, _::binary>>), do: true
  defp entity_ahead?(<<?\s, _::binary>>), do: false
  defp entity_ahead?(<<_, rest::binary>>), do: entity_ahead?(rest)
  defp entity_ahead?(<<>>), do: false

  # ---- HTML_TOC: the headers, as nested lists of links

  defp toc(:header, ob, st, cx, [text, level]) do
    {low, high} = cx.toc

    if level >= low and level <= high do
      # (the first header is at the top, whatever its level)
      st = if st.level == 0, do: %{st | offset: level - 1}, else: st
      level = level - st.offset

      nesting =
        cond do
          level > st.level -> List.duplicate("<ul>\n<li>\n", level - st.level)
          level < st.level -> ["</li>\n", List.duplicate("</ul>\n</li>\n", st.level - level), "<li>\n"]
          true -> "</li>\n<li>\n"
        end

      text = [~s(<a href="#), anchor(text), ~s(">), if(on?(cx.flags, @escape), do: escape(text), else: text), "</a>\n"]
      {put(ob, [nesting, text]), %{st | level: level}}
    else
      {ob, st}
    end
  end

  defp toc(:link, ob, st, _, [_, _, content]), do: {put(ob, content || ""), st}
  defp toc(:doc_footer, ob, st, _, []), do: {put(ob, List.duplicate("</li>\n</ul>\n", max(st.level, 0))), %{st | level: 0}}

  # ------------------------------------------------------------------ escaping (houdini_*.c)

  defp escape(s), do: escape(s, s, 0, 0, [])

  for {c, to} <- [{?&, "&amp;"}, {?<, "&lt;"}, {?>, "&gt;"}, {?", "&quot;"}, {?', "&#39;"}] do
    defp escape(<<unquote(c), rest::binary>>, s, from, n, acc), do: escape(rest, s, from + n + 1, 0, [unquote(to), binary_part(s, from, n) | acc])
  end

  defp escape(<<_, rest::binary>>, s, from, n, acc), do: escape(rest, s, from, n + 1, acc)
  defp escape(<<>>, s, _, _, []), do: s
  defp escape(<<>>, s, from, n, acc), do: [binary_part(s, from, n) | acc] |> :lists.reverse() |> IO.iodata_to_binary()

  defp escape_href(s), do: escape_href(s, s, 0, 0, [])

  defp escape_href(<<c, rest::binary>>, s, from, n, acc) when is_alnum(c) or c in ~c"-_.+!*(),%#@?=;:/&$",
    do: escape_href(rest, s, from, n + 1, acc)

  defp escape_href(<<c, rest::binary>>, s, from, n, acc) do
    to = if c == ?', do: "&#x27;", else: "%" <> Base.encode16(<<c>>)
    escape_href(rest, s, from + n + 1, 0, [to, binary_part(s, from, n) | acc])
  end

  defp escape_href(<<>>, s, _, _, []), do: s
  defp escape_href(<<>>, s, from, n, acc), do: [binary_part(s, from, n) | acc] |> :lists.reverse() |> IO.iodata_to_binary()

  # ------------------------------------------------------------------ SmartyPants (html_smartypants.c)

  @doc "HTML with typographic quotes, dashes, ellipses and fractions, as entities"
  def smartypants(html), do: smarty(html, 0, byte_size(html), {false, false}, []) |> :lists.reverse() |> IO.iodata_to_binary()

  # q: whether a ' and a " are open
  defp smarty(t, i, e, q, out) do
    j = plain_end(from(t, i), i, e)
    out = if j > i, do: [slice(t, i, j) | out], else: out

    if j >= e do
      out
    else
      {n, q, s} = smart(at(t, j), q, if(j > 0, do: at(t, j - 1), else: 0), t, j, e)
      smarty(t, j + n + 1, e, q, [s | out])
    end
  end

  defp plain_end(<<c, rest::binary>>, i, e) when c not in [?", ?&, ?', ?(, ?-, ?., ?1, ?3, ?<, ?\\, ?`], do: plain_end(rest, i + 1, e)
  defp plain_end(_, i, _), do: i

  defguardp is_boundary(c) when c == 0 or is_space(c) or is_punct(c)
  defguardp is_fraction_boundary(c) when is_boundary(c) and c != ?/

  # {how many characters after this one it takes, q, what to write}
  defp smart(?', q, before, t, i, e), do: single_quote(q, before, t, i, e, "'")

  defp smart(?", q, before, t, i, _) do
    case turn(q, :double, before, at(t, i + 1)) do
      nil -> {0, q, "&quot;"}
      {q, s} -> {0, q, s}
    end
  end

  defp smart(?&, q, before, t, i, e) do
    turned = if starts?(t, i, "&quot;"), do: turn(q, :double, before, at(t, i + 6))

    case turned || quote_at(t, i) do
      {q, s} ->
        {5, q, s}

      nil ->
        if starts?(t, i, "&#0;"), do: {3, q, ""}, else: {0, q, "&"}

      mark ->
        n = byte_size(mark) - 1
        {more, q, s} = single_quote(q, before, t, i + n, e, mark)
        {n + more, q, s}
    end
  end

  defp smart(?(, q, _, t, i, _) do
    case ascii_downcase(slice(t, i, min(i + 4, byte_size(t)))) do
      "(c)" <> _ -> {2, q, "&copy;"}
      "(r)" <> _ -> {2, q, "&reg;"}
      "(tm)" -> {3, q, "&trade;"}
      _ -> {0, q, "("}
    end
  end

  defp smart(?-, q, _, t, i, _) do
    cond do
      starts?(t, i, "---") -> {2, q, "&mdash;"}
      starts?(t, i, "--") -> {1, q, "&ndash;"}
      true -> {0, q, "-"}
    end
  end

  defp smart(?., q, _, t, i, _) do
    cond do
      starts?(t, i, "...") -> {2, q, "&hellip;"}
      starts?(t, i, ". . .") -> {4, q, "&hellip;"}
      true -> {0, q, "."}
    end
  end

  defp smart(?`, q, before, t, i, _) do
    case starts?(t, i, "``") && turn(q, :double, before, at(t, i + 2)) do
      {q, s} -> {1, q, s}
      _ -> {0, q, "`"}
    end
  end

  defp smart(c, q, before, t, i, _) when c in [?1, ?3] do
    after_it = at(t, i + 3)

    fraction =
      is_fraction_boundary(before) and
        cond do
          starts?(t, i, "1/2") -> is_fraction_boundary(after_it) && "&frac12;"
          starts?(t, i, "1/4") -> (is_fraction_boundary(after_it) or ascii_downcase(ahead(t, i + 3, 2)) == "th") && "&frac14;"
          starts?(t, i, "3/4") -> (is_fraction_boundary(after_it) or ascii_downcase(ahead(t, i + 3, 3)) == "ths") && "&frac34;"
          true -> false
        end

    if fraction, do: {2, q, fraction}, else: {0, q, <<c>>}
  end

  # a tag, with its text when that's code
  defp smart(?<, q, _, t, i, e) do
    tag = slice(t, i, e)
    close = find(t, i, e, ?>)

    close =
      case Enum.find(~w(pre code var samp kbd math script style), &(tag(tag, &1) == :open)) do
        nil -> close
        name -> find_max(t, code_end(t, close, e, name), e)
      end

    # (without a > the C copies one byte more than there is: the string's 0)
    out = if close >= e, do: [tag, 0], else: slice(t, i, close + 1)

    # somebody's, with a link on the somebody
    if tag(tag, "a") == :close and starts?(t, close + 1, "&#39;"),
      do: {close + 5 - i, q, [out, "&rsquo;"]},
      else: {close - i, q, out}
  end

  defp smart(?\\, q, _, t, i, e) do
    c = at(t, i + 1)

    cond do
      i + 1 >= e -> {0, q, ""}
      c in [?\\, ?", ?', ?., ?-, ?`] -> {1, q, <<c>>}
      true -> {0, q, "\\"}
    end
  end

  defp find_max(t, i, e), do: if(i < e, do: find(t, i, e, ?>), else: e)

  defp code_end(t, i, e, name) do
    case i < e && :binary.match(t, "</" <> name, scope: {i, e - i}) do
      {at, n} -> if is_space(at(t, at + n)) or at(t, at + n) == ?>, do: at, else: code_end(t, at + 1, e, name)
      _ -> e
    end
  end

  defp ahead(t, i, n), do: slice(t, i, min(i + n, byte_size(t)))
  defp starts?(t, i, s), do: ahead(t, i, byte_size(s)) == s
  defp quote_at(t, i), do: Enum.find(["'", "&#39;", "&#x27;", "&apos;"], &starts?(t, i, &1))

  # a quote at the start or the end of a word: {q, the entity}, or nil
  defp turn({single, double}, which, before, next) do
    open? = if which == :double, do: double, else: single

    if if(open?, do: is_boundary(next), else: is_boundary(before)) do
      q = if which == :double, do: {single, not open?}, else: {not open?, double}
      {q, IO.iodata_to_binary(["&", if(open?, do: "r", else: "l"), if(which == :double, do: "d", else: "s"), "quo;"])}
    end
  end

  # the quote's last character is at i; `mark`: how it's written
  defp single_quote(q, before, t, i, e, mark) do
    second = quote_at(t, i + 1)
    n = if second, do: byte_size(second), else: 0

    cond do
      i + 1 >= e ->
        {0, q, mark}

      # two are a double one
      second != nil and turn(q, :double, before, at(t, i + 1 + n)) != nil ->
        {q, s} = turn(q, :double, before, at(t, i + 1 + n))
        {n, q, s}

      turn(q, :single, before, at(t, i + 1)) != nil ->
        {q, s} = turn(q, :single, before, at(t, i + 1))
        {0, q, s}

      apostrophe?(t, i, e) ->
        {0, q, "&rsquo;"}

      true ->
        {0, q, mark}
    end
  end

  # students', Tom's, isn't, I'm, I'd, you're, you'll, you've. (Where one more
  # character ends the text, any will do: the C counts one too few)
  defp apostrophe?(t, i, e) do
    is_boundary(at(t, i + 1)) or
      (ascii_downcase(ahead(t, i + 1, 1)) in ~w(s t m d) and (e - i == 3 or is_boundary(at(t, i + 2)))) or
      (ascii_downcase(ahead(t, i + 1, 2)) in ~w(re ll ve) and (e - i == 4 or is_boundary(at(t, i + 3))))
  end
end
