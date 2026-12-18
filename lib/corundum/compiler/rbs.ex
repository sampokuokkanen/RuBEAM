defmodule Corundum.Compiler.Rbs do
  @moduledoc ~S"""
  Inline RBS comments, read as ZRuby reads them: `#: (Integer, ?String) -> Foo`
  on the lines above a `def`, `@x = v #: Foo` after an assignment, and
  `attr_reader :x #: Foo` (or `#: Foo` on the line above it). Rails master
  carries them on its hot paths (ActiveModel's attribute sets).

  Only what a type says about classes is kept: a type is a list of terms,
  `{:name, "A::B"}` (resolved later, in the lexical scope of the code), or
  `:any`. Generics, tuples, records and procs become their class (`Array[X]` is
  an Array); interfaces, type variables, `untyped`, `self` and the like are
  `:any`.
  """

  # names RBS means as the core class, whatever the namespace defines
  @core ~w(Integer Float String Symbol Array Hash Proc Regexp Range NilClass TrueClass FalseClass)

  @doc "The core class names RBS types name directly"
  def core, do: @core

  @doc """
  The types an annotated def gives its parameters, `%{name => terms}`, or %{}
  when the def has no single method type above it. `lines` is the file's lines.
  """
  def params(def_node, lines) do
    with true <- holds_def?(lines, def_node),
         {:ok, text} <- method_comment(lines, line_of(def_node)),
         {:ok, ps} <- param_list(text) do
      bind(def_node["parameters"], ps)
    else
      _ -> %{}
    end
  end

  @doc "What an annotated def returns: terms, or :any"
  def returns(def_node, lines) do
    with true <- holds_def?(lines, def_node),
         {:ok, text} <- method_comment(lines, line_of(def_node)),
         [_, ret] <- split_arrow(text) do
      type(ret)
    else
      _ -> :any
    end
  end

  @doc "The type a trailing `#: T` on source line `l` (which must contain `word`) declares, or nil"
  def trailing(lines, l, word) do
    with line when is_binary(line) <- at(lines, l),
         true <- String.contains?(line, word),
         [_, t] <- Regex.run(~r/^[^#"']*\S[^#"']*#:\s*(.+?)\s*$/, line) do
      type(t)
    else
      _ -> nil
    end
  end

  @doc "The type a `#: T` alone on the line above line `l` (which must contain `word`) declares, or nil"
  def above(lines, l, word) do
    with true <- String.contains?(at(lines, l) || "", word),
         line when is_binary(line) <- at(lines, l - 1),
         [_, t] <- Regex.run(~r/^\s*#:\s*([^(].*?)\s*$/, line) do
      type(t)
    else
      _ -> nil
    end
  end

  defp line_of(%{"line" => l}), do: elem(Corundum.Loader.decode_line(l), 1)

  # (the line is the def's: lines of some code are read from its file by number)
  defp holds_def?(lines, %{"name" => n} = d), do: String.contains?(at(lines, line_of(d)) || "", "def ") and String.contains?(at(lines, line_of(d)) || "", n)

  # (lines: a tuple of a file's lines, or a function from a line number to one)
  defp at(lines, l) when is_function(lines, 1) and l >= 1, do: lines.(l)
  defp at(lines, l) when is_tuple(lines) and l >= 1 and l <= tuple_size(lines), do: elem(lines, l - 1)
  defp at(_, _), do: nil

  # the one `#:` method type (with its `#|` continuation lines) in the comment
  # lines directly above line `l` (the last few: a type sits right above its
  # def, under the method's documentation); overloads aren't read
  @reach 6

  defp method_comment(lines, l) do
    block = comment_lines(lines, l - 1, @reach, [])

    {types, _} =
      Enum.reduce(block, {[], false}, fn s, {acc, open?} ->
        cond do
          String.starts_with?(s, "#:") -> {[String.trim(String.trim_leading(s, "#:")) | acc], true}
          open? and String.starts_with?(s, "#|") -> {[hd(acc) <> " " <> String.trim(String.trim_leading(s, "#|")) | tl(acc)], true}
          true -> {acc, false}
        end
      end)

    case types do
      [t] -> if String.starts_with?(t, "("), do: {:ok, t}, else: :error
      _ -> :error
    end
  end

  defp comment_lines(_, _, 0, acc), do: acc

  defp comment_lines(lines, l, n, acc) do
    case at(lines, l) do
      s when is_binary(s) ->
        case String.trim_leading(s) do
          "#" <> _ = c -> comment_lines(lines, l - 1, n - 1, [c | acc])
          _ -> acc
        end

      _ ->
        acc
    end
  end

  defp split_arrow(text) do
    case close_paren(text) do
      nil -> nil
      i ->
        params = binary_part(text, 1, i - 1)
        rest = binary_part(text, i + 1, byte_size(text) - i - 1) |> String.trim()
        # (a block type `?{ … }` or `{ … }` before the arrow)
        rest = if String.starts_with?(rest, ["{", "?{"]), do: skip_block(rest), else: rest

        case rest do
          "->" <> ret -> [params, String.trim(ret)]
          _ -> nil
        end
    end
  end

  defp skip_block(s) do
    s = String.trim_leading(s, "?")
    case close(s, "{", "}") do
      nil -> ""
      i -> s |> binary_part(i + 1, byte_size(s) - i - 1) |> String.trim()
    end
  end

  defp close_paren(text), do: close(text, "(", ")")

  # the index of the bracket closing the one text starts with
  defp close(text, _o, _c) do
    text
    |> String.graphemes()
    |> Enum.with_index()
    |> Enum.reduce_while(0, fn {ch, i}, depth ->
      d = depth + nest(ch)
      if d == 0 and i > 0, do: {:halt, {:at, i}}, else: {:cont, d}
    end)
    |> case do
      {:at, i} -> byte_size(text |> String.graphemes() |> Enum.take(i) |> Enum.join())
      _ -> nil
    end
  end

  defp nest(ch) when ch in ["(", "[", "{"], do: 1
  defp nest(ch) when ch in [")", "]", "}"], do: -1
  defp nest(_), do: 0

  # the parameters of a method type, each {kind, name or nil, terms}
  defp param_list(text) do
    case split_arrow(text) do
      [params, _] ->
        {:ok,
         params
         |> split_top(",")
         |> Enum.map(&String.trim/1)
         |> Enum.reject(&(&1 == ""))
         |> Enum.map(&param/1)}

      _ ->
        :error
    end
  end

  defp param("**" <> t), do: {:kwrest, nil, type(drop_name(t))}
  defp param("*" <> t), do: {:rest, nil, type(drop_name(t))}

  defp param(p) do
    case Regex.run(~r/^(\?)?([a-z_]\w*[?!]?):\s*(.+)$/, p) do
      [_, opt, k, t] -> {if(opt == "?", do: :optkey, else: :key), k, type(t)}
      nil ->
        case p do
          "?" <> t -> {:opt, nil, type(drop_name(t))}
          t -> {:req, nil, type(drop_name(t))}
        end
    end
  end

  # `Integer index`: the name after a positional's type
  defp drop_name(t) do
    t = String.trim(t)

    case Regex.run(~r/^(.*\S)\s+([a-z_]\w*)$/, t) do
      [_, ty, _] -> if top_level_space?(ty <> " "), do: ty, else: t
      nil -> t
    end
  end

  defp top_level_space?(s), do: length(split_top(s, " ")) > 1

  # positionals in order (required before the rest, optional, trailing after a
  # rest); keywords by name
  defp bind(nil, _), do: %{}

  defp bind(ps, rbs) do
    names = fn l -> Enum.map(l || [], &(&1["name"])) end
    {before, after_rest} = Enum.split_while(rbs, &(elem(&1, 0) != :rest))
    reqs = for {:req, _, t} <- before, do: t
    opts = for {:opt, _, t} <- before, do: t
    posts = for {:req, _, t} <- after_rest, do: t
    keys = for {k, n, t} <- rbs, k in [:key, :optkey], into: %{}, do: {n, t}

    pos = fn l, ts -> Enum.zip(names.(l), ts) |> Enum.reject(fn {n, _} -> n == nil end) end

    kw =
      for %{"name" => n} <- ps["keywords"] || [], Map.has_key?(keys, n), do: {n, keys[n]}

    rest =
      case {ps["rest"], Enum.find(rbs, &(elem(&1, 0) == :rest))} do
        {%{"name" => n}, {_, _, _}} when is_binary(n) -> [{n, [{:name, "Array"}]}]
        _ -> []
      end

    # (a count that doesn't match the def is a type for some other def)
    if length(reqs) == length(ps["requireds"] || []) and length(opts) <= length(ps["optionals"] || []) and
         length(posts) == length(ps["posts"] || []) do
      Map.new(pos.(ps["requireds"], reqs) ++ pos.(ps["optionals"], opts) ++ pos.(ps["posts"], posts) ++ kw ++ rest)
    else
      %{}
    end
  end

  @doc "A type's terms: [{:name, n}] (unions, nilable `T?`) or :any"
  def type(t) do
    t = String.trim(t)

    case split_top(t, "|") do
      [one] -> one_type(one)
      many -> many |> Enum.map(&type/1) |> Enum.reduce(fn a, b -> if a == :any or b == :any, do: :any, else: a ++ b end)
    end
  end

  defp one_type(t) do
    t = String.trim(t)

    cond do
      t == "" -> :any
      String.starts_with?(t, "(") and close_paren(t) == byte_size(t) - 1 -> type(binary_part(t, 1, byte_size(t) - 2))
      String.ends_with?(t, "?") and not String.ends_with?(t, "??") -> plus_nil(one_type(String.trim_trailing(t, "?")))
      String.starts_with?(t, "[") -> [{:name, "Array"}]
      String.starts_with?(t, "{") -> [{:name, "Hash"}]
      String.starts_with?(t, "^") -> [{:name, "Proc"}]
      String.starts_with?(t, ":") -> [{:name, "Symbol"}]
      String.starts_with?(t, ["\"", "'"]) -> [{:name, "String"}]
      Regex.match?(~r/^-?\d+$/, t) -> [{:name, "Integer"}]
      t == "nil" -> [{:name, "NilClass"}]
      t == "bool" -> [{:name, "TrueClass"}, {:name, "FalseClass"}]
      t == "true" -> [{:name, "TrueClass"}]
      t == "false" -> [{:name, "FalseClass"}]
      t == "bot" -> []
      true ->
        case Regex.run(~r/^(::)?([A-Z]\w*(?:::[A-Z]\w*)*)(\[.*\])?$/s, t) do
          [_, root, name | _] -> [{:name, root <> name}]
          # untyped, top, void, self, instance, interfaces, type variables, singleton(…)
          _ -> :any
        end
    end
  end

  defp plus_nil(:any), do: :any
  defp plus_nil(ts), do: ts ++ [{:name, "NilClass"}]

  # split on sep outside brackets (and outside `->` arrows' `>`)
  defp split_top(s, sep) do
    {parts, cur, _} =
      s
      |> String.graphemes()
      |> Enum.reduce({[], "", 0}, fn ch, {parts, cur, d} ->
        cond do
          ch == sep and d == 0 -> {[cur | parts], "", d}
          true -> {parts, cur <> ch, d + nest(ch)}
        end
      end)

    Enum.reverse([cur | parts])
  end
end
