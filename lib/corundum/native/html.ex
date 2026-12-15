defmodule Corundum.Native.HTML do
  @moduledoc """
  Tolerant HTML parsing for the Nokogiri shim: a tokenizer plus a tree builder
  with the common HTML repair rules, producing a clean element tree:

    * void elements (`<br>`, `<img>`) never take children
    * `<p>` closes at the next block element; `<li>`, `<td>`, `<tr>`,
      `<option>`, `<dt>`/`<dd>` close an open sibling of the same kind
    * stray end tags are ignored; an end tag closes everything opened inside
    * `<script>` / `<style>` bodies are raw text
    * tag and attribute names are lowercased; named and numeric character
      references are decoded; a bare attribute (`checked`) gets its name as value
    * the result is wrapped in `<html><body>` unless it has an `<html>` root

  The same machinery in `:xml` mode (names kept as written, none of the HTML
  rules, first root kept) recovers broken XML, like libxml2's RECOVER mode.

  This is not the full HTML5 tree-construction algorithm (no foster
  parenting or adoption agency), so badly misnested markup can come out shaped
  differently from a browser's DOM.

  Tree nodes: `{name, attrs, children}` and `{:text, binary}`. After cleaning,
  every name is a valid XML name and adjacent texts are merged, so the tree
  serializes (`serialize/1`) to XML that `xmerl` parses into the same shape.
  """

  @void ~w(area base br col embed hr img input link meta param source track wbr)
  @raw ~w(script style textarea title)
  @p_closers ~w(address article aside blockquote details div dl fieldset figcaption figure footer form h1 h2 h3 h4 h5 h6 header hgroup hr main menu nav ol p pre section table ul)
  @closes %{
    "li" => ~w(li),
    "dt" => ~w(dt dd),
    "dd" => ~w(dt dd),
    "td" => ~w(td th),
    "th" => ~w(td th),
    "tr" => ~w(tr td th),
    "option" => ~w(option),
    "thead" => ~w(tbody tfoot tr td th),
    "tbody" => ~w(thead tfoot tr td th),
    "tfoot" => ~w(thead tbody tr td th)
  }
  @head_only ~w(title meta link base style)

  @doc "-> the root element of the repaired tree"
  def parse(src, mode \\ :html) do
    src
    |> then(&if(String.valid?(&1), do: &1, else: String.replace_invalid(&1, "\uFFFD")))
    |> tokens([], mode)
    |> tree(mode)
    |> wrap(mode)
    |> clean()
    |> hd()
  end

  def to_xhtml(src, mode \\ :html), do: src |> parse(mode) |> serialize()

  @doc """
  An HTML document as libxml2 builds it -> {doctype, leading_comments, root}:
  the `<!DOCTYPE ...>` text (libxml2's HTML 4.0 Transitional default when the
  source has none) and the comments before the root, which stay outside it.
  """
  @default_doctype ~s(DOCTYPE html PUBLIC "-//W3C//DTD HTML 4.0 Transitional//EN" "http://www.w3.org/TR/REC-html40/loose.dtd")
  def parse_document(src) do
    toks =
      src
      |> then(&if(String.valid?(&1), do: &1, else: String.replace_invalid(&1, "\uFFFD")))
      |> tokens([], :html)

    doctype = Enum.find_value(toks, fn {:doctype, d} -> normalize_doctype(d); _ -> nil end) || @default_doctype
    toks = Enum.reject(toks, &match?({:doctype, _}, &1))

    {lead, rest} =
      Enum.split_while(toks, fn
        {:comment, _} -> true
        {:text, t} -> String.trim(t) == ""
        _ -> false
      end)

    comments = for {:comment, c} <- lead, do: {:comment, xml_chars(c)}
    [root] = rest |> tree(:html) |> wrap(:html) |> clean()
    {doctype, comments, root}
  end

  # `<!doctype html>` is kept as libxml2 prints it: DOCTYPE upper-cased
  defp normalize_doctype(d), do: "DOCTYPE" <> binary_part(d, 7, byte_size(d) - 7)

  @doc """
  Fragment parsing (`Nokogiri::HTML4::DocumentFragment`): the nodes as they
  come, with no html/head/body wrapper (stray ones are unwrapped).
  """
  def parse_fragment(src, mode \\ :html) do
    src
    |> then(&if(String.valid?(&1), do: &1, else: String.replace_invalid(&1, "\uFFFD")))
    |> tokens([], mode)
    |> tree(mode)
    |> Enum.flat_map(&unwrap_doc(&1, mode))
    |> Enum.flat_map(&clean/1)
    |> merge_texts()
  end

  defp unwrap_doc({n, _, kids}, :html) when n in ["html", "head", "body"], do: Enum.flat_map(kids, &unwrap_doc(&1, :html))
  defp unwrap_doc(node, _), do: [node]

  def serialize(root), do: IO.iodata_to_binary(xml(root))

  # --- tokenizer -> [{:start, name, attrs, self_closing}, {:end, name}, {:text, s}, {:raw, s}]

  # tag and attribute names are ASCII: lowercase only when needed
  defp norm(name, :html), do: if(has_upper?(name), do: String.downcase(name, :ascii), else: name)
  defp norm(name, :xml), do: name

  defp tokens("", acc, _m), do: Enum.reverse(acc)
  defp tokens("<!--" <> rest, acc, m) do
    {body, rest} = split_at(rest, "-->")
    tokens(rest, [{:comment, body} | acc], m)
  end

  defp tokens("<![CDATA[" <> rest, acc, m) do
    {body, rest} = split_at(rest, "]]>")
    tokens(rest, [{:raw, body} | acc], m)
  end

  defp tokens("<!" <> rest, acc, m) do
    {body, rest} = split_at(rest, ">")

    if String.upcase(binary_part(body, 0, min(7, byte_size(body)))) == "DOCTYPE",
      do: tokens(rest, [{:doctype, body} | acc], m),
      else: tokens(rest, acc, m)
  end
  defp tokens("<?" <> rest, acc, m), do: tokens(after_str(rest, ">"), acc, m)

  defp tokens("</" <> rest, acc, m) do
    case name_len(rest) do
      0 -> tokens(after_str(rest, ">"), acc, m)
      n -> tokens(after_str(rest, ">"), [{:end, norm(binary_part(rest, 0, n), m)} | acc], m)
    end
  end

  defp tokens("<" <> rest = src, acc, m) do
    case name_len(rest) do
      0 ->
        {text, rest} = text(binary_part(src, 1, byte_size(src) - 1))
        tokens(rest, [{:text, "<" <> text} | acc], m)

      n ->
        name = norm(binary_part(rest, 0, n), m)
        {attrs, self_closing, rest} = attrs(binary_part(rest, n, byte_size(rest) - n), [], m)
        acc = [{:start, name, attrs, self_closing} | acc]

        if m == :html and name in @raw and not self_closing do
          {body, rest} = raw_text(rest, name, 0)
          # script/style are raw text; title/textarea still decode references
          body_tok = if name in ~w(title textarea), do: {:text, body}, else: {:raw, body}
          tokens(rest, [{:end, name}, body_tok | acc], m)
        else
          tokens(rest, acc, m)
        end
    end
  end

  defp tokens(src, acc, m) do
    {text, rest} = text(src)
    tokens(rest, [{:text, text} | acc], m)
  end

  defp has_upper?(<<c, _::binary>>) when c in ?A..?Z, do: true
  defp has_upper?(<<_, rest::binary>>), do: has_upper?(rest)
  defp has_upper?(<<>>), do: false

  defguardp letter(c) when c in ?a..?z or c in ?A..?Z
  defguardp alnum(c) when letter(c) or c in ?0..?9

  # length of a tag name at the start (first char a letter or _), 0 if none
  defp name_len(<<c, rest::binary>>) when letter(c) or c == ?_, do: 1 + name_tail(rest, 0)
  defp name_len(_), do: 0

  defp name_tail(<<c, rest::binary>>, n) when alnum(c) or c in [?_, ?-, ?., ?:], do: name_tail(rest, n + 1)
  defp name_tail(_, n), do: n

  defp text(src) do
    case :binary.match(src, "<") do
      {i, _} -> {binary_part(src, 0, i), binary_part(src, i, byte_size(src) - i)}
      :nomatch -> {src, ""}
    end
  end

  # {before, after_stop}
  defp split_at(src, stop) do
    case :binary.match(src, stop) do
      {i, l} -> {binary_part(src, 0, i), binary_part(src, i + l, byte_size(src) - i - l)}
      :nomatch -> {src, ""}
    end
  end

  defp after_str(src, stop), do: elem(split_at(src, stop), 1)

  # body up to `</name` (any case), and what follows that end tag
  defp raw_text(src, name, from) do
    case :binary.match(src, "</", scope: {from, byte_size(src) - from}) do
      {i, _} ->
        n = byte_size(name)
        cand = binary_part(src, i + 2, min(n, byte_size(src) - i - 2))

        if String.downcase(cand) == name and name_ends?(src, i + 2 + n) do
          {binary_part(src, 0, i), after_str(binary_part(src, i, byte_size(src) - i), ">")}
        else
          raw_text(src, name, i + 2)
        end

      :nomatch ->
        {src, ""}
    end
  end

  # the end tag's name stops here (`</script>`, not `</scripts>`)
  defp name_ends?(src, at) when at >= byte_size(src), do: true

  defp name_ends?(src, at) do
    c = :binary.at(src, at)
    not alnum(c)
  end

  defp attrs(src, acc, m) do
    case skip_ws(src) do
      "" -> {Enum.reverse(acc), false, ""}
      "/>" <> rest -> {Enum.reverse(acc), true, rest}
      ">" <> rest -> {Enum.reverse(acc), false, rest}
      "/" <> rest -> attrs(rest, acc, m)
      src -> attr(src, acc, m)
    end
  end

  defp attr(src, acc, m) do
    n = attr_name_len(src, 0)
    name = norm(binary_part(src, 0, n), m)
    rest = skip_ws(binary_part(src, n, byte_size(src) - n))

    case rest do
      "=" <> rest ->
        {value, rest} = attr_value(skip_ws(rest))
        attrs(rest, [{name, decode(value)} | acc], m)

      _ ->
        # a bare attribute (`<input checked>`) gets its own name as value in HTML, like libxml2
        attrs(rest, [{name, if(m == :html, do: name, else: "")} | acc], m)
    end
  end

  # attrs/3 has already stopped at whitespace, "/" and ">", so n >= 1 except
  # for a stray "="; take that one character as the name
  defp attr_name_len(<<c, rest::binary>>, n) when c not in [?\s, ?\t, ?\n, ?\r, ?\f, ?=, ?/, ?>], do: attr_name_len(rest, n + 1)
  defp attr_name_len(_, 0), do: 1
  defp attr_name_len(_, n), do: n

  defp attr_value("\"" <> rest), do: split_at(rest, "\"")
  defp attr_value("'" <> rest), do: split_at(rest, "'")

  defp attr_value(src) do
    n = unquoted_len(src, 0)
    {binary_part(src, 0, n), binary_part(src, n, byte_size(src) - n)}
  end

  defp unquoted_len(<<c, rest::binary>>, n) when c not in [?\s, ?\t, ?\n, ?\r, ?\f, ?>], do: unquoted_len(rest, n + 1)
  defp unquoted_len(_, n), do: n

  defp skip_ws(<<c, rest::binary>>) when c in [?\s, ?\t, ?\n, ?\r, ?\f], do: skip_ws(rest)
  defp skip_ws(src), do: src

  # --- tree builder: stack of {name, attrs, children_reversed}

  defp tree(tokens, m) do
    {:root, [], kids} = Enum.reduce(tokens, [{:root, [], []}], &step(&1, &2, m)) |> close_all()
    Enum.reverse(kids)
  end

  defp step({:text, t}, stack, _m), do: append(stack, {:text, decode(t)})
  defp step({:raw, t}, stack, _m), do: append(stack, {:text, t})
  defp step({:comment, t}, stack, _m), do: append(stack, {:comment, t})
  defp step({:doctype, _}, stack, _m), do: stack

  defp step({:start, name, attrs, self_closing}, stack, m) do
    stack = if m == :html, do: auto_close(stack, name), else: stack

    if (m == :html and name in @void) or self_closing,
      do: append(stack, {name, attrs, []}),
      else: [{name, attrs, []} | stack]
  end

  defp step({:end, name}, stack, _m) do
    if Enum.any?(stack, &(elem(&1, 0) == name)), do: pop_until(stack, name), else: stack
  end

  defp auto_close([{top, _, _} | _] = stack, name) do
    closes = Map.get(@closes, name, []) ++ if(name in @p_closers, do: ["p"], else: [])
    if top in closes, do: auto_close(pop(stack), name), else: stack
  end

  defp append([{n, a, kids} | rest], node), do: [{n, a, [node | kids]} | rest]

  defp pop([{n, a, kids} | rest]), do: append(rest, {n, a, Enum.reverse(kids)})

  defp pop_until([{name, _, _} | _] = stack, name), do: pop(stack)
  defp pop_until(stack, name), do: stack |> pop() |> pop_until(name)

  defp close_all([root]), do: root
  defp close_all(stack), do: stack |> pop() |> close_all()

  # --- root ------------------------------------------------------------------------

  # recovered XML keeps its first root element, like libxml2
  defp wrap(nodes, :xml), do: Enum.find(nodes, {"root", [], []}, &match?({_, _, _}, &1))

  defp wrap(nodes, :html) do
    case Enum.reject(nodes, &blank?/1) do
      [{"html", _, _} = html] ->
        html

      _ ->
        {head, body} = Enum.split_with(nodes, &match?({n, _, _} when n in @head_only, &1))
        {head, body} = unwrap_sections(head, body)
        # libxml2 creates <head> only for head content
        if head == [],
          do: {"html", [], [{"body", [], body}]},
          else: {"html", [], [{"head", [], head}, {"body", [], body}]}
    end
  end

  # fragments that already have <head>/<body> keep their contents
  defp unwrap_sections(head, body) do
    case Enum.split_with(body, &match?({n, _, _} when n in ["head", "body"], &1)) do
      {[], _} -> {head, body}
      {sections, rest} ->
        h = for {"head", _, k} <- sections, x <- k, do: x
        b = for {"body", _, k} <- sections, x <- k, do: x
        {head ++ h, b ++ Enum.reject(rest, &blank?/1)}
    end
  end

  defp blank?({:comment, _}), do: true
  defp blank?({:text, t}), do: String.trim(t) == ""
  defp blank?(_), do: false

  # --- clean: what XML can carry ------------------------------------------------------

  # -> list of nodes (an element with an invalid name is replaced by its children;
  # an invalid root becomes <root>)
  defp clean({:comment, t}), do: [{:comment, xml_chars(t)}]
  defp clean({:text, ""}), do: []
  defp clean({:text, t}), do: [{:text, xml_chars(t)}]

  defp clean({name, attrs, kids}) do
    kids = kids |> Enum.flat_map(&clean/1) |> merge_texts()

    if xml_name?(name) do
      attrs = for {k, v} <- Enum.uniq_by(attrs, &elem(&1, 0)), xml_name?(k), do: {k, xml_chars(v)}
      [{name, attrs, kids}]
    else
      kids
    end
  end

  defp merge_texts([{:text, a}, {:text, b} | rest]), do: merge_texts([{:text, a <> b} | rest])
  defp merge_texts([x | rest]), do: [x | merge_texts(rest)]
  defp merge_texts([]), do: []

  # control characters XML 1.0 forbids become U+FFFD
  defp xml_chars(t) do
    if needs_scrub?(t),
      do: for(<<c::utf8 <- t>>, into: "", do: if(bad_char?(c), do: "�", else: <<c::utf8>>)),
      else: t
  end

  defp needs_scrub?(<<c, _::binary>>) when c < 0x20 and c not in [?\t, ?\n, ?\r], do: true
  defp needs_scrub?(<<0xEF, 0xBF, c, _::binary>>) when c in [0xBE, 0xBF], do: true
  defp needs_scrub?(<<_, rest::binary>>), do: needs_scrub?(rest)
  defp needs_scrub?(<<>>), do: false

  defp bad_char?(c), do: (c < 0x20 and c not in [?\t, ?\n, ?\r]) or c in [0xFFFE, 0xFFFF]

  defp xml_name?(<<c, rest::binary>>) when letter(c) or c == ?_, do: name_rest?(rest, false)
  defp xml_name?(_), do: false

  defp name_rest?(<<?:, c, rest::binary>>, false) when letter(c) or c == ?_, do: name_rest?(rest, true)
  defp name_rest?(<<c, rest::binary>>, colon) when alnum(c) or c in [?_, ?-, ?.], do: name_rest?(rest, colon)
  defp name_rest?(<<>>, _), do: true
  defp name_rest?(_, _), do: false

  # --- output -------------------------------------------------------------------

  defp xml({:text, t}), do: Corundum.Native.XML.esc(t)
  # "--" can't appear in an XML comment
  defp xml({:comment, t}), do: ["<!--", String.replace(t, "--", "- -"), "-->"]

  defp xml({name, attrs, kids}) do
    ["<", name, Enum.map(attrs, fn {k, v} -> [" ", k, "=\"", Corundum.Native.XML.esc_attr(v), "\""] end), ">",
     Enum.map(kids, &xml/1), "</", name, ">"]
  end

  # --- character references --------------------------------------------------------

  @entities %{
    "amp" => "&", "lt" => "<", "gt" => ">", "quot" => "\"", "apos" => "'", "nbsp" => " ",
    "copy" => "©", "reg" => "®", "trade" => "™", "hellip" => "…", "mdash" => "—", "ndash" => "–",
    "laquo" => "«", "raquo" => "»", "lsquo" => "‘", "rsquo" => "’", "ldquo" => "“", "rdquo" => "”",
    "bull" => "•", "middot" => "·", "deg" => "°", "euro" => "€", "pound" => "£", "yen" => "¥",
    "cent" => "¢", "sect" => "§", "para" => "¶", "times" => "×", "divide" => "÷", "plusmn" => "±",
    "frac12" => "½", "frac14" => "¼", "frac34" => "¾", "auml" => "ä", "ouml" => "ö", "uuml" => "ü",
    "Auml" => "Ä", "Ouml" => "Ö", "Uuml" => "Ü", "szlig" => "ß", "eacute" => "é", "egrave" => "è",
    "aacute" => "á", "agrave" => "à", "ccedil" => "ç", "ntilde" => "ñ", "larr" => "←", "rarr" => "→",
    "uarr" => "↑", "darr" => "↓", "hearts" => "♥", "check" => "✓", "shy" => "­", "zwj" => "‍"
  }

  @doc "Decodes `&name;`, `&#123;` and `&#x1F;`; anything else stays literal."
  def decode(s) do
    case :binary.match(s, "&") do
      :nomatch -> s
      {i, _} -> IO.iodata_to_binary([binary_part(s, 0, i) | decode_from(binary_part(s, i, byte_size(s) - i))])
    end
  end

  # s starts with "&"
  defp decode_from(s) do
    {out, rest} =
      with {j, _} <- :binary.match(s, ";", scope: {0, min(byte_size(s), 34)}),
           c when c != nil <- char_ref(binary_part(s, 1, j - 1)) do
        {c, binary_part(s, j + 1, byte_size(s) - j - 1)}
      else
        _ -> {"&", binary_part(s, 1, byte_size(s) - 1)}
      end

    case :binary.match(rest, "&") do
      :nomatch -> [out, rest]
      {i, _} -> [out, binary_part(rest, 0, i) | decode_from(binary_part(rest, i, byte_size(rest) - i))]
    end
  end

  defp char_ref("#x" <> hex), do: num_ref(hex, 16)
  defp char_ref("#X" <> hex), do: num_ref(hex, 16)
  defp char_ref("#" <> dec), do: num_ref(dec, 10)
  defp char_ref(name), do: Map.get(@entities, name)

  defp num_ref(digits, base) do
    case Integer.parse(digits, base) do
      {n, ""} -> cp(n)
      _ -> nil
    end
  end

  # characters XML 1.0 can't carry become U+FFFD
  defp cp(n) when n in [0x9, 0xA, 0xD] or (n >= 0x20 and n <= 0xD7FF) or (n >= 0xE000 and n <= 0xFFFD) or (n >= 0x10000 and n <= 0x10FFFF), do: <<n::utf8>>
  defp cp(_), do: "�"
end
