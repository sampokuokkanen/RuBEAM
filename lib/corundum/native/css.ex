defmodule Corundum.Native.CSS do
  @moduledoc """
  CSS selectors for the Nokogiri shim, matched directly against the document
  tree (Corundum.Native.XML), right to left like a browser.

  Supported: `tag`, `*`, `#id`, `.class`, `[attr]`, `[attr=v]` (also `~=`
  `^=` `$=` `*=` `|=`, quoted or bare values), combinators (descendant, `>`,
  `+`, `~`), selector lists (`a, b`), and `:first-child` `:last-child`
  `:only-child` `:nth-child(n|odd|even|an+b)` `:first-of-type` `:last-of-type`
  `:empty` `:not(simple selector)`.
  """
  alias Corundum.Native.XML

  @doc "-> list of complex selectors, each [{compound, combinator_to_its_left}] right to left"
  def parse(src) do
    case Process.get({__MODULE__, src}) do
      nil ->
        sel = src |> String.trim() |> list([]) |> Enum.map(&Enum.reverse/1)
        Process.put({__MODULE__, src}, sel)
        sel

      sel ->
        sel
    end
  end

  defp bad(src), do: Corundum.RubyError.raise!("Nokogiri::CSS::SyntaxError", "unexpected '#{src}'")

  # selector list
  defp list(src, acc) do
    {complex, rest} = complex(src, nil, [])
    acc = [complex | acc]

    case String.trim_leading(rest) do
      "" -> Enum.reverse(acc)
      "," <> more -> list(String.trim_leading(more), acc)
      other -> bad(other)
    end
  end

  # complex selector: compounds joined by combinators -> {[{compound, comb}] left to right, rest}
  defp complex(src, comb, acc) do
    {compound, rest} = compound(src, %{tag: nil, id: nil, classes: [], attrs: [], pseudos: []})
    if compound == :empty, do: bad(src)
    acc = [{compound, comb} | acc]
    trimmed = String.trim_leading(rest)

    cond do
      trimmed == "" or String.starts_with?(trimmed, [",", ")"]) -> {Enum.reverse(acc), trimmed}
      String.starts_with?(trimmed, ">") -> complex(trim1(trimmed), :child, acc)
      String.starts_with?(trimmed, "+") -> complex(trim1(trimmed), :adjacent, acc)
      String.starts_with?(trimmed, "~") -> complex(trim1(trimmed), :sibling, acc)
      trimmed != rest -> complex(trimmed, :descendant, acc)
      true -> bad(rest)
    end
  end

  defp trim1(<<_, rest::binary>>), do: String.trim_leading(rest)

  @ident ~r/^-?[_a-zA-Z\x{80}-\x{10FFFF}][-_a-zA-Z0-9\x{80}-\x{10FFFF}]*/u

  defp ident(src) do
    case Regex.run(@ident, src) do
      [id] -> {id, binary_part(src, byte_size(id), byte_size(src) - byte_size(id))}
      nil -> bad(src)
    end
  end

  defp compound("*" <> rest, c), do: compound(rest, %{c | tag: "*"})
  defp compound("#" <> rest, c), do: (fn {id, r} -> compound(r, %{c | id: id}) end).(ident(rest))
  defp compound("." <> rest, c), do: (fn {cl, r} -> compound(r, %{c | classes: [cl | c.classes]}) end).(ident(rest))

  defp compound("[" <> rest, c) do
    {name, rest} = ident(String.trim_leading(rest))
    rest = String.trim_leading(rest)

    {test, rest} =
      case Regex.run(~r/^([~^$*|]?=)\s*/, rest) do
        [m, op] ->
          {val, rest} = attr_value(binary_part(rest, byte_size(m), byte_size(rest) - byte_size(m)))
          {{op, val}, rest}

        nil ->
          {:present, rest}
      end

    case String.trim_leading(rest) do
      "]" <> rest -> compound(rest, %{c | attrs: [{name, test} | c.attrs]})
      other -> bad(other)
    end
  end

  defp compound(":" <> rest, c) do
    {name, rest} = ident(rest)

    {pseudo, rest} =
      case {name, rest} do
        {"not", "(" <> inner} ->
          {sel, rest} = complex(String.trim_leading(inner), nil, [])
          {{:not, Enum.reverse(sel)}, close_paren(rest)}

        {"nth-child", "(" <> inner} ->
          [arg, rest] = String.split(inner, ")", parts: 2)
          {{:nth, nth(String.trim(arg))}, rest}

        {n, rest} when n in ~w(first-child last-child only-child first-of-type last-of-type empty) ->
          {String.to_atom(n), rest}

        _ ->
          Corundum.RubyError.raise!("Nokogiri::CSS::SyntaxError", "unsupported pseudo-class :#{name}")
      end

    compound(rest, %{c | pseudos: [pseudo | c.pseudos]})
  end

  defp compound(src, c) do
    case {Regex.run(@ident, src), c} do
      # `ns|tag`: the element written `ns:tag`
      {[ns], %{tag: nil, id: nil, classes: [], attrs: [], pseudos: []}}
      when binary_part(src, byte_size(ns), min(1, byte_size(src) - byte_size(ns))) == "|" ->
        rest = binary_part(src, byte_size(ns) + 1, byte_size(src) - byte_size(ns) - 1)
        {[tag], _} = {Regex.run(@ident, rest) || bad(src), nil}
        compound(binary_part(rest, byte_size(tag), byte_size(rest) - byte_size(tag)), %{c | tag: ns <> ":" <> tag})

      {[tag], %{tag: nil, id: nil, classes: [], attrs: [], pseudos: []}} ->
        compound(binary_part(src, byte_size(tag), byte_size(src) - byte_size(tag)), %{c | tag: tag})

      _ ->
        if c == %{tag: nil, id: nil, classes: [], attrs: [], pseudos: []}, do: {:empty, src}, else: {c, src}
    end
  end

  defp close_paren(src) do
    case String.trim_leading(src) do
      ")" <> rest -> rest
      other -> bad(other)
    end
  end

  defp attr_value("\"" <> rest), do: (fn [v, r] -> {v, r} end).(String.split(rest, "\"", parts: 2))
  defp attr_value("'" <> rest), do: (fn [v, r] -> {v, r} end).(String.split(rest, "'", parts: 2))
  defp attr_value(src), do: ident(src)

  # an+b -> {a, b}
  defp nth("odd"), do: {2, 1}
  defp nth("even"), do: {2, 0}

  defp nth(s) do
    case Regex.run(~r/^([+-]?\d*)n\s*(?:([+-])\s*(\d+))?$/, s) do
      [_, a | b] ->
        a = case a do
          "" -> 1
          "+" -> 1
          "-" -> -1
          a -> String.to_integer(a)
        end

        b = case b do
          [sign, n] -> if(sign == "-", do: -String.to_integer(n), else: String.to_integer(n))
          _ -> 0
        end

        {a, b}

      nil ->
        {0, String.to_integer(s)}
    end
  end

  # --- matching ----------------------------------------------------------------

  def match?(selectors, h, id), do: Enum.any?(selectors, &complex?(&1, h, id))

  defp complex?([{compound, comb} | rest], h, id), do: compound?(compound, h, id) and related?(comb, rest, h, id)

  defp related?(nil, [], _h, _id), do: true
  defp related?(:child, rest, h, id), do: (p = parent_el(h, id)) != nil and complex?(rest, h, p)
  defp related?(:descendant, rest, h, id), do: Enum.any?(ancestor_els(h, id), &complex?(rest, h, &1))
  defp related?(:adjacent, rest, h, id), do: (s = prev_els(h, id) |> List.first()) != nil and complex?(rest, h, s)
  defp related?(:sibling, rest, h, id), do: Enum.any?(prev_els(h, id), &complex?(rest, h, &1))

  defp element?(h, id), do: XML.kind(h, id) == {:sym, "element"}
  defp parent_el(h, id), do: (p = XML.parent(h, id)) && element?(h, p) && p
  defp ancestor_els(h, id), do: Enum.filter(XML.ancestors(h, id), &element?(h, &1))

  # element siblings before id, nearest first
  defp prev_els(h, id) do
    XML.siblings(h, id) |> Enum.take_while(&(&1 != id)) |> Enum.filter(&element?(h, &1)) |> Enum.reverse()
  end

  defp element_sibs(h, id), do: XML.siblings(h, id) |> Enum.filter(&element?(h, &1))

  defp compound?(c, h, id) do
    {name, attrs} = XML.element_info(h, id)

    (c.tag in [nil, "*"] or c.tag == name) and
      (c.id == nil or attr(attrs, "id") == c.id) and
      Enum.all?(c.classes, &(&1 in classes(attrs))) and
      Enum.all?(c.attrs, &attr?(&1, attrs)) and
      Enum.all?(c.pseudos, &pseudo?(&1, h, id, name))
  end

  defp attr(attrs, k), do: (case List.keyfind(attrs, k, 0), do: ({_, v} -> v; nil -> nil))
  # HTML class separators are ASCII whitespace (String.split/1 would build a
  # Unicode-whitespace pattern on every call)
  defp classes(attrs), do: ws_split(attr(attrs, "class") || "")
  defp ws_split(s), do: :binary.split(s, [" ", "\t", "\n", "\r", "\f"], [:global, :trim_all])

  defp attr?({k, :present}, attrs), do: attr(attrs, k) != nil

  defp attr?({k, {op, want}}, attrs) do
    case attr(attrs, k) do
      nil -> false
      v ->
        case op do
          "=" -> v == want
          "~=" -> want in ws_split(v)
          "^=" -> want != "" and String.starts_with?(v, want)
          "$=" -> want != "" and String.ends_with?(v, want)
          "*=" -> want != "" and String.contains?(v, want)
          "|=" -> v == want or String.starts_with?(v, want <> "-")
        end
    end
  end

  defp pseudo?(:"first-child", h, id, _), do: List.first(element_sibs(h, id)) == id
  defp pseudo?(:"last-child", h, id, _), do: List.last(element_sibs(h, id)) == id
  defp pseudo?(:"only-child", h, id, _), do: element_sibs(h, id) == [id]
  defp pseudo?(:"first-of-type", h, id, name), do: Enum.find(element_sibs(h, id), &(elem(XML.element_info(h, &1), 0) == name)) == id
  defp pseudo?(:"last-of-type", h, id, name), do: element_sibs(h, id) |> Enum.filter(&(elem(XML.element_info(h, &1), 0) == name)) |> List.last() == id
  defp pseudo?(:empty, h, id, _), do: XML.children(h, id) == []
  defp pseudo?({:not, sel}, h, id, _), do: not complex?(sel, h, id)

  defp pseudo?({:nth, {a, b}}, h, id, _) do
    n = Enum.find_index(element_sibs(h, id), &(&1 == id)) + 1
    if a == 0, do: n == b, else: rem(n - b, a) == 0 and div(n - b, a) >= 0
  end
end
