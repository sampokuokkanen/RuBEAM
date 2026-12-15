defmodule Corundum.Native.XPath do
  @moduledoc """
  XPath 1.0 for the Nokogiri shim, evaluated directly on the document tree of
  Corundum.Native.XML (no xmerl).

  Supported: absolute and relative location paths, `//`, `.`, `..`, `@attr`,
  all axes except `namespace`, node tests (`name`, `*`, `prefix:*`, `text()`,
  `node()`, `comment()`), predicates (positional, nested, boolean), unions,
  `or and = != < <= > >= + - * div mod`, unary minus, and the core function
  library (node-set, string, boolean and number functions).

  Values: node-sets are lists of node ids in document order, where attribute
  nodes are `{:attr, element_id, name}`; numbers are floats, plus `:nan`,
  `:inf` and `:neg_inf` (BEAM floats have no non-finite values);
  strings are binaries; booleans are booleans.
  """
  alias Corundum.Native.XML

  @doc "Evaluate `expr` with `id` as the context node."
  def eval(h, id, expr, ns \\ %{}) do
    ast = parse(expr)
    # namespace bindings and the document's element -> namespace index live in
    # the process for the evaluation (name tests read them)
    prev = Process.put({__MODULE__, :ns}, {ns, XML.ns_index(h)})
    prev_expr = Process.put({__MODULE__, :expr}, expr)

    try do
      value(ast, h, %{node: id, pos: 1, size: 1})
    after
      Process.put({__MODULE__, :ns}, prev)
      Process.put({__MODULE__, :expr}, prev_expr)
    end
  end

  # libxml2 reports errors with the whole expression
  defp current_expr, do: Process.get({__MODULE__, :expr})

  defp ns_ctx, do: Process.get({__MODULE__, :ns}) || {%{}, nil}

  # --- parsing -------------------------------------------------------------------

  def parse(src) do
    case Process.get({__MODULE__, src}) do
      nil ->
        toks = tokenize(src)

        ast =
          case expr(toks) do
            {ast, []} -> ast
            {_, [t | _]} -> error(src, "unexpected #{inspect(t)}")
          end

        Process.put({__MODULE__, src}, ast)
        ast

      ast ->
        ast
    end
  rescue
    e in [MatchError, FunctionClauseError, CaseClauseError] -> error(src, Exception.message(e))
  end

  defp error(src, msg), do: Corundum.RubyError.raise!("Nokogiri::XML::XPath::SyntaxError", "Invalid expression: #{src} (#{msg})")

  # tokens: {:num, f} {:str, s} {:name, s} {:op, s} {:axis, s} {:func, s} {:var, s}
  defp tokenize(src), do: tok(src, []) |> Enum.reverse()

  defp tok("", acc), do: acc
  defp tok(<<c, rest::binary>>, acc) when c in [?\s, ?\t, ?\n, ?\r], do: tok(rest, acc)
  defp tok("//" <> rest, acc), do: tok(rest, [{:op, "//"} | acc])
  defp tok("::" <> rest, acc), do: tok(rest, [{:op, "::"} | acc])
  defp tok(".." <> rest, acc), do: tok(rest, [{:op, ".."} | acc])
  defp tok("!=" <> rest, acc), do: tok(rest, [{:op, "!="} | acc])
  defp tok("<=" <> rest, acc), do: tok(rest, [{:op, "<="} | acc])
  defp tok(">=" <> rest, acc), do: tok(rest, [{:op, ">="} | acc])

  defp tok(<<c, rest::binary>>, acc) when c in ~c"/()[]@,|=<>+-$" do
    tok(rest, [{:op, <<c>>} | acc])
  end

  defp tok("*" <> rest, acc), do: tok(rest, [if(operator_context?(acc), do: {:op, "*"}, else: {:name, "*"}) | acc])

  defp tok(<<q, rest::binary>>, acc) when q in [?", ?'] do
    [s, rest] = String.split(rest, <<q>>, parts: 2)
    tok(rest, [{:str, s} | acc])
  end

  defp tok(<<c, _::binary>> = src, acc) when c in ?0..?9 or c == ?. do
    case Regex.run(~r/^(\d+(\.\d*)?|\.\d+)/, src) do
      [n | _] ->
        f = if String.starts_with?(n, "."), do: "0" <> n, else: n
        f = if String.ends_with?(f, "."), do: f <> "0", else: f
        {v, ""} = Float.parse(f)
        tok(binary_part(src, byte_size(n), byte_size(src) - byte_size(n)), [{:num, v} | acc])

      nil ->
        tok(binary_part(src, 1, byte_size(src) - 1), [{:op, "."} | acc])
    end
  end

  defp tok(src, acc) do
    [name | _] = Regex.run(~r/^[a-zA-Z_][\w.\-]*(:([a-zA-Z_][\w.\-]*|\*))?/u, src)
    rest = binary_part(src, byte_size(name), byte_size(src) - byte_size(name))
    next = String.trim_leading(rest)

    t =
      cond do
        name in ~w(and or div mod) and operator_context?(acc) -> {:op, name}
        String.starts_with?(next, "::") -> {:axis, name}
        String.starts_with?(next, "(") and name in ~w(node text comment processing-instruction) -> {:type, name}
        String.starts_with?(next, "(") -> {:func, name}
        match?([{:op, "$"} | _], acc) -> {:var, name}
        true -> {:name, name}
      end

    tok(rest, [t | acc])
  end

  # XPath 1.0 §3.7: `*` and operator names are operators when the previous token
  # can end an expression
  defp operator_context?([]), do: false
  defp operator_context?([{:op, o} | _]) when o in [")", "]", ".", ".."], do: true
  defp operator_context?([{:op, _} | _]), do: false
  defp operator_context?([{:axis, _} | _]), do: false
  defp operator_context?([{:func, _} | _]), do: false
  defp operator_context?([{:type, _} | _]), do: false
  defp operator_context?(_), do: true

  # precedence climbing over binary operators
  @levels [["or"], ["and"], ["=", "!="], ["<", "<=", ">", ">="], ["+", "-"], ["*", "div", "mod"]]

  defp expr(toks), do: binary(toks, @levels)

  defp binary(toks, []), do: unary(toks)

  defp binary(toks, [ops | lower]) do
    {left, rest} = binary(toks, lower)
    binary_more(left, rest, ops, lower)
  end

  defp binary_more(left, [{:op, o} | rest], ops, lower) do
    if o in ops do
      {right, rest} = binary(rest, lower)
      binary_more({:bin, o, left, right}, rest, ops, lower)
    else
      {left, [{:op, o} | rest]}
    end
  end

  defp binary_more(left, rest, _ops, _lower), do: {left, rest}

  defp unary([{:op, "-"} | rest]) do
    {e, rest} = unary(rest)
    {{:neg, e}, rest}
  end

  defp unary(toks), do: union(toks)

  defp union(toks) do
    {left, rest} = path_expr(toks)
    union_more(left, rest)
  end

  defp union_more(left, [{:op, "|"} | rest]) do
    {right, rest} = path_expr(rest)
    union_more({:union, left, right}, rest)
  end

  defp union_more(left, rest), do: {left, rest}

  # PathExpr: a location path, or a filter expression optionally followed by steps
  defp path_expr([{:op, "/"} | rest]) do
    if step_start?(rest) do
      {steps, rest} = steps(rest, [])
      {{:path, :root, steps}, rest}
    else
      {{:path, :root, []}, rest}
    end
  end

  defp path_expr([{:op, "//"} | rest]) do
    {steps, rest} = steps(rest, [])
    {{:path, :root, [descendant_or_self() | steps]}, rest}
  end

  defp path_expr(toks) do
    if primary_start?(toks) do
      {prim, rest} = primary(toks)
      {preds, rest} = predicates(rest, [])
      filter = if preds == [], do: prim, else: {:filter, prim, preds}

      case rest do
        [{:op, "/"} | rest] ->
          {steps, rest} = steps(rest, [])
          {{:path, filter, steps}, rest}

        [{:op, "//"} | rest] ->
          {steps, rest} = steps(rest, [])
          {{:path, filter, [descendant_or_self() | steps]}, rest}

        _ ->
          {filter, rest}
      end
    else
      {steps, rest} = steps(toks, [])
      {{:path, :context, steps}, rest}
    end
  end

  defp descendant_or_self, do: {:step, "descendant-or-self", {:type, "node"}, []}

  defp primary_start?([{:op, o} | _]) when o in ["(", "$"], do: true
  defp primary_start?([{t, _} | _]) when t in [:str, :num, :func], do: true
  defp primary_start?(_), do: false

  defp step_start?([{:op, o} | _]) when o in [".", "..", "@"], do: true
  defp step_start?([{t, _} | _]) when t in [:name, :axis, :type], do: true
  defp step_start?(_), do: false

  defp primary([{:str, s} | rest]), do: {{:lit, s}, rest}
  defp primary([{:num, n} | rest]), do: {{:lit, n}, rest}
  defp primary([{:op, "$"}, {:var, v} | _]), do: error("$" <> v, "variables are not supported")

  defp primary([{:op, "("} | rest]) do
    {e, [{:op, ")"} | rest]} = expr(rest)
    {e, rest}
  end

  defp primary([{:func, f}, {:op, "("} | rest]) do
    {args, rest} = args(rest, [])
    {{:call, f, args}, rest}
  end

  defp args([{:op, ")"} | rest], []), do: {[], rest}

  defp args(toks, acc) do
    {e, rest} = expr(toks)

    case rest do
      [{:op, ","} | rest] -> args(rest, [e | acc])
      [{:op, ")"} | rest] -> {Enum.reverse([e | acc]), rest}
    end
  end

  defp steps(toks, acc) do
    {step, rest} = step(toks)
    acc = [step | acc]

    case rest do
      [{:op, "/"} | rest] -> steps(rest, acc)
      [{:op, "//"} | rest] -> steps(rest, [descendant_or_self() | acc])
      _ -> {Enum.reverse(acc), rest}
    end
  end

  defp step([{:op, "."} | rest]), do: {{:step, "self", {:type, "node"}, []}, rest}
  defp step([{:op, ".."} | rest]), do: {{:step, "parent", {:type, "node"}, []}, rest}

  defp step(toks) do
    {axis, toks} =
      case toks do
        [{:op, "@"} | rest] -> {"attribute", rest}
        [{:axis, a}, {:op, "::"} | rest] -> {a, rest}
        _ -> {"child", toks}
      end

    {test, rest} =
      case toks do
        [{:type, t}, {:op, "("} | rest] ->
          rest = if t == "processing-instruction", do: skip_literal(rest), else: rest
          [{:op, ")"} | rest] = rest
          {{:type, t}, rest}

        [{:name, n} | rest] ->
          {{:name, n}, rest}
      end

    {preds, rest} = predicates(rest, [])
    {{:step, axis, test, preds}, rest}
  end

  defp skip_literal([{:str, _} | rest]), do: rest
  defp skip_literal(rest), do: rest

  defp predicates([{:op, "["} | rest], acc) do
    {e, [{:op, "]"} | rest]} = expr(rest)
    predicates(rest, [e | acc])
  end

  defp predicates(rest, acc), do: {Enum.reverse(acc), rest}

  # --- evaluation -----------------------------------------------------------------

  defp value({:lit, v}, _h, _c), do: v
  defp value({:neg, e}, h, c), do: arith(:neg, number(value(e, h, c), h), 0.0)
  defp value({:union, a, b}, h, c), do: doc_order(nodeset(value(a, h, c)) ++ nodeset(value(b, h, c)), h)

  defp value({:filter, prim, preds}, h, c), do: filter(nodeset(value(prim, h, c)), preds, h)

  defp value({:path, start, steps}, h, c) do
    initial =
      case start do
        :root -> [0]
        :context -> [c.node]
        e -> nodeset(value(e, h, c))
      end

    Enum.reduce(steps, initial, fn step, nodes -> step(step, nodes, h) end)
  end

  defp value({:bin, "or", a, b}, h, c), do: bool(value(a, h, c)) or bool(value(b, h, c))
  defp value({:bin, "and", a, b}, h, c), do: bool(value(a, h, c)) and bool(value(b, h, c))

  defp value({:bin, op, a, b}, h, c) when op in ["=", "!=", "<", "<=", ">", ">="],
    do: compare(op, value(a, h, c), value(b, h, c), h)

  defp value({:bin, op, a, b}, h, c), do: arith(op, number(value(a, h, c), h), number(value(b, h, c), h))

  defp value({:call, f, args}, h, c), do: call(f, args, h, c)

  defp nodeset(l) when is_list(l), do: l
  defp nodeset(v), do: Corundum.RubyError.raise!("Nokogiri::XML::XPath::SyntaxError", "expected a node-set, got #{inspect(v)}")

  # one location step from every context node, then document order
  defp step({:step, axis, test, preds}, nodes, h) do
    nodes
    |> Enum.flat_map(fn n ->
      cands = axis(axis, n, h) |> Enum.filter(&test?(test, axis, &1, h))
      apply_preds(cands, preds, h)
    end)
    |> doc_order(h)
  end

  # predicates see positions in axis order (reverse axes count backwards)
  defp apply_preds(nodes, [], _h), do: nodes

  defp apply_preds(nodes, [p | rest], h) do
    size = length(nodes)

    nodes
    |> Enum.with_index(1)
    |> Enum.filter(fn {n, i} -> pred?(value(p, h, %{node: n, pos: i, size: size}), i) end)
    |> Enum.map(&elem(&1, 0))
    |> apply_preds(rest, h)
  end

  defp filter(nodes, preds, h), do: apply_preds(nodes, preds, h)

  defp pred?(v, i) when is_float(v), do: v == i
  defp pred?(v, _), do: bool(v)

  # --- axes (each in axis order) ---

  defp axis("child", {:attr, _, _}, _h), do: []
  defp axis("child", n, h), do: XML.children(h, n)
  defp axis("descendant", {:attr, _, _}, _h), do: []
  defp axis("descendant", n, h), do: XML.descendants(h, n)
  defp axis("descendant-or-self", {:attr, _, _} = a, _h), do: [a]
  defp axis("descendant-or-self", n, h), do: [n | XML.descendants(h, n)]
  defp axis("self", n, _h), do: [n]
  defp axis("parent", {:attr, el, _}, _h), do: [el]
  defp axis("parent", n, h), do: List.wrap(XML.parent(h, n))
  defp axis("ancestor", {:attr, el, _}, h), do: [el | XML.ancestors(h, el)]
  defp axis("ancestor", n, h), do: XML.ancestors(h, n)
  defp axis("ancestor-or-self", {:attr, el, _} = a, h), do: [a, el | XML.ancestors(h, el)]
  defp axis("ancestor-or-self", n, h), do: [n | XML.ancestors(h, n)]
  defp axis("attribute", {:attr, _, _}, _h), do: []

  defp axis("attribute", n, h) do
    if XML.kind(h, n) == {:sym, "element"},
      do: for({k, _} <- elem(XML.attrs(h, n), 1), do: {:attr, n, k}),
      else: []
  end

  defp axis("following-sibling", {:attr, _, _}, _h), do: []
  defp axis("following-sibling", n, h), do: XML.siblings(h, n) |> Enum.drop_while(&(&1 != n)) |> Enum.drop(1)
  defp axis("preceding-sibling", {:attr, _, _}, _h), do: []
  defp axis("preceding-sibling", n, h), do: XML.siblings(h, n) |> Enum.take_while(&(&1 != n)) |> Enum.reverse()

  defp axis("following", {:attr, el, _}, h), do: axis("following", el, h) ++ XML.descendants(h, el)
  defp axis("following", n, h) do
    skip = MapSet.new(XML.descendants(h, n))

    case XML.rank(h) do
      nil -> for i <- (n + 1)..(XML.size(h) - 1)//1, not MapSet.member?(skip, i), do: i
      _ -> h |> XML.preorder() |> Enum.drop_while(&(&1 != n)) |> Enum.drop(1) |> Enum.reject(&MapSet.member?(skip, &1))
    end
  end

  defp axis("preceding", {:attr, el, _}, h), do: axis("preceding", el, h)
  defp axis("preceding", n, h) do
    skip = MapSet.new([0 | XML.ancestors(h, n)])

    case XML.rank(h) do
      nil -> for i <- (n - 1)..1//-1, not MapSet.member?(skip, i), do: i
      _ -> h |> XML.preorder() |> Enum.take_while(&(&1 != n)) |> Enum.reverse() |> Enum.reject(&MapSet.member?(skip, &1))
    end
  end

  defp axis("namespace", _n, _h), do: []
  defp axis(a, _n, _h), do: Corundum.RubyError.raise!("Nokogiri::XML::XPath::SyntaxError", "unknown axis #{a}")

  # --- node tests ---

  defp test?({:type, "node"}, _axis, _n, _h), do: true
  defp test?({:type, t}, _axis, {:attr, _, _}, _h), do: t == "node"
  defp test?({:type, "text"}, _axis, n, h), do: XML.kind(h, n) == {:sym, "text"}
  defp test?({:type, "comment"}, _axis, n, h), do: XML.kind(h, n) == {:sym, "comment"}
  defp test?({:type, _}, _axis, _n, _h), do: false

  defp test?({:name, want}, "attribute", {:attr, el, name}, _h) do
    case ns_ctx() do
      {_, nil} ->
        name_match?(want, name)

      {binds, _idx} ->
        # namespace declarations aren't attributes
        not (name == "xmlns" or String.starts_with?(name, "xmlns:")) and
          ns_name_match?(want, name, fn p -> attr_ns(el, p) end, binds)
    end
  end

  defp test?({:name, _}, _axis, {:attr, _, _}, _h), do: false

  defp test?({:name, want}, _axis, n, h) do
    XML.kind(h, n) == {:sym, "element"} and
      case ns_ctx() do
        {_, nil} -> name_match?(want, XML.name(h, n))
        {binds, idx} -> ns_name_match?(want, XML.name(h, n), fn _ -> Map.get(idx, n) end, binds)
      end
  end

  # an attribute's prefix resolves in its element's scope; unprefixed attributes have no namespace
  defp attr_ns(_el, nil), do: nil

  defp attr_ns(el, p) do
    {_, idx} = ns_ctx()
    idx |> Map.get({:scope, el}, %{}) |> Map.get(p)
  end

  # In a document with namespaces, a name test is (namespace, local name): `p:x`
  # needs p's binding, an unprefixed `x` means no namespace (XPath 1.0 §2.3).
  defp ns_name_match?("*", _name, _ns_of, _binds), do: true

  defp ns_name_match?(want, name, ns_of, binds) do
    {wp, wl} = XML.split_qname(want)
    {np, nl} = XML.split_qname(name)

    want_ns =
      case wp do
        nil -> nil
        p -> Map.get(binds, p) || Corundum.RubyError.raise!("Nokogiri::XML::XPath::SyntaxError", "ERROR: Undefined namespace prefix: #{current_expr()}")
      end

    ns_of.(np) == want_ns and (wl == "*" or wl == nl)
  end

  defp name_match?("*", _), do: true

  defp name_match?(want, name) do
    if String.ends_with?(want, ":*"),
      do: String.starts_with?(name, String.trim_trailing(want, "*")),
      else: want == name
  end

  # --- conversions (XPath 1.0 §4) ---

  def string(v, h) when is_list(v), do: (case doc_order(v, h), do: ([] -> ""; [n | _] -> node_string(n, h)))
  def string(v, _h) when is_binary(v), do: v
  def string(true, _h), do: "true"
  def string(false, _h), do: "false"
  def string(:nan, _h), do: "NaN"
  def string(:inf, _h), do: "Infinity"
  def string(:neg_inf, _h), do: "-Infinity"
  def string(v, _h) when is_float(v) and v == trunc(v) and abs(v) < 1.0e15, do: Integer.to_string(trunc(v))
  def string(v, _h) when is_float(v), do: Float.to_string(v)

  defp node_string({:attr, el, name}, h), do: XML.attr(h, el, name)
  defp node_string(n, h), do: XML.text(h, n)

  def number(v, _h) when is_float(v), do: v
  def number(x, _h) when x in [:nan, :inf, :neg_inf], do: x
  def number(true, _h), do: 1.0
  def number(false, _h), do: 0.0
  def number(v, h) when is_list(v), do: number(string(v, h), h)

  def number(s, _h) when is_binary(s) do
    t = String.trim(s)

    case t == "Infinity" or t == "-Infinity" or Float.parse(if(String.starts_with?(t, "."), do: "0" <> t, else: t)) do
      true -> if(t == "Infinity", do: :inf, else: :neg_inf)
      {f, ""} -> f
      _ ->
        case Integer.parse(t) do
          {i, ""} -> i * 1.0
          _ -> :nan
        end
    end
  end

  def bool(v) when is_list(v), do: v != []
  def bool(v) when is_binary(v), do: v != ""
  def bool(v) when is_boolean(v), do: v
  def bool(:nan), do: false
  def bool(x) when x in [:inf, :neg_inf], do: true
  def bool(v) when is_float(v), do: v != 0.0

  # IEEE 754 arithmetic, with non-finite values as atoms
  defp arith(_, :nan, _), do: :nan
  defp arith(_, _, :nan), do: :nan
  defp arith(:neg, :inf, _), do: :neg_inf
  defp arith(:neg, :neg_inf, _), do: :inf
  defp arith(:neg, a, _), do: -a
  defp arith("-", a, b), do: arith("+", a, arith(:neg, b, 0.0))
  defp arith("+", :inf, :neg_inf), do: :nan
  defp arith("+", :neg_inf, :inf), do: :nan
  defp arith("+", a, _) when a in [:inf, :neg_inf], do: a
  defp arith("+", _, b) when b in [:inf, :neg_inf], do: b
  defp arith("+", a, b), do: a + b

  defp arith("*", a, b) when a in [:inf, :neg_inf] or b in [:inf, :neg_inf] do
    case sign(a) * sign(b) do
      0 -> :nan
      1 -> :inf
      -1 -> :neg_inf
    end
  end

  defp arith("*", a, b), do: a * b

  defp arith("div", a, b) when a in [:inf, :neg_inf] and b in [:inf, :neg_inf], do: :nan
  defp arith("div", a, b) when a in [:inf, :neg_inf], do: arith("*", a, sign(b) * 1.0)
  defp arith("div", _a, b) when b in [:inf, :neg_inf], do: 0.0
  defp arith("div", a, b) when b == 0, do: (case sign(a), do: (0 -> :nan; 1 -> :inf; -1 -> :neg_inf))
  defp arith("div", a, b), do: a / b

  defp arith("mod", a, _b) when a in [:inf, :neg_inf], do: :nan
  defp arith("mod", a, b) when b in [:inf, :neg_inf], do: a
  defp arith("mod", _a, b) when b == 0, do: :nan
  defp arith("mod", a, b), do: a - b * trunc(a / b)

  defp sign(:inf), do: 1
  defp sign(:neg_inf), do: -1
  defp sign(x) when x > 0, do: 1
  defp sign(x) when x < 0, do: -1
  defp sign(_), do: 0

  # total order key for finite and infinite numbers
  defp rank(:neg_inf), do: {-1, 0}
  defp rank(:inf), do: {1, 0}
  defp rank(x), do: {0, x}

  # comparisons with node-sets are existential (§3.4)
  defp compare(op, a, b, h) when is_list(a) and is_list(b) do
    bs = Enum.map(b, &node_string(&1, h))
    Enum.any?(a, fn x -> sx = node_string(x, h); Enum.any?(bs, &cmp(op, sx, &1, h)) end)
  end

  defp compare(op, a, b, h) when is_list(a) and is_boolean(b), do: cmp(op, bool(a), b, h)
  defp compare(op, a, b, h) when is_boolean(a) and is_list(b), do: cmp(op, a, bool(b), h)
  defp compare(op, a, b, h) when is_list(a), do: Enum.any?(a, &cmp(op, node_value(&1, b, h), b, h))
  defp compare(op, a, b, h) when is_list(b), do: Enum.any?(b, &cmp(op, a, node_value(&1, a, h), h))
  defp compare(op, a, b, h), do: cmp(op, a, b, h)

  # a node compared with a number compares as a number, else as a string
  defp node_value(n, other, h) when is_float(other) or other in [:nan, :inf, :neg_inf], do: number(node_string(n, h), h)
  defp node_value(n, _other, h), do: node_string(n, h)

  defp cmp(op, a, b, h) when op in ["=", "!="] do
    eq =
      cond do
        is_boolean(a) or is_boolean(b) -> bool(a) == bool(b)
        num?(a) or num?(b) -> (x = number(a, h)) != :nan and rank_eq(x, number(b, h))
        true -> a == b
      end

    if op == "=", do: eq, else: not eq
  end

  defp cmp(op, a, b, h) do
    case {number(a, h), number(b, h)} do
      {:nan, _} -> false
      {_, :nan} -> false
      {x, y} ->
        {x, y} = {rank(x), rank(y)}

        case op do
          "<" -> x < y
          "<=" -> x <= y
          ">" -> x > y
          ">=" -> x >= y
        end
    end
  end

  defp num?(v), do: is_float(v) or v in [:nan, :inf, :neg_inf]

  defp rank_eq(_x, :nan), do: false
  defp rank_eq(x, y), do: rank(x) == rank(y)

  # --- functions (§4) ---

  defp call(f, args, h, c) do
    v = fn i -> value(Enum.at(args, i), h, c) end
    s = fn i -> if length(args) > i, do: string(v.(i), h), else: string([c.node], h) end

    case {f, length(args)} do
      {"last", 0} -> c.size * 1.0
      {"position", 0} -> c.pos * 1.0
      {"count", 1} -> length(nodeset(v.(0))) * 1.0
      {"name", _} -> node_name(args, v, c, h)
      {"local-name", _} -> node_name(args, v, c, h) |> String.split(":") |> List.last()
      {"namespace-uri", _} -> namespace_uri(args, v, c, h)
      {"string", _} -> s.(0)
      {"concat", n} when n >= 2 -> Enum.map_join(0..(n - 1), &string(v.(&1), h))
      {"starts-with", 2} -> String.starts_with?(s.(0), s.(1))
      {"ends-with", 2} -> String.ends_with?(s.(0), s.(1))
      {"contains", 2} -> String.contains?(s.(0), s.(1))
      {"substring-before", 2} -> (case String.split(s.(0), s.(1), parts: 2), do: ([a, _] -> a; _ -> ""))
      {"substring-after", 2} -> (case String.split(s.(0), s.(1), parts: 2), do: ([_, b] -> b; _ -> ""))
      {"substring", n} when n in [2, 3] -> substring(s.(0), number(v.(1), h), if(n == 3, do: number(v.(2), h)))
      {"string-length", _} -> String.length(s.(0)) * 1.0
      {"normalize-space", _} -> s.(0) |> String.split([" ", "\t", "\n", "\r"], trim: true) |> Enum.join(" ")
      {"translate", 3} -> translate(s.(0), s.(1), s.(2))
      {"boolean", 1} -> bool(v.(0))
      {"not", 1} -> not bool(v.(0))
      {"true", 0} -> true
      {"false", 0} -> false
      {"number", _} -> if args == [], do: number(s.(0), h), else: number(v.(0), h)
      {"sum", 1} -> Enum.reduce(nodeset(v.(0)), 0.0, fn n, acc -> arith("+", acc, number(node_string(n, h), h)) end)
      {"floor", 1} -> num_op(number(v.(0), h), &Float.floor/1)
      {"ceiling", 1} -> num_op(number(v.(0), h), &Float.ceil/1)
      {"round", 1} -> num_op(number(v.(0), h), &Float.floor(&1 + 0.5))
      {"lang", 1} -> false
      _ -> Corundum.RubyError.raise!("Nokogiri::XML::XPath::SyntaxError", "unknown function #{f}/#{length(args)}")
    end
  end

  defp num_op(x, _) when x in [:nan, :inf, :neg_inf], do: x
  defp num_op(x, f), do: f.(x)

  defp node_name([], _v, c, h), do: name_of(c.node, h)
  defp node_name(_, v, _c, h), do: (case doc_order(nodeset(v.(0)), h), do: ([] -> ""; [n | _] -> name_of(n, h)))

  defp namespace_uri(args, v, c, h) do
    n = if args == [], do: c.node, else: (case doc_order(nodeset(v.(0)), h), do: ([] -> nil; [x | _] -> x))
    {_, idx} = ns_ctx()

    case n do
      nil -> ""
      _ when idx == nil -> ""
      {:attr, el, name} -> attr_ns(el, elem(XML.split_qname(name), 0)) || ""
      n -> Map.get(idx, n) || ""
    end
  end

  defp name_of({:attr, _, name}, _h), do: name
  defp name_of(n, h), do: if(XML.kind(h, n) == {:sym, "element"}, do: XML.name(h, n), else: "")

  # XPath substring: 1-based, rounded positions
  defp substring(_s, :nan, _), do: ""
  defp substring(_s, _start, :nan), do: ""
  # -Infinity + Infinity is NaN: nothing selected
  defp substring(_s, :neg_inf, :inf), do: ""
  defp substring(_s, start, _) when start in [:inf, :neg_inf], do: ""
  defp substring(s, start, :inf), do: substring(s, start, nil)
  defp substring(_s, _start, :neg_inf), do: ""

  defp substring(s, start, len) do
    first = Float.round(start)
    last = if len == nil, do: :infinity, else: first + Float.round(len)

    s
    |> String.graphemes()
    |> Enum.with_index(1)
    |> Enum.filter(fn {_, i} -> i >= first and (last == :infinity or i < last) end)
    |> Enum.map_join(&elem(&1, 0))
  end

  defp translate(s, from, to) do
    from = String.graphemes(from)
    to = String.graphemes(to)
    map = from |> Enum.with_index() |> Enum.reverse() |> Map.new(fn {ch, i} -> {ch, Enum.at(to, i, :drop)} end)
    s |> String.graphemes() |> Enum.map_join(fn ch -> case Map.get(map, ch, ch), do: (:drop -> ""; x -> x) end)
  end

  # --- document order: element ids are preorder; attributes follow their element ---

  # ids are in document order until nodes are inserted; then XML.rank/1 has it
  # (nodes outside the tree, e.g. in a fragment, sort after it by id)
  def doc_order(nodes, h) do
    pos =
      case XML.rank(h) do
        nil -> fn n -> {0, n} end
        r -> fn n -> case r, do: (%{^n => i} -> {0, i}; _ -> {1, n}) end
      end

    nodes
    |> Enum.uniq()
    |> Enum.sort_by(fn
      {:attr, el, name} -> {pos.(el), 1, name}
      n -> {pos.(n), 0, ""}
    end)
  end
end
