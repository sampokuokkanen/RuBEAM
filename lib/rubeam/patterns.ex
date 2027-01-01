defmodule RuBEAM.Patterns do
  @moduledoc """
  Pattern matching (`case … in`, `x in pattern`, `x => pattern`), made of tests and
  assignments while parsing, so that nothing after the parser knows of it:

      case point                          t = point
      in {x: Integer => a} if a > 1  ->   if Hash === (h = …) && h.key?(:x) && Integer === h[:x] && (a = h[:x]; true) && a > 1

  A pattern is one of

      {:value, node}                      node === value
      {:var, name}, {:bind, p, name}      name is the value
      {:alt, a, b}
      {:array, const, before, rest, after}       rest: nil, or {:rest, name or nil}
      {:find, const, name or nil, patterns, name or nil}
      {:hash, const, [{key, p or nil}], rest}    rest: nil, :none (`**nil`), or {:rest, name or nil}
  """

  @doc "`x in pattern`: true or false"
  def predicate(value, pattern, l) do
    {t, set} = once(value, l)
    parens(set ++ [test(pattern, t, {l, nil})], l)
  end

  @doc "`x => pattern`: nil, or it raises"
  def required(value, pattern, l) do
    {t, set} = once(value, l)
    e = fresh("e", l)
    parens(set ++ [write(e, nil_node(l), l), if_node(test(pattern, t, {l, e}), [nil_node(l)], else_node([failed(t, e, l)], l), l)], l)
  end

  @doc "`case value in pattern if guard …`: clauses are {pattern, guard or nil, statements, line}"
  def case_in(value, clauses, else_, l) do
    {t, set} = once(value, l)
    # (the only one there is says why it didn't match)
    e = if match?([_], clauses) and else_ == nil, do: fresh("e", l)
    last = else_ || else_node([failed(t, e, l)], l)

    chain =
      clauses
      |> Enum.reverse()
      |> Enum.reduce(last, fn {pattern, guard, body, cl}, rest ->
        found = test(pattern, t, {cl, e})
        found = if guard, do: both(found, said(guard, fn -> str("guard clause does not return true", cl) end, t, {cl, e}), cl), else: found
        if_node(found, body, rest, cl)
      end)

    parens(set ++ if(e, do: [write(e, nil_node(l), l)], else: []) ++ [chain], l)
  end

  # ---------------------------------------------------------------------
  defp test({:value, n}, v, {l, _} = c),
    do: said(call(n, "===", [v], l), fn -> join([inspected(n, l), str(" === ", l), inspected(v, l), str(" does not return true", l)], l) end, v, c)

  defp test({:var, name}, v, {l, _}), do: set(name, v, l)
  defp test({:bind, p, name}, v, {l, _} = c), do: with_value(v, l, fn v -> both(test(p, v, c), set(name, v, l), l) end)
  defp test({:alt, a, b}, v, {l, _} = c), do: with_value(v, l, fn v -> node("or_node", l, %{"left" => test(a, v, c), "right" => test(b, v, c)}) end)

  defp test({:array, const, before, rest, after_}, v, {l, _} = c) do
    deconstructed(const, v, c, fn d ->
      n = length(before) + length(after_)
      size = call(d, "size", [], l)

      fits =
        said(call(size, if(rest, do: ">=", else: "=="), [int(n, l)], l), fn ->
          join([inspected(d, l), str(" length mismatch (given ", l), call(size, "to_s", [], l), str(", expected #{n}#{if rest, do: "+"})", l)], l)
        end, v, c)

      firsts = for {p, i} <- Enum.with_index(before), do: test(p, at(d, int(i, l), l), c)
      lasts = for {p, i} <- Enum.with_index(after_), do: test(p, at(d, int(i - length(after_), l), l), c)

      between =
        case rest do
          {:rest, name} when name != nil -> [set(name, call(d, "[]", [int(length(before), l), call(size, "-", [int(n, l)], l)], l), l)]
          _ -> []
        end

      all([fits] ++ firsts ++ between ++ lasts, l)
    end)
  end

  # `[*before, a, b, *after]`: the first place where the ones between match
  defp test({:find, const, before, patterns, after_}, v, {l, _} = c) do
    deconstructed(const, v, c, fn d ->
      n = length(patterns)
      size = call(d, "size", [], l)
      i = fresh("i", l)
      found = fresh("f", l)
      here = lvar(i, l)
      match = for({p, k} <- Enum.with_index(patterns), do: test(p, at(d, call(here, "+", [int(k, l)], l), l), {l, nil})) |> all(l)
      ends = for {name, value} <- [{before, call(d, "[]", [int(0, l), here], l)},
                                   {after_, call(d, "[]", [range(call(here, "+", [int(n, l)], l), l)], l)}], name != nil, do: set(name, value, l)

      search =
        node("while_node", l, %{
          "predicate" => both(call(lvar(found, l), "!", [], l), call(call(here, "+", [int(n, l)], l), "<=", [size], l), l),
          "statements" => stmts([if_node(match, [write(found, bool(true, l), l)], else_node([write(i, call(here, "+", [int(1, l)], l), l)], l), l)], l)
        })

      parens([write(i, int(0, l), l), write(found, bool(false, l), l), search,
              said(all([lvar(found, l) | ends], l), fn -> join([inspected(d, l), str(" does not match to find pattern", l)], l) end, v, c)], l)
    end)
  end

  defp test({:hash, const, pairs, rest}, v, {l, _} = c) do
    keys = for {k, _} <- pairs, do: sym(k, l)
    # (with `**rest` all of them are asked for)
    asked = if match?({:rest, name} when name != nil, rest) or rest == :none, do: nil_node(l), else: node("array_node", l, %{"elements" => keys})

    with_value(v, l, fn v ->
      h = fresh("h", l)
      hash = lvar(h, l)
      from = given(v, "Hash", "deconstruct_keys", [asked], l)
      is = said(parens([write(h, from, l), call(const("Hash", l), "===", [hash], l)], l), fn -> join([inspected(v, l), str(" does not respond to #deconstruct_keys", l)], l) end, v, c)

      each =
        Enum.flat_map(pairs, fn {k, p} ->
          has = said(call(hash, "key?", [sym(k, l)], l), fn -> node("array_node", l, %{"elements" => [sym(k, l), hash]}) end, v, c)
          [has, test(p || {:var, k}, call(hash, "[]", [sym(k, l)], l), c)]
        end)

      left = call(hash, "except", keys, l)

      last =
        case {pairs, rest} do
          {[], nil} -> [said(call(hash, "empty?", [], l), fn -> join([inspected(hash, l), str(" is not empty", l)], l) end, v, c)]
          {_, :none} -> [said(call(left, "empty?", [], l), fn -> join([str("rest of ", l), inspected(left, l), str(" is not empty", l)], l) end, v, c)]
          {_, {:rest, name}} when name != nil -> [set(name, left, l)]
          _ -> []
        end

      all(is_a(const, v, c) ++ [is] ++ each ++ last, l)
    end)
  end

  defp deconstructed(const, v, {l, _} = c, fun) do
    with_value(v, l, fn v ->
      d = fresh("d", l)
      from = given(v, "Array", "deconstruct", [], l)
      is = said(parens([write(d, from, l), call(const("Array", l), "===", [lvar(d, l)], l)], l), fn -> join([inspected(v, l), str(" does not respond to #deconstruct", l)], l) end, v, c)
      all(is_a(const, v, c) ++ [is, fun.(lvar(d, l))], l)
    end)
  end

  defp is_a(nil, _, _), do: []
  defp is_a(const, v, c), do: [test({:value, const}, v, c)]

  # an Array (a Hash) as it is; another object's `deconstruct` (`deconstruct_keys`), nil when it has none
  defp given(v, class, method, args, l) do
    r = fresh("r", l)
    wrong = call(nil, "raise", [const("TypeError", l), str("#{method} must return #{class}", l)], l)
    ask = parens([write(r, call(v, method, args, l), l), if_node(call(const(class, l), "===", [lvar(r, l)], l), [lvar(r, l)], else_node([wrong], l), l)], l)
    other = if_node(call(v, "respond_to?", [sym(method, l)], l), [ask], else_node([nil_node(l)], l), l)
    if_node(call(const(class, l), "===", [v], l), [v], else_node([other], l), l)
  end

  # the test, and what to say when it's false (only where one pattern is all there is)
  defp said(test, _, _, {_, nil}), do: test
  defp said(test, message, _, {l, e}), do: node("or_node", l, %{"left" => test, "right" => parens([write(e, message.(), l), bool(false, l)], l)})

  defp failed(t, nil, l), do: call(nil, "raise", [const("NoMatchingPatternError", l), inspected(t, l)], l)

  # (a key that's missing is said as `[:key, the hash]`)
  defp failed(t, e, l) do
    said = lvar(e, l)
    key = at(said, int(0, l), l)
    given = node("keyword_hash_node", l, %{"elements" => for({k, v} <- [{"matchee", at(said, int(1, l), l)}, {"key", key}], do: node("assoc_node", l, %{"key" => sym(k, l), "value" => v}))})
    text = join([inspected(t, l), str(": key not found: ", l), inspected(key, l)], l)
    missing = call(nil, "raise", [call(const("NoMatchingPatternKeyError", l), "new", [text, given], l)], l)
    other = call(nil, "raise", [const("NoMatchingPatternError", l), join([inspected(t, l), str(": ", l), said], l)], l)
    if_node(call(const("Array", l), "===", [said], l), [missing], else_node([other], l), l)
  end

  # ---------------------------------------------------------------------
  # a value that's read more than once: in a variable, unless it is one already
  defp with_value(%{"type" => "local_variable_read_node"} = v, _, fun), do: fun.(v)

  defp with_value(v, l, fun) do
    {t, set} = once(v, l)
    parens(set ++ [fun.(t)], l)
  end

  defp once(v, l) do
    t = fresh("v", l)
    {lvar(t, l), [write(t, v, l)]}
  end

  defp fresh(kind, l), do: "__in_#{kind}#{RuBEAM.Fresh.id(l)}"
  defp set(name, v, l), do: parens([write(name, v, l), bool(true, l)], l)
  defp both(a, b, l), do: node("and_node", l, %{"left" => a, "right" => b})
  defp all(tests, l), do: Enum.reduce(tests, &both(&2, &1, l))
  defp at(d, i, l), do: call(d, "[]", [i], l)
  defp inspected(v, l), do: call(v, "inspect", [], l)
  defp join(parts, l), do: Enum.reduce(parts, &call(&2, "+", [&1], l))

  defp node(type, l, fields), do: Map.merge(fields, %{"type" => type, "line" => l})
  defp stmts(list, l), do: node("statements_node", l, %{"body" => list})
  defp parens(list, l), do: node("parentheses_node", l, %{"body" => stmts(list, l)})
  defp lvar(n, l), do: node("local_variable_read_node", l, %{"name" => n})
  defp write(n, v, l), do: node("local_variable_write_node", l, %{"name" => n, "value" => v})
  # (at the top: a module may have a Hash of its own)
  defp const(n, l), do: node("constant_path_node", l, %{"parent" => nil, "name" => n})
  defp int(n, l), do: node("integer_node", l, %{"value" => n})
  defp str(s, l), do: node("string_node", l, %{"unescaped" => s})
  defp sym(s, l), do: node("symbol_node", l, %{"unescaped" => s})
  defp bool(b, l), do: node("#{b}_node", l, %{})
  defp nil_node(l), do: node("nil_node", l, %{})
  defp range(from, l), do: node("range_node", l, %{"left" => from, "right" => nil, "exclude_end" => false})
  defp else_node(body, l), do: node("else_node", l, %{"statements" => stmts(body, l)})
  defp if_node(c, body, els, l), do: node("if_node", l, %{"predicate" => c, "statements" => stmts(body, l), "subsequent" => els})

  defp call(recv, name, args, l) do
    args = if args == [], do: nil, else: node("arguments_node", l, %{"arguments" => args})
    node("call_node", l, %{"receiver" => recv, "name" => name, "arguments" => args, "block" => nil, "safe_navigation" => false})
  end
end
