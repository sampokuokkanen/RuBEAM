defmodule RuBEAM.Parser do
  @moduledoc """
  Hand-written recursive-descent / Pratt parser for Ruby syntax.

  Emits the same node shapes as Prism (`%{"type" => "call_node", "line" => 1, ...}`)
  so Prism can serve as a test oracle (see test/parser_oracle_test.exs).

  It deliberately parses Ruby constructs RuBEAM doesn't support at runtime
  (globals, class variables, modules, ...) so the interpreter can explain *why*
  instead of failing with a syntax error — the point is easy conversion from Ruby.
  """
  alias RuBEAM.{Lexer, Patterns}

  defmodule SyntaxError do
    defexception [:message]
  end

  defmodule PError do
    defexception [:message, :line]
  end

  def parse_file!(path, label \\ nil), do: parse!(RuBEAM.Cache.read_source!(path), label || path)

  # opts, for a file that's part of a bigger program (see RuBEAM.Loader):
  #   offset: added to every line number (but those in error messages)
  #   signatures: false ignores `#:` comments
  def parse_string!(src, label \\ "-e"), do: parse!(src, label)

  def parse!(src, label \\ "-e", opts \\ []) do
    off = opts[:offset] || 0

    try do
      sigs = if opts[:signatures] == false, do: %{}, else: Map.new(signatures(src), fn {l, s} -> {l + off, s} end)
      st = %{toks: Lexer.tokenize(src, 1 + off), scopes: [scope(:top)], no_do: false, label: label, sigs: sigs, offset: off}
      {stmts, st} = statements(st)
      unless match?({:eof, _, _, _}, peek(st)), do: fail(st, "unexpected #{describe(peek(st))}")
      stmts = RuBEAM.Frozen.mark(stmts, src)
      first = with([h | _] <- stmts, do: h["line"], else: (_ -> 1 + off))
      program = node("program_node", first, %{"statements" => statements_node(stmts, first)})
      own_strings(if String.contains?(src, "RUBY_ENGINE"), do: engine(program), else: program)
    rescue
      e in [Lexer.Error, PError] ->
        reraise SyntaxError, [message: "#{label}:#{e.line - off}: syntax error: #{e.message}"], __STACKTRACE__
    end
  end

  @doc """
  The same term, with strings of its own. The lexer's are slices of the source: each is a reference
  that the garbage collector goes through and counts as the whole file, wherever the term is copied.
  Compiling ActiveRecord::Base took 21 s with them, and 8 without.
  """
  def own_strings(term), do: term |> :erlang.term_to_binary() |> :erlang.binary_to_term()

  # `if RUBY_ENGINE == "rubeam"` around statements: the branch that counts, in
  # its place. What's said for one engine is often what an `if` can't hold here (a
  # class, a require), and the other's what couldn't be compiled.
  defp engine(l) when is_list(l) do
    Enum.flat_map(l, fn
      %{"type" => t} = n when t in ["if_node", "unless_node"] ->
        case engine_branch(n) do
          {:ok, stmts} -> engine(stmts)
          nil -> [engine(n)]
        end

      n ->
        [engine(n)]
    end)
  end

  defp engine(%{"type" => "statements_node", "body" => [_ | _] = b, "line" => l} = n) do
    case engine(b) do
      [] -> %{n | "body" => [node("nil_node", l, %{})]}
      b -> %{n | "body" => b}
    end
  end

  # (a list elsewhere, arguments say, is no place for statements)
  defp engine(%{} = n), do: Map.new(n, fn {k, v} -> {k, if(is_list(v), do: Enum.map(v, &if(is_map(&1), do: engine(&1), else: &1)), else: if(is_map(v), do: engine(v), else: v))} end)

  defp engine_branch(%{"predicate" => %{"type" => "call_node", "name" => op, "receiver" => %{"type" => "constant_read_node", "name" => "RUBY_ENGINE"},
                                        "arguments" => %{"arguments" => [%{"type" => "string_node", "unescaped" => name}]}}} = n) when op in ["==", "!="] do
    yes? = (name == RuBEAM.Values.engine()) == (op == "==")
    other = n["subsequent"] || n["else_clause"]
    {taken, left} = if yes? == (n["type"] == "if_node"), do: {n["statements"], other}, else: {other, n["statements"]}

    # (a variable set in the other branch is nil after it, so that `if` stays)
    if sets_local?(left), do: nil, else: {:ok, engine_stmts(taken)}
  end

  defp engine_branch(_), do: nil

  defp engine_stmts(nil), do: []
  defp engine_stmts(%{"type" => "statements_node", "body" => b}), do: b
  defp engine_stmts(%{"type" => "else_node", "statements" => s}), do: engine_stmts(s)
  defp engine_stmts(%{"type" => "if_node"} = elsif), do: [elsif]

  defp sets_local?(%{"type" => t}) when t in ["class_node", "module_node", "def_node", "singleton_class_node"], do: false
  defp sets_local?(%{"type" => "local_variable_" <> k}) when k != "read_node", do: true
  defp sets_local?(%{} = n), do: Enum.any?(n, fn {_, v} -> sets_local?(v) end)
  defp sets_local?(l) when is_list(l), do: Enum.any?(l, &sets_local?/1)
  defp sets_local?(_), do: false

  # `#: (Integer, Integer) -> Integer` comments (rbs-inline style) directly above a
  # def become its "signature". They're comments, so annotated code is still Ruby.
  defp signatures(src) do
    src
    |> String.split("\n")
    |> Enum.with_index(1)
    |> Enum.reduce({%{}, nil}, fn {text, n}, {sigs, pending} ->
      t = String.trim(text)

      cond do
        String.starts_with?(t, "#:") -> {sigs, String.trim(String.trim_leading(t, "#:"))}
        t == "" or String.starts_with?(t, "#") -> {sigs, pending}
        pending && Regex.match?(~r/^(private\s+)?def\s/, t) -> {Map.put(sigs, n, pending), nil}
        true -> {sigs, nil}
      end
    end)
    |> elem(0)
  end

  # ===================================================================
  # Token helpers
  # ===================================================================

  defp peek(%{toks: [t | _]}), do: t
  defp peek2(%{toks: [_, t | _]}), do: t
  defp peek2(_), do: {:eof, nil, 0, false}
  defp skip1(%{toks: [_ | rest]} = st), do: %{st | toks: rest}
  defp line(st), do: elem(peek(st), 2)
  defp is?(st, type, val), do: match?({^type, ^val, _, _}, peek(st))

  defp accept(st, type, val), do: if(is?(st, type, val), do: {true, skip1(st)}, else: {false, st})

  defp expect(st, type, val) do
    if is?(st, type, val), do: skip1(st), else: fail(st, "expected '#{val}' but found #{describe(peek(st))}")
  end

  defp skip_nl(st), do: if(match?({:nl, _, _, _}, peek(st)), do: skip_nl(skip1(st)), else: st)

  defp skip_then(st) do
    st = skip_nl(st)
    {_, st} = accept(st, :kw, "then")
    skip_nl(st)
  end

  defp fail(st, msg), do: raise(PError, message: msg, line: line(st))

  defp describe({:nl, _, _, _}), do: "end of line"
  defp describe({:eof, _, _, _}), do: "end of file"
  defp describe({:str, _, _, _}), do: "string literal"
  defp describe({_, v, _, _}) when is_binary(v), do: "'#{v}'"
  defp describe({t, _, _, _}), do: "#{t}"

  defp node(type, line, fields), do: Map.merge(fields, %{"type" => type, "line" => line})

  defp stmts([], _line), do: nil
  defp stmts([h | _] = list, _line), do: node("statements_node", h["line"], %{"body" => list})
  defp statements_node([], line), do: node("statements_node", line, %{"body" => []})
  defp statements_node(list, line), do: stmts(list, line)

  defp args_node(nil), do: nil
  defp args_node([]), do: nil
  defp args_node([h | _] = list), do: node("arguments_node", h["line"], %{"arguments" => list})

  defp call(recv, name, args, block, line, safe \\ false) do
    # (`Kernel.require "set"` is `require "set"`, which the loader looks for)
    recv = if name in ["require", "require_relative"] and match?(%{"type" => "constant_read_node", "name" => "Kernel"}, recv), do: nil, else: recv

    node("call_node", line, %{
      "receiver" => recv,
      "name" => name,
      "arguments" => args_node(args),
      "block" => block,
      "safe_navigation" => safe
    })
  end

  # Run `fun` with do-blocks allowed/forbidden; restores the flag on the state,
  # which is always the last element of the returned tuple.
  defp with_do(st, fun), do: with_no_do(st, false, fun)
  defp without_do(st, fun), do: with_no_do(st, true, fun)

  defp with_no_do(st, flag, fun) do
    old = st.no_do
    result = fun.(%{st | no_do: flag})
    last = tuple_size(result) - 1
    put_elem(result, last, %{elem(result, last) | no_do: old})
  end

  # ===================================================================
  # Scopes (local variable tracking decides `foo` = variable vs method call)
  # ===================================================================

  defp scope(kind), do: %{kind: kind, vars: MapSet.new(), explicit: false, it: false, numbered: 0}
  defp push_scope(st, kind), do: %{st | scopes: [scope(kind) | st.scopes]}
  defp pop_scope(%{scopes: [s | rest]} = st), do: {s, %{st | scopes: rest}}
  defp update_scope(%{scopes: [s | rest]} = st, f), do: %{st | scopes: [f.(s) | rest]}

  # `|_, _, payload|`: an underscore name may repeat, and reads as the first one
  defp unused_name("_" <> _ = n, acc) do
    taken = for %{"name" => m} <- acc.req ++ acc.post, do: m
    if n in taken, do: "__unused_#{length(taken)}", else: n
  end

  defp unused_name(n, _acc), do: n
  defp declare(st, name), do: update_scope(st, &%{&1 | vars: MapSet.put(&1.vars, name)})
  defp local?(st, name), do: lookup(st.scopes, name)

  defp lookup([], _), do: false
  defp lookup([s | rest], name), do: MapSet.member?(s.vars, name) or (s.kind == :block and lookup(rest, name))

  defp implicit_param_ok?(%{scopes: [%{kind: :block, explicit: false} | _]}), do: true
  defp implicit_param_ok?(_), do: false

  # ===================================================================
  # Statements
  # ===================================================================

  @terms [
    {:kw, "end"}, {:kw, "else"}, {:kw, "elsif"}, {:kw, "when"}, {:kw, "in"},
    {:kw, "rescue"}, {:kw, "ensure"}, {:op, "}"}, {:op, ")"}, {:eof, nil}
  ]

  defp term?(st) do
    {t, v, _, _} = peek(st)
    {t, if(t == :eof, do: nil, else: v)} in @terms
  end

  defp statements(st), do: stmt_loop(skip_nl(st), [])

  defp stmt_loop(st, acc) do
    st = skip_nl(st)

    if term?(st) do
      {Enum.reverse(acc), st}
    else
      {s, st} = stmt(st)

      cond do
        match?({:nl, _, _, _}, peek(st)) -> stmt_loop(st, [s | acc])
        term?(st) -> {Enum.reverse([s | acc]), st}
        true -> fail(st, "unexpected #{describe(peek(st))}")
      end
    end
  end

  defp stmt(st) do
    {e, st} = expr_stmt(st)
    modifiers(e, st)
  end

  defp modifiers(e, st) do
    case peek(st) do
      # (the condition may start on the next line: `x.show if` ⏎ `cond`, rake)
      {:kw, kw, _, _} when kw in ["if", "unless", "while", "until"] ->
        {c, st} = expr_stmt(skip_nl(skip1(st)))

        n =
          case kw do
            "if" -> node("if_node", e["line"], %{"predicate" => c, "statements" => stmts([e], 0), "subsequent" => nil})
            "unless" -> node("unless_node", e["line"], %{"predicate" => c, "statements" => stmts([e], 0), "else_clause" => nil})
            _ ->
              n = node(kw <> "_node", e["line"], %{"predicate" => c, "statements" => stmts([e], 0)})
              # `begin … end while x` runs once before x is looked at (RuBEAM.Desugar)
              if e["type"] == "begin_node", do: Map.put(n, "begin_modifier", true), else: n
          end

        modifiers(n, st)

      {:kw, "rescue", _, _} ->
        {r, st} = expr_stmt(skip_nl(skip1(st)))
        modifiers(node("rescue_modifier_node", e["line"], %{"expression" => e, "rescue_expression" => r}), st)

      _ ->
        {e, st}
    end
  end

  defp expr_stmt(st) do
    {left, st} = not_expr(st)
    {left, st} = matched(left, st)
    and_or(left, st)
  end

  # `x in pattern`, `x => pattern`
  defp matched(left, st) do
    case peek(st) do
      {:kw, "in", l, _} ->
        {p, st} = pattern_top(skip1(st))
        {Patterns.predicate(left, p, l), st}

      {:op, "=>", l, _} ->
        {p, st} = pattern_top(skip1(st))
        {Patterns.required(left, p, l), st}

      _ ->
        {left, st}
    end
  end

  defp and_or(left, st) do
    case peek(st) do
      {:kw, kw, _, _} when kw in ["and", "or"] ->
        {right, st} = not_expr(skip_nl(skip1(st)))
        {right, st} = matched(right, st)
        and_or(node("#{kw}_node", left["line"], %{"left" => left, "right" => right}), st)

      _ ->
        {left, st}
    end
  end

  defp not_expr(st) do
    case peek(st) do
      {:kw, "not", l, _} ->
        {e, st} = not_expr(skip1(st))
        {call(e, "!", nil, nil, l), st}

      _ ->
        cond do
          mlhs?(st.toks, 0) -> multi_assign(st)
          (toks = paren_mlhs(st.toks)) != nil -> multi_assign(%{st | toks: toks})
          setter_mlhs?(st.toks) -> setter_multi_assign(st)
          true -> st |> expr(0) |> more_values(st.toks)
        end
    end
  end

  # `a = 1, 2`, `x[i..j] = b, *c`: an array of the values
  defp more_values({e, st}, toks) do
    with true <- is?(st, :op, ","), {v, put} <- written(e) do
      {vals, st} = rhs_list(skip1(st), [])
      first = if splat_value?(toks, 0), do: v["elements"], else: [v]
      {put.(node("array_node", v["line"], %{"elements" => first ++ vals})), st}
    else
      _ -> {e, st}
    end
  end

  # `a = *b, 1`: is what follows the `=` a splat (and not `[*b]`)?
  defp splat_value?([{:op, "=", _, _}, {:op, "*", _, _} | _], 0), do: true
  defp splat_value?([{:op, "=", _, _} | _], 0), do: false
  defp splat_value?([{:op, o, _, _} | rest], d) when o in ["[", "(", "{"], do: splat_value?(rest, d + 1)
  defp splat_value?([{:op, o, _, _} | rest], d) when o in ["]", ")", "}"], do: splat_value?(rest, d - 1)
  defp splat_value?([_ | rest], d), do: splat_value?(rest, d)
  defp splat_value?([], _), do: false

  defp written(%{"type" => t, "value" => v} = n) when t in ~w(local_variable_write_node instance_variable_write_node global_variable_write_node
                                                              class_variable_write_node constant_write_node constant_path_write_node),
       do: {v, &%{n | "value" => &1}}

  defp written(%{"type" => "call_node", "name" => name, "arguments" => %{"arguments" => [_ | _] = args} = as} = n) when is_binary(name) do
    if name == "[]=" or Regex.match?(~r/\w=$/u, name),
      do: {List.last(args), &%{n | "arguments" => %{as | "arguments" => List.replace_at(args, -1, &1)}}}
  end

  defp written(_), do: nil

  # `opts[:weeks], partial = x.divmod(1)` / `self.a, b = ...`: an index or
  # attribute target first. Each such target gets a hidden local, assigned after.
  defp setter_mlhs?([{t, _, _, _}, {:op, o, _, _} | _] = toks) when t in [:ident, :ivar, :kw, :const] and o in ["[", ".", "&."],
    do: setter_after(tl(toks), 0) and assigns_later?(toks, 0)

  defp setter_mlhs?(_), do: false

  # a top-level `=` before the statement ends
  defp assigns_later?([{:op, "=", _, _} | _], 0), do: true
  defp assigns_later?([{:op, o, _, _} | rest], d) when o in ["[", "(", "{"], do: assigns_later?(rest, d + 1)
  defp assigns_later?([{:op, o, _, _} | rest], d) when o in ["]", ")", "}"], do: assigns_later?(rest, max(d - 1, 0))
  defp assigns_later?([{:nl, _, _, _} | _], 0), do: false
  defp assigns_later?([{:op, ";", _, _} | _], 0), do: false
  defp assigns_later?([{:kw, k, _, _} | _], 0) when k in ~w(do if unless while until and or then end), do: false
  defp assigns_later?([_ | rest], d), do: assigns_later?(rest, d)
  defp assigns_later?([], _), do: false

  defp setter_after([{:op, o, _, _} | rest], d) when o in ["[", "(", "{"], do: setter_after(rest, d + 1)
  defp setter_after([{:op, o, _, _} | rest], d) when o in ["]", ")", "}"] and d > 0, do: setter_after(rest, d - 1)
  defp setter_after([{:op, ",", _, _} | _], 0), do: true
  defp setter_after([{:op, o, _, _} | _], 0) when o in ["=", "+=", "-=", "||=", "&&="], do: false
  defp setter_after([{:nl, _, _, _} | _], 0), do: false
  defp setter_after([{:kw, k, _, _} | _], 0) when k in ~w(do if unless while until and or then), do: false
  defp setter_after([{:op, o, _, _} | rest], 0) when o in [".", "&.", "::"], do: setter_after(rest, 0)
  defp setter_after([{t, _, _, _}, {t2, _, _, _} | _], 0) when t in [:ident, :const] and t2 in [:ident, :const, :ivar, :int, :str], do: false
  defp setter_after([{t, _, _, _} | rest], 0) when t in [:ident, :const, :ivar], do: setter_after(rest, 0)
  defp setter_after([_ | rest], d) when d > 0, do: setter_after(rest, d)
  defp setter_after(_, _), do: false

  defp setter_multi_assign(st0) do
    l = line(st0)
    {first, st} = target_expr(st0)

    if is?(st, :op, ",") && setter_target(first) do
      {targets, rest, sets, st} = setter_targets(skip1(st), [], nil, [])
      {t0, set0, st} = hidden_target(st, first, l)
      st = skip_nl(expect(st, :op, "="))
      {vals, st} = rhs_list(st, [])

      value =
        case vals do
          [%{"type" => t} = v] when t != "splat_node" -> v
          [h | _] -> node("array_node", h["line"], %{"elements" => vals})
        end

      write = multi_write(l, [t0 | targets], rest, 1, value)
      {node("parentheses_node", l, %{"body" => node("statements_node", l, %{"body" => [write, set0 | sets]})}), st}
    else
      expr(st0, 0)
    end
  end

  defp setter_targets(st, acc, rest, sets) do
    {acc, rest, sets, st} =
      case st.toks do
        # `a, *, b = xs`: the unnamed rest goes to a hidden local
        [{:op, "*", l, _}, {:op, o, _, _} | _] when o in [",", "="] ->
          tmp = "__mlhs_#{RuBEAM.Fresh.id(l)}"
          t = node("local_variable_target_node", l, %{"name" => tmp})
          {acc, {node("splat_node", l, %{"expression" => t}), length(acc)}, sets, declare(skip1(st), tmp)}

        # `MAJOR, *OTHER = …` (rake/version.rb): a hidden local, then the constant
        [{:op, "*", l, _}, {:const, name, _, _}, {:op, o, _, _} | _] when o in [",", "="] ->
          tmp = "__mlhs_#{RuBEAM.Fresh.id(l)}"
          set = node("constant_write_node", l, %{"name" => name, "value" => lvar(tmp, l)})
          t = node("local_variable_target_node", l, %{"name" => tmp})
          {acc, {node("splat_node", l, %{"expression" => t}), length(acc)}, sets ++ [set], declare(skip1(skip1(st)), tmp)}

        [{:op, "*", l, _} | _] ->
          {t, st} = mlhs_target(skip1(st))
          {acc, {node("splat_node", l, %{"expression" => t}), length(acc)}, sets, st}

        [{:const, name, l, _}, {:op, o, _, _} | _] when o in [",", "="] ->
          tmp = "__mlhs_#{RuBEAM.Fresh.id(l)}"
          set = node("constant_write_node", l, %{"name" => name, "value" => lvar(tmp, l)})
          st = declare(skip1(st), tmp)
          {[node("local_variable_target_node", l, %{"name" => tmp}) | acc], rest, sets ++ [set], st}

        # `@@a, @@b = …`, `old, $VERBOSE = $VERBOSE, nil`: likewise
        [{t, name, l, _}, {:op, o, _, _} | _] when t in [:gvar, :cvar] and o in [",", "="] ->
          tmp = "__mlhs_#{RuBEAM.Fresh.id(l)}"
          set = node(if(t == :gvar, do: "global_variable_write_node", else: "class_variable_write_node"), l, %{"name" => name, "value" => lvar(tmp, l)})
          st = declare(skip1(st), tmp)
          {[node("local_variable_target_node", l, %{"name" => tmp}) | acc], rest, sets ++ [set], st}

        # `_, (_, size) = entry`: the inner targets, from a variable that takes that value
        [{:op, "(", l, _} | after_open] ->
          {inner, [_ | after_close]} = split_parens(after_open)
          tmp = "__mlhs_#{RuBEAM.Fresh.id(l)}"
          {ls, r, inner_sets, sub} = setter_targets(%{st | toks: inner ++ [{:op, "=", l, nil}]}, [], nil, [])
          st = declare(%{sub | toks: after_close}, tmp)
          {[node("local_variable_target_node", l, %{"name" => tmp}) | acc], rest, sets ++ [multi_write(l, ls, r, 0, lvar(tmp, l)) | inner_sets], st}

        toks ->
          if setter_start?(toks) do
            l = line(st)
            {e, st} = target_expr(st)
            {target, set, st} = hidden_target(st, e, l)
            {[target | acc], rest, sets ++ [set], st}
          else
            {t, st} = mlhs_target(st)
            {[t | acc], rest, sets, st}
          end
      end

    {more, st} = accept(st, :op, ",")

    if more and not is?(st, :op, "="),
      do: setter_targets(st, acc, rest, sets),
      else: {Enum.reverse(acc), rest, sets, st}
  end

  # one target of a multiple assignment: its tokens up to the next top-level `,` or `=`
  defp target_expr(st) do
    {mine, rest} = split_target(st.toks, 0, [])
    {e, sub} = expr(%{st | toks: mine ++ [{:nl, nil, line(st), nil}]}, 0)
    {e, %{sub | toks: rest}}
  end

  defp split_target([{:op, o, _, _} | _] = rest, 0, acc) when o in [",", "="], do: {Enum.reverse(acc), rest}
  defp split_target([{:op, o, _, _} = t | rest], d, acc) when o in ["[", "(", "{"], do: split_target(rest, d + 1, [t | acc])
  defp split_target([{:op, o, _, _} = t | rest], d, acc) when o in ["]", ")", "}"], do: split_target(rest, d - 1, [t | acc])
  defp split_target([t | rest], d, acc), do: split_target(rest, d, [t | acc])
  defp split_target([], _d, acc), do: {Enum.reverse(acc), []}

  defp hidden_target(st, e, l) do
    case setter_target(e) do
      nil ->
        fail(st, "can't assign to this in a multiple assignment")

      f ->
        tmp = "__mlhs_#{RuBEAM.Fresh.id(l)}"
        {node("local_variable_target_node", l, %{"name" => tmp}), f.(lvar(tmp, l)), declare(st, tmp)}
    end
  end

  # x[i] / x.attr -> fn value -> the assignment
  defp setter_target(%{"type" => "call_node", "name" => "[]", "receiver" => r} = c) when r != nil do
    args = (c["arguments"] && c["arguments"]["arguments"]) || []
    fn v -> node("call_node", c["line"], %{"receiver" => r, "name" => "[]=", "block" => nil,
                 "arguments" => node("arguments_node", c["line"], %{"arguments" => args ++ [v]})}) end
  end

  defp setter_target(%{"type" => "call_node", "name" => n, "receiver" => r, "arguments" => nil, "block" => nil} = c) when r != nil do
    fn v -> node("call_node", c["line"], %{"receiver" => r, "name" => n <> "=", "block" => nil,
                 "arguments" => node("arguments_node", c["line"], %{"arguments" => [v]})}) end
  end

  defp setter_target(_), do: nil

  # --- multiple assignment: a, b = b, a ---
  defp mlhs?([{t, _, _, _}, {:op, o, _, _} | _] = toks, n) when n > 0 and t in [:ident, :ivar, :kw, :const] and o in ["[", ".", "&."],
    do: assigns_later?(toks, 0)

  # `a, ::Time.zone = …` / `a, Foo::Bar.x = …`
  defp mlhs?([{t, v, _, _} | _] = toks, n) when n > 0 and (v == "::" or t == :const) and t != :const,
    do: scoped_setter?(toks) and assigns_later?(toks, 0)

  defp mlhs?([{:const, _, _, _} | rest] = toks, n) do
    if n > 0 and scoped_setter?(toks), do: assigns_later?(toks, 0), else: mlhs_after(rest, n + 1)
  end

  defp mlhs?([{:op, "(", _, _} | rest], n) do
    case split_parens(rest) do
      {inner, [{:op, ")", l, s} | rest]} -> mlhs?(inner ++ [{:op, "=", l, s}], 0) and mlhs_after(rest, n + 1)
      _ -> false
    end
  end

  defp mlhs?([{t, _, _, _} | rest], n) when t in [:ident, :ivar, :gvar, :cvar], do: mlhs_after(rest, n + 1)
  # `*values = fetch(key)` (optparse.rb): a splat alone
  defp mlhs?([{:op, "*", _, _}, {t, _, _, _}, {:op, "=", _, _} | _], 0) when t in [:ident, :ivar], do: true
  defp mlhs?([{:op, "*", _, _}, {t, _, _, _} | rest], n) when t in [:ident, :ivar, :const], do: mlhs_after(rest, n + 1)
  defp mlhs?([{:op, "*", _, _}, {:op, o, _, _} | _] = toks, n) when o in [",", "="], do: mlhs_after(tl(toks), n + 1)
  defp mlhs?(_, _), do: false

  # {the tokens up to the closing parenthesis, it and the rest}
  defp split_parens(toks, d \\ 0, acc \\ [])
  defp split_parens([{:op, ")", _, _} | _] = rest, 0, acc), do: {Enum.reverse(acc), rest}
  defp split_parens([{:op, o, _, _} = t | rest], d, acc) when o in ["(", ")"], do: split_parens(rest, if(o == "(", do: d + 1, else: d - 1), [t | acc])
  defp split_parens([{:nl, _, _, _} | _], _, _), do: nil
  defp split_parens([t | rest], d, acc), do: split_parens(rest, d, [t | acc])
  defp split_parens([], _, _), do: nil

  defp setter_start?([{t, _, _, _}, {:op, o, _, _} | _]) when t in [:ident, :ivar, :kw, :const] and o in ["[", ".", "&."], do: true
  defp setter_start?(toks), do: scoped_setter?(toks)

  defp scoped_setter?([{:op, "::", _, _} | rest]), do: scoped_setter?(rest)
  defp scoped_setter?([{:const, _, _, _}, {:op, "::", _, _} | rest]), do: scoped_setter?(rest)
  defp scoped_setter?([{:const, _, _, _}, {:op, o, _, _} | _]) when o in ["[", ".", "&."], do: true
  defp scoped_setter?(_), do: false

  # `sec, = data.unpack("L>")`: the trailing comma makes it a destructuring
  defp mlhs_after([{:op, ",", _, _}, {:op, "=", _, _} | _], n), do: n >= 1
  defp mlhs_after([{:op, ",", _, _} | rest], n), do: mlhs?(rest, n)
  defp mlhs_after([{:op, "=", _, _} | _], n), do: n > 1
  defp mlhs_after(_, _), do: false

  # `(a, b, c) = …` is `a, b, c = …`
  defp paren_mlhs([{:op, "(", _, _} | rest]) do
    case Enum.split_while(rest, &(not match?({:op, o, _, _} when o in ["(", ")"], &1))) do
      {inner, [{:op, ")", _, _}, {:op, "=", _, _} = eq | after_eq]} ->
        if mlhs?(inner ++ [eq], 0), do: inner ++ [eq | after_eq]

      _ ->
        nil
    end
  end

  defp paren_mlhs(_), do: nil

  defp multi_assign(st) do
    l = line(st)
    {lefts, rest, sets, st} = setter_targets(st, [], nil, [])
    st = skip_nl(expect(st, :op, "="))
    {vals, st} = rhs_list(st, [])

    value =
      case vals do
        [%{"type" => t} = v] when t != "splat_node" -> v
        [h | _] -> node("array_node", h["line"], %{"elements" => vals})
      end

    write = multi_write(l, lefts, rest, 0, value)

    case sets do
      [] -> {write, st}
      _ -> {node("parentheses_node", l, %{"body" => node("statements_node", l, %{"body" => [write | sets]})}), st}
    end
  end

  # `rest` comes with the number of targets before it. Targets after the splat
  # (`a, *b, c = …`) follow the others in "lefts"; "after_rest" counts them, and
  # the values are reordered to match (Values.mlhs_order).
  defp multi_write(l, lefts, rest, offset, value) do
    {rest, after_rest} =
      case rest do
        nil -> {nil, 0}
        {splat, at} -> {splat, length(lefts) - at - offset}
      end

    n = node("multi_write_node", l, %{"lefts" => lefts, "rest" => rest, "rights" => [], "value" => value})
    if after_rest > 0, do: Map.put(n, "after_rest", after_rest), else: n
  end

  defp mlhs_target(st) do
    case peek(st) do
      {:ident, n, l, _} -> {node("local_variable_target_node", l, %{"name" => n}), declare(skip1(st), n)}
      {:ivar, n, l, _} -> {node("instance_variable_target_node", l, %{"name" => n}), skip1(st)}
      {:gvar, n, l, _} -> {node("global_variable_target_node", l, %{"name" => n}), skip1(st)}
      {:cvar, n, l, _} -> {node("class_variable_target_node", l, %{"name" => n}), skip1(st)}
    end
  end

  defp rhs_list(st, acc) do
    {v, st} =
      case peek(st) do
        {:op, "*", l, _} ->
          {e, st} = expr(skip1(st), 0)
          {node("splat_node", l, %{"expression" => e}), st}

        _ ->
          expr(st, 0)
      end

    {more, st} = accept(st, :op, ",")
    if more, do: rhs_list(st, [v | acc]), else: {Enum.reverse([v | acc]), st}
  end

  # ===================================================================
  # Expressions (Pratt)
  # ===================================================================

  @binops %{
    "||" => {40, :left}, "&&" => {50, :left},
    "<=>" => {60, :non}, "==" => {60, :non}, "===" => {60, :non}, "!=" => {60, :non}, "=~" => {60, :non}, "!~" => {60, :non},
    "<" => {70, :left}, "<=" => {70, :left}, ">" => {70, :left}, ">=" => {70, :left},
    "|" => {80, :left}, "^" => {80, :left}, "&" => {90, :left},
    "<<" => {100, :left}, ">>" => {100, :left},
    "+" => {110, :left}, "-" => {110, :left},
    "*" => {120, :left}, "/" => {120, :left}, "%" => {120, :left},
    "**" => {140, :right}
  }

  @assign_ops ~w(= += -= *= /= %= **= ||= &&= |= &= ^= <<= >>=)

  defp expr(st, min) do
    {left, st} = prefix(st)
    infix(left, st, min)
  end

  defp infix(left, st, min) do
    case peek(st) do
      {:op, op, _, _} when op in @assign_ops ->
        if assignable?(left), do: assignment(left, op, st), else: {left, st}

      {:op, "?", _, _} when min < 20 ->
        st = skip_nl(skip1(st))
        {a, st} = expr(st, 20)
        st = skip_nl(st)
        cl = line(st)
        st = skip_nl(expect(st, :op, ":"))
        {b, st} = expr(st, 19)
        els = node("else_node", cl, %{"statements" => stmts([b], cl)})

        n = node("if_node", left["line"], %{"predicate" => left, "statements" => stmts([a], 0), "subsequent" => els})
        infix(n, st, min)

      {:op, r, _, _} when r in ["..", "..."] and min < 30 ->
        st = skip1(st)
        # (as in Ruby, it goes on with what's on the next line)
        st = if starts_expr?(peek(skip_nl(st))), do: skip_nl(st), else: st
        {right, st} = if starts_expr?(peek(st)), do: expr(st, 30), else: {nil, st}
        n = node("range_node", left["line"], %{"left" => left, "right" => right, "exclude_end" => r == "..."})
        infix(n, st, min)

      {:op, op, _, _} when is_map_key(@binops, op) ->
        {bp, assoc} = @binops[op]

        if bp > min do
          {right, st} = expr(skip_nl(skip1(st)), if(assoc == :right, do: bp - 1, else: bp))

          n =
            case op do
              "&&" -> node("and_node", left["line"], %{"left" => left, "right" => right})
              "||" -> node("or_node", left["line"], %{"left" => left, "right" => right})
              _ -> call(left, op, [right], nil, left["line"])
            end

          {n, st} = if op == "=~", do: named_captures(left, n, st), else: {n, st}
          infix(n, st, min)
        else
          {left, st}
        end

      _ ->
        {left, st}
    end
  end

  # `/(?<year>\d+)-(?<month>\d+)/ =~ s` sets the variables year and month (a
  # regexp literal on the left, without `#{}`): nil when it doesn't match
  defp named_captures(%{"type" => "regular_expression_node", "unescaped" => src, "line" => l}, match, st) do
    case Regex.scan(~r/(?<!\\)\(\?<([a-z_]\w*)>/, src, capture: :all_but_first) |> List.flatten() |> Enum.uniq() do
      [] ->
        {match, st}

      names ->
        tmp = "__match_#{RuBEAM.Fresh.id(l)}"
        write = fn name, value -> node("local_variable_write_node", l, %{"name" => name, "value" => value}) end
        last = node("global_variable_read_node", l, %{"name" => "$~"})
        sets = for n <- names, do: write.(n, call(last, "[]", [node("string_node", l, %{"unescaped" => n})], nil, l, true))
        body = [write.(tmp, match)] ++ sets ++ [lvar(tmp, l)]
        {node("parentheses_node", l, %{"body" => stmts(body, l)}), Enum.reduce([tmp | names], st, &declare(&2, &1))}
    end
  end

  defp named_captures(_, match, st), do: {match, st}

  defp prefix(st) do
    case peek(st) do
      {:op, "!", l, _} ->
        {e, st} = expr(skip1(st), 150)
        {call(e, "!", nil, nil, l), st}

      {:op, sign, l, _} when sign in ["-", "+"] ->
        case {peek2(st), Enum.at(st.toks, 2)} do
          {{t, v, _, false}, next} when t in [:int, :float] and (not is_tuple(next) or elem(next, 1) != "**") ->
            v = if sign == "-", do: -v, else: v
            postfix(node(if(t == :int, do: "integer_node", else: "float_node"), l, %{"value" => v}), skip1(skip1(st)))

          _ ->
            {e, st} = expr(skip1(st), 130)
            {call(e, sign <> "@", nil, nil, l), st}
        end

      # beginless: `..7`
      {:op, r, l, _} when r in ["..", "..."] ->
        {right, st} = expr(skip1(st), 30)
        {node("range_node", l, %{"left" => nil, "right" => right, "exclude_end" => r == "..."}), st}

      {:op, "~", l, _} ->
        {e, st} = expr(skip1(st), 150)
        {call(e, "~", nil, nil, l), st}

      {:op, "->", _, _} ->
        lambda(st) |> then(fn {n, st} -> postfix(n, st) end)

      {:op, "::", l, _} ->
        case peek(skip1(st)) do
          {:const, n, _, _} ->
            postfix(node("constant_path_node", l, %{"parent" => nil, "name" => n}), skip1(skip1(st)))

          t ->
            fail(st, "unexpected #{describe(t)} after '::'")
        end

      # `defined?(X).inspect` is `(defined?(X)).inspect`: the parentheses are
      # its own, and what follows applies to its answer
      {:kw, "defined?", l, _} ->
        case peek(skip1(st)) do
          {:op, "(", _, false} ->
            {e, st} = expr(skip_nl(skip1(skip1(st))), 0)
            st = expect(skip_nl(st), :op, ")")
            postfix(node("defined_node", l, %{"value" => e}), st)

          _ ->
            {e, st} = expr(skip1(st), 150)
            {node("defined_node", l, %{"value" => e}), st}
        end

      {:kw, "not", l, _} ->
        {e, st} = expr(skip1(st), 150)
        {call(e, "!", nil, nil, l), st}

      _ ->
        {p, st} = primary(st)
        postfix(p, st)
    end
  end

  defp starts_expr?({t, _, _, _})
       when t in [:int, :float, :rational, :str, :xstr, :sym, :dsym, :regex, :words, :symbols, :ident, :const, :ivar, :cvar, :gvar],
       do: true

  defp starts_expr?({:kw, k, _, _}),
    do: k in ~w(nil true false self not defined? if unless while until case begin def yield super class module __FILE__ __LINE__)

  defp starts_expr?({:op, o, _, _}), do: o in ["(", "[", "{", "-", "+", "!", "~", "->", "::", "*", "&", "**"]
  defp starts_expr?(_), do: false

  # Is the token after a method name the start of a paren-less argument list?
  defp cmd_start?(st) do
    case st.toks do
      [{t, _, _, true} | _]
      when t in [:int, :float, :rational, :str, :xstr, :sym, :dsym, :regex, :words, :symbols, :ident, :const, :ivar, :cvar, :gvar, :label] ->
        true

      [{:kw, k, _, true} | _] ->
        k in ~w(nil true false self not def defined? super yield __FILE__ __LINE__)

      [{:op, o, _, true} | _] when o in ["[", "(", "!", "->", "~", "::"] ->
        true

      [{:op, o, _, true}, {_, _, _, false} | _] when o in ["-", "+", "*", "**", "&"] ->
        true

      _ ->
        false
    end
  end

  # ===================================================================
  # Assignment
  # ===================================================================

  defp ident_name?(name), do: Regex.match?(~r/^[a-z_][A-Za-z0-9_]*$/u, name)

  defp assignable?(%{"type" => t}) when t in ~w(local_variable_read_node instance_variable_read_node global_variable_read_node
                                               class_variable_read_node constant_read_node constant_path_node),
       do: true

  defp assignable?(%{"type" => "call_node", "receiver" => nil, "arguments" => nil, "block" => nil, "name" => n}),
    do: ident_name?(n)

  defp assignable?(%{"type" => "call_node", "receiver" => r, "name" => "[]", "block" => nil}) when r != nil, do: true

  defp assignable?(%{"type" => "call_node", "receiver" => r, "arguments" => nil, "block" => nil, "name" => n})
       when r != nil,
       do: Regex.match?(~r/^[A-Za-z_][A-Za-z0-9_]*$/u, n)

  defp assignable?(_), do: false

  defp assignment(left, op, st) do
    st = skip_nl(skip1(st))
    l = left["line"]

    kind =
      case left do
        %{"type" => "local_variable_read_node", "name" => n} -> {:var, "local_variable", n}
        %{"type" => "call_node", "receiver" => nil, "name" => n} -> {:var, "local_variable", n}
        %{"type" => "instance_variable_read_node", "name" => n} -> {:var, "instance_variable", n}
        %{"type" => "global_variable_read_node", "name" => n} -> {:var, "global_variable", n}
        %{"type" => "class_variable_read_node", "name" => n} -> {:var, "class_variable", n}
        %{"type" => "constant_read_node", "name" => n} -> {:var, "constant", n}
        %{"type" => "constant_path_node"} -> {:cpath, left}
        %{"type" => "call_node", "name" => "[]"} -> {:index, left}
        %{"type" => "call_node"} -> {:attr, left}
      end

    st = if match?({:var, "local_variable", _}, kind), do: declare(st, elem(kind, 2)), else: st
    {value, st} = rhs(st)
    bop = String.trim_trailing(op, "=")

    n =
      case {kind, op} do
        {{:var, prefix, name}, "="} ->
          node("#{prefix}_write_node", l, %{"name" => name, "value" => value})

        {{:var, prefix, name}, o} when o in ["||=", "&&="] ->
          node("#{prefix}_#{if o == "||=", do: "or", else: "and"}_write_node", l, %{"name" => name, "value" => value})

        {{:var, prefix, name}, _} ->
          node("#{prefix}_operator_write_node", l, %{"name" => name, "binary_operator" => bop, "value" => value})

        {{:cpath, target}, _} ->
          node("constant_path_write_node", l, %{"target" => target, "value" => value})

        {{:index, c}, "="} ->
          call(c["receiver"], "[]=", arg_list_of(c) ++ [value], nil, l, c["safe_navigation"])

        {{:index, c}, o} when o in ["||=", "&&="] ->
          node("index_#{if o == "||=", do: "or", else: "and"}_write_node", l, %{
            "receiver" => c["receiver"], "arguments" => c["arguments"], "value" => value
          })

        {{:index, c}, _} ->
          node("index_operator_write_node", l, %{
            "receiver" => c["receiver"], "arguments" => c["arguments"], "binary_operator" => bop, "value" => value
          })

        {{:attr, c}, "="} ->
          call(c["receiver"], c["name"] <> "=", [value], nil, l, c["safe_navigation"])

        {{:attr, c}, o} when o in ["||=", "&&="] ->
          node("call_#{if o == "||=", do: "or", else: "and"}_write_node", l, %{
            "receiver" => c["receiver"], "read_name" => c["name"], "write_name" => c["name"] <> "=", "value" => value
          })

        {{:attr, c}, _} ->
          node("call_operator_write_node", l, %{
            "receiver" => c["receiver"], "read_name" => c["name"], "write_name" => c["name"] <> "=",
            "binary_operator" => bop, "value" => value
          })
      end

    {n, st}
  end

  defp arg_list_of(%{"arguments" => nil}), do: []
  defp arg_list_of(%{"arguments" => %{"arguments" => a}}), do: a

  defp rhs(st) do
    {v, st} =
      case peek(st) do
        {:op, "*", l, _} ->
          {e, st} = expr(skip1(st), 0)
          {node("array_node", l, %{"elements" => [node("splat_node", l, %{"expression" => e})]}), st}

        _ ->
          expr(st, 9)
      end

    case peek(st) do
      {:kw, "rescue", _, _} ->
        {r, st} = expr(skip1(st), 9)
        {node("rescue_modifier_node", v["line"], %{"expression" => v, "rescue_expression" => r}), st}

      _ ->
        {v, st}
    end
  end

  # ===================================================================
  # Postfix: method calls, indexing, blocks
  # ===================================================================

  @op_methods ~w(+ - * / % ** == != < > <= >= <=> === << >> ! [] & | ^ =~ !~)

  defp postfix(e, st) do
    case peek(st) do
      {:op, dot, _, _} when dot in [".", "&."] ->
        st = skip1(st)
        safe = dot == "&."
        l = e["line"]

        case peek(st) do
          {:op, "(", _, _} ->
            {args, blk, st} = paren_args(st)
            postfix(call(e, "call", args, blk, l, safe), st)

          {t, name, _, _} when t in [:ident, :const, :kw] ->
            {c, st} = method_call(e, name, l, safe, skip1(st))
            postfix(c, st)

          {:label, name, _, _} ->
            fail(st, "unexpected label #{name}:")

          {:op, op, _, _} when op in @op_methods ->
            {c, st} = method_call(e, op, l, safe, skip1(st))
            postfix(c, st)

          # x.[](k) / x&.[]=(k, v)
          {:op, "[", _, _} ->
            st = expect(skip1(st), :op, "]")

            {name, st} =
              case peek(st) do
                {:op, "=", _, false} -> {"[]=", skip1(st)}
                _ -> {"[]", st}
              end

            {c, st} = method_call(e, name, l, safe, st)
            postfix(c, st)

          t ->
            fail(st, "unexpected #{describe(t)} after '.'")
        end

      {:op, "::", _, _} ->
        st = skip1(st)

        case peek(st) do
          {:const, n, _, _} ->
            if match?({:op, "(", _, false}, peek2(st)) or constant_command?(skip1(st)) do
              {c, st} = method_call(e, n, e["line"], false, skip1(st))
              postfix(c, st)
            else
              postfix(node("constant_path_node", e["line"], %{"parent" => e, "name" => n}), skip1(st))
            end

          {:ident, n, _, _} ->
            {c, st} = method_call(e, n, e["line"], false, skip1(st))
            postfix(c, st)

          t ->
            fail(st, "unexpected #{describe(t)} after '::'")
        end

      {:op, "[", _, false} ->
        index(e, st)

      {:op, "[", _, true} ->
        if e["type"] in ["local_variable_read_node", "instance_variable_read_node", "constant_read_node"],
          do: index(e, st),
          else: {e, st}

      {:op, "{", _, _} ->
        if block_target?(e), do: attach_block(e, brace_block(st)), else: {e, st}

      {:kw, "do", _, _} ->
        if block_target?(e) and not st.no_do, do: attach_block(e, do_block(st)), else: {e, st}

      _ ->
        {e, st}
    end
  end

  defp index(e, st) do
    {args, _blk, st} = with_do(skip1(st), &arg_list(&1, "]"))
    postfix(call(e, "[]", args, nil, e["line"]), st)
  end

  defp block_target?(%{"type" => "call_node", "block" => nil, "name" => n}), do: n not in ["[]" | Map.keys(@binops)]
  defp block_target?(%{"type" => t, "block" => nil}) when t in ["super_node", "forwarding_super_node"], do: true
  # (`Async do … end`: a method, as a constant takes no block)
  defp block_target?(%{"type" => t}), do: t == "constant_read_node"

  defp attach_block(%{"type" => "constant_read_node"} = c, blk), do: attach_block(call(nil, c["name"], nil, nil, c["line"]), blk)
  defp attach_block(e, {blk, st}), do: postfix(%{e | "block" => blk}, st)

  defp method_call(recv, name, l, safe, st) do
    cond do
      match?({:op, "(", _, false}, peek(st)) ->
        {args, blk, st} = paren_args(st)
        {call(recv, name, args, blk, l, safe), st}

      match?({:op, "=", _, _}, peek(st)) and not match?({:op, "=", _, _}, peek2(st)) ->
        {call(recv, name, nil, nil, l, safe), st}

      cmd_start?(st) ->
        {args, blk, st} = command_args(st)
        {call(recv, name, args, blk, l, safe), st}

      true ->
        {call(recv, name, nil, nil, l, safe), st}
    end
  end

  # ===================================================================
  # Arguments
  # ===================================================================

  defp paren_args(st), do: with_do(skip1(st), &arg_list(&1, ")"))
  defp command_args(st), do: without_do(st, &arg_list(&1, :command))

  # Returns {args, block_argument_node | nil, st}
  defp arg_list(st, closer), do: arg_items(st, closer, [], [], nil)

  defp closed?(_st, :command), do: false
  defp closed?(st, closer), do: is?(skip_nl(st), :op, closer)

  defp arg_items(st, closer, pos, kw, blk) do
    st = if closer == :command, do: st, else: skip_nl(st)

    if closed?(st, closer) do
      finish_args(st, closer, pos, kw, blk)
    else
      {pos, kw, blk, st} = arg_item(st, closer, pos, kw, blk)
      st2 = if closer == :command, do: st, else: skip_nl(st)
      {more, st2} = accept(st2, :op, ",")

      if more,
        do: arg_items(st2, closer, pos, kw, blk),
        else: finish_args(if(closer == :command, do: st, else: st2), closer, pos, kw, blk)
    end
  end

  defp finish_args(st, closer, pos, kw, blk) do
    st = if closer == :command, do: st, else: expect(skip_nl(st), :op, closer)

    args =
      case kw do
        [] -> Enum.reverse(pos)
        [h | _] = elems -> Enum.reverse(pos) ++ [node("keyword_hash_node", List.last(elems)["line"], %{"elements" => Enum.reverse(elems)})] |> tap(fn _ -> h end)
      end

    {args, blk, st}
  end

  defp arg_item(st, closer, pos, kw, blk) do
    case peek(st) do
      # bare `*` / `**` / `...`: the enclosing method's anonymous parameters
      {:op, "*", l, _} when elem(hd(tl(st.toks)), 0) == :op and elem(hd(tl(st.toks)), 1) in [",", ")", "]"] ->
        {[node("splat_node", l, %{"expression" => lvar("__anon_rest", l)}) | pos], kw, blk, skip1(st)}

      {:op, "**", l, _} when elem(hd(tl(st.toks)), 0) == :op and elem(hd(tl(st.toks)), 1) in [",", ")", "]"] ->
        {pos, [node("assoc_splat_node", l, %{"value" => lvar("__anon_kwrest", l)}) | kw], blk, skip1(st)}

      {:op, "...", l, _} when elem(hd(tl(st.toks)), 0) == :op and elem(hd(tl(st.toks)), 1) == ")" ->
        {[node("splat_node", l, %{"expression" => lvar("__fwd_rest", l)}) | pos],
         [node("assoc_splat_node", l, %{"value" => lvar("__fwd_kw", l)}) | kw],
         node("block_argument_node", l, %{"expression" => lvar("__fwd_blk", l)}), skip1(st)}

      {:op, "*", l, _} ->
        {e, st} = expr(skip1(st), 0)
        {[node("splat_node", l, %{"expression" => e}) | pos], kw, blk, st}

      {:op, "**", l, _} ->
        {e, st} = expr(skip1(st), 0)
        {pos, [node("assoc_splat_node", l, %{"value" => e}) | kw], blk, st}

      {:op, "&", l, _} ->
        st = skip1(st)

        if starts_expr?(peek(st)) do
          {e, st} = expr(st, 0)
          {pos, kw, node("block_argument_node", l, %{"expression" => e}), st}
        else
          {pos, kw, node("block_argument_node", l, %{"expression" => nil}), st}
        end

      {:label, k, l, _} ->
        st = skip1(st)
        key = node("symbol_node", l, %{"unescaped" => k})

        {value, st} =
          if implicit_value?(st, closer),
            do: {node("implicit_node", l, %{"value" => var_ref(st, k, l)}), st},
            else: expr(skip_nl(st), 0)

        {pos, [node("assoc_node", l, %{"key" => key, "value" => value}) | kw], blk, st}

      _ ->
        {e, st} = expr(st, 0)

        if is?(st, :op, "=>") do
          {v, st} = expr(skip_nl(skip1(st)), 0)
          {pos, [node("assoc_node", e["line"], %{"key" => e, "value" => v}) | kw], blk, st}
        else
          {[e | pos], kw, blk, st}
        end
    end
  end

  defp implicit_value?(st, closer) do
    case peek(st) do
      {:op, ",", _, _} -> true
      # `key:` at the end of a line takes the next line's expression, if any
      {:nl, _, _, _} -> not starts_expr?(peek(skip_nl(st)))
      {:eof, _, _, _} -> true
      {:op, c, _, _} when c in [")", "]", "}"] -> closer != :command or true
      _ -> false
    end
  end

  defp var_ref(st, name, l) do
    if local?(st, name),
      do: node("local_variable_read_node", l, %{"name" => name}),
      else: call(nil, name, nil, nil, l)
  end

  # ===================================================================
  # Primary expressions
  # ===================================================================

  defp primary(st) do
    tok = peek(st)
    {type, v, l, _} = tok

    case type do
      :int -> {node("integer_node", l, %{"value" => v}), skip1(st)}
      :float -> {node("float_node", l, %{"value" => v}), skip1(st)}
      # `3r`, `0.1r`
      :rational -> (fn {n, d} -> {call(nil, "Rational", [node("integer_node", l, %{"value" => n}), node("integer_node", l, %{"value" => d})], nil, l), skip1(st)} end).(v)
      :str -> (fn {v, st} -> string_node(v, l, st) end).(adjacent_strings(v, skip1(st)))
      :xstr ->
        {cmd, st} = string_node({v, true}, l, skip1(st))
        {node("x_string_node", l, %{"command" => cmd}), st}

      :sym -> {node("symbol_node", l, %{"unescaped" => v}), skip1(st)}
      :dsym -> dsym_node(v, l, skip1(st))
      :regex -> regex_node(v, l, skip1(st))
      :words ->
        {els, st} = Enum.map_reduce(v, skip1(st), &string_node({&1, true}, l, &2))
        {node("array_node", l, %{"elements" => els}), st}

      :symbols ->
        {els, st} = Enum.map_reduce(v, skip1(st), &dsym_node(&1, l, &2))
        {node("array_node", l, %{"elements" => els}), st}

      :ivar -> {node("instance_variable_read_node", l, %{"name" => v}), skip1(st)}
      :cvar -> {node("class_variable_read_node", l, %{"name" => v}), skip1(st)}
      :gvar -> {gvar_node(v, l), skip1(st)}
      :const -> constant(v, l, st)
      :ident -> identifier(v, l, st)
      :kw -> keyword(v, l, st)
      :op when v == "(" -> parens(st)
      :op when v == "[" -> array(st)
      :op when v == "{" -> hash(st)
      _ -> fail(st, "unexpected #{describe(tok)}")
    end
  end

  defp constant(name, l, st) do
    st1 = skip1(st)

    if match?({:op, "(", _, false}, peek(st1)) do
      {args, blk, st} = paren_args(st1)
      {call(nil, name, args, blk, l), st}
    else
      if constant_command?(st1) do
        {args, blk, st} = command_args(st1)
        {call(nil, name, args, blk, l), st}
      else
        {node("constant_read_node", l, %{"name" => name}), st1}
      end
    end
  end

  # `LOG "reading"`, `Integer x`: a call, as nothing else can follow a constant so
  defp constant_command?(st), do: match?([{t, _, _, true} | _] when t in [:int, :float, :rational, :str, :dsym, :ident, :const, :ivar, :cvar, :gvar], st.toks)

  defp identifier(name, l, st) do
    st1 = skip1(st)
    paren = match?({:op, "(", _, false}, peek(st1))

    cond do
      # the source file's directory, known when parsing (like __FILE__)
      name == "__dir__" and not local?(st, name) and not cmd_start?(st1) ->
        st1 = if paren, do: skip1(skip1(st1)), else: st1
        {node("string_node", l, %{"unescaped" => Path.dirname(Path.expand(st.label))}), st1}

      # a local followed by an argument is a method call, as in Ruby:
      # `def t(raise: false) … raise Disabled.new`, `opts = opts model`
      local?(st, name) and not paren and
          (match?({t, _, _, _} when t in [:const, :str, :int, :float, :ident, :ivar], peek(st1)) or
             (name in ~w(raise fail warn puts print p format sprintf) and match?({:sym, _, _, _}, peek(st1)))) and
          cmd_start?(st1) ->
        {args, blk, st} = command_args(st1)
        {call(nil, name, args, blk, l), st}

      local?(st, name) and not paren ->
        {node("local_variable_read_node", l, %{"name" => name}), st1}

      paren ->
        {args, blk, st} = paren_args(st1)
        {call(nil, name, args, blk, l), st}

      cmd_start?(st1) ->
        {args, blk, st} = command_args(st1)
        {call(nil, name, args, blk, l), st}

      name == "it" and implicit_param_ok?(st) ->
        {node("it_local_variable_read_node", l, %{}), update_scope(st1, &%{&1 | it: true})}

      Regex.match?(~r/^_[1-9]$/, name) and implicit_param_ok?(st) ->
        n = String.to_integer(String.trim_leading(name, "_"))
        st1 = update_scope(st1, &%{&1 | numbered: max(&1.numbered, n)})
        {node("local_variable_read_node", l, %{"name" => name}), st1}

      true ->
        {call(nil, name, nil, nil, l), st1}
    end
  end

  # "a" "b" (also across a `\` line continuation) is one literal
  defp adjacent_strings({parts, interp}, st) do
    case peek(st) do
      {:str, {more, i2}, _, _} -> adjacent_strings({parts ++ more, interp or i2}, skip1(st))
      _ -> {{parts, interp}, st}
    end
  end

  defp string_node({parts, _interp}, l, st) do
    if Enum.all?(parts, &match?({:s, _}, &1)) do
      {node("string_node", l, %{"unescaped" => Enum.map_join(parts, fn {:s, s} -> s end)}), st}
    else
      {nodes, st} = part_nodes(parts, l, st)
      {node("interpolated_string_node", l, %{"parts" => nodes}), st}
    end
  end

  defp dsym_node(parts, l, st) do
    if Enum.all?(parts, &match?({:s, _}, &1)) do
      {node("symbol_node", l, %{"unescaped" => Enum.map_join(parts, fn {:s, s} -> s end)}), st}
    else
      {nodes, st} = part_nodes(parts, l, st)
      {node("interpolated_symbol_node", l, %{"parts" => nodes}), st}
    end
  end

  defp regex_node({parts, flags}, l, st) do
    if Enum.all?(parts, &match?({:s, _}, &1)) do
      {node("regular_expression_node", l, %{"unescaped" => Enum.map_join(parts, fn {:s, s} -> s end), "flags_str" => flags}), st}
    else
      {nodes, st} = part_nodes(parts, l, st)
      {node("interpolated_regular_expression_node", l, %{"parts" => nodes, "flags_str" => flags}), st}
    end
  end

  defp part_nodes(parts, l, st) do
    {nodes, st} =
      Enum.reduce(parts, {[], st}, fn
        {:s, s}, {acc, st} ->
          {[node("string_node", l, %{"unescaped" => s}) | acc], st}

        {:code, src, cl}, {acc, st} ->
          sub = %{st | toks: Lexer.tokenize(src, cl)}
          {body, sub} = statements(sub)
          unless match?({:eof, _, _, _}, peek(sub)), do: fail(sub, "unexpected #{describe(peek(sub))} in interpolation")
          {[node("embedded_statements_node", cl, %{"statements" => stmts(body, cl)}) | acc], %{st | scopes: sub.scopes}}
      end)

    {Enum.reverse(nodes), st}
  end

  defp parens(st) do
    l = line(st)
    st = skip_nl(skip1(st))

    if is?(st, :op, ")") do
      {node("parentheses_node", l, %{"body" => nil}), skip1(st)}
    else
      {body, st} = with_do(st, &statements/1)
      st = expect(skip_nl(st), :op, ")")
      {node("parentheses_node", l, %{"body" => stmts(body, l)}), st}
    end
  end

  defp array(st) do
    l = line(st)
    {elems, _blk, st} = with_do(skip1(st), &arg_list(&1, "]"))
    {node("array_node", l, %{"elements" => elems}), st}
  end

  defp hash(st) do
    l = line(st)
    {elems, st} = with_do(skip_nl(skip1(st)), &hash_items(&1, []))
    {node("hash_node", l, %{"elements" => elems}), st}
  end

  defp hash_items(st, acc) do
    st = skip_nl(st)

    if is?(st, :op, "}") do
      {Enum.reverse(acc), skip1(st)}
    else
      {item, st} =
        case peek(st) do
          {:label, k, l, _} ->
            st = skip1(st)
            key = node("symbol_node", l, %{"unescaped" => k})

            {value, st} =
              if implicit_value?(st, "}"),
                do: {node("implicit_node", l, %{"value" => var_ref(st, k, l)}), st},
                else: expr(skip_nl(st), 0)

            {node("assoc_node", l, %{"key" => key, "value" => value}), st}

          {:op, "**", l, _} ->
            {e, st} = expr(skip1(st), 0)
            {node("assoc_splat_node", l, %{"value" => e}), st}

          _ ->
            {k, st} = expr(st, 0)
            st = skip_nl(expect(skip_nl(st), :op, "=>"))
            {v, st} = expr(st, 0)
            {node("assoc_node", k["line"], %{"key" => k, "value" => v}), st}
        end

      st = skip_nl(st)
      {_, st} = accept(st, :op, ",")
      hash_items(st, [item | acc])
    end
  end

  # ===================================================================
  # Keywords
  # ===================================================================

  defp keyword(kw, l, st) do
    case kw do
      "nil" -> {node("nil_node", l, %{}), skip1(st)}
      "true" -> {node("true_node", l, %{}), skip1(st)}
      "false" -> {node("false_node", l, %{}), skip1(st)}
      "self" -> {node("self_node", l, %{}), skip1(st)}
      "__FILE__" -> {node("string_node", l, %{"unescaped" => st.label}), skip1(st)}
      "__LINE__" -> {node("integer_node", l, %{"value" => l - st.offset}), skip1(st)}
      "if" -> if_expr(st)
      "unless" -> unless_expr(st)
      k when k in ["while", "until"] -> loop_expr(k, st)
      "case" -> case_expr(st)
      "for" -> for_expr(st)
      "def" -> def_expr(st)
      "class" -> class_expr(st)
      "module" -> module_expr(st)
      "begin" -> begin_expr(st)
      "yield" -> yield_expr(st)
      "super" -> super_expr(st)
      k when k in ["return", "break", "next"] -> jump(k, st)
      k when k in ["redo", "retry"] -> {node("#{k}_node", l, %{}), skip1(st)}
      k when k in ["alias", "undef"] -> alias_expr(k, st)
      _ -> fail(st, "unexpected keyword '#{kw}'")
    end
  end

  defp cond_expr(st), do: without_do(st, &expr_stmt/1)

  defp if_expr(st) do
    l = line(st)
    {c, st} = cond_expr(skip1(st))
    {body, st} = statements(skip_then(st))
    {sub, st} = if_tail(st)
    st = expect(st, :kw, "end")
    {node("if_node", l, %{"predicate" => c, "statements" => stmts(body, l), "subsequent" => sub}), st}
  end

  defp if_tail(st) do
    case peek(st) do
      {:kw, "elsif", l, _} ->
        {c, st} = cond_expr(skip1(st))
        {body, st} = statements(skip_then(st))
        {sub, st} = if_tail(st)
        {node("if_node", l, %{"predicate" => c, "statements" => stmts(body, l), "subsequent" => sub}), st}

      {:kw, "else", l, _} ->
        {body, st} = statements(skip1(st))
        {node("else_node", l, %{"statements" => stmts(body, l)}), st}

      _ ->
        {nil, st}
    end
  end

  defp unless_expr(st) do
    l = line(st)
    {c, st} = cond_expr(skip1(st))
    {body, st} = statements(skip_then(st))

    {els, st} =
      case peek(st) do
        {:kw, "else", el, _} ->
          {b, st} = statements(skip1(st))
          {node("else_node", el, %{"statements" => stmts(b, el)}), st}

        _ ->
          {nil, st}
      end

    st = expect(st, :kw, "end")
    {node("unless_node", l, %{"predicate" => c, "statements" => stmts(body, l), "else_clause" => els}), st}
  end

  defp loop_expr(kw, st) do
    l = line(st)
    {c, st} = cond_expr(skip1(st))
    st = skip_nl(st)
    {_, st} = accept(st, :kw, "do")
    {body, st} = statements(st)
    st = expect(st, :kw, "end")
    {node("#{kw}_node", l, %{"predicate" => c, "statements" => stmts(body, l)}), st}
  end

  defp for_targets(st, acc) do
    {t, st} = mlhs_target(st)
    {more, st} = accept(st, :op, ",")
    if more, do: for_targets(st, [t | acc]), else: {Enum.reverse([t | acc]), st}
  end

  defp for_expr(st) do
    l = line(st)
    {targets, st} = for_targets(skip1(st), [])
    st = expect(st, :kw, "in")
    {coll, st} = cond_expr(st)
    st = skip_nl(st)
    {_, st} = accept(st, :kw, "do")
    {body, st} = statements(st)

    {target, body} =
      case targets do
        [t] ->
          {t, body}

        # `for a, b in pairs`: each one is taken apart in the body
        _ ->
          each = "__for_#{RuBEAM.Fresh.id(l)}"
          {node("local_variable_target_node", l, %{"name" => each}), [multi_write(l, targets, nil, 0, lvar(each, l)) | body]}
      end

    st = expect(st, :kw, "end")
    {node("for_node", l, %{"index" => target, "collection" => coll, "statements" => stmts(body, l)}), st}
  end

  defp case_expr(st) do
    l = line(st)
    st = skip1(st)
    # (not `matched`: the `in` of `case x in 1 then …` is the case's own)
    {subject, st} = if match?({:nl, _, _, _}, peek(st)), do: {nil, st}, else: not_expr(st)
    {subject, st} = if subject, do: and_or(subject, st), else: {nil, st}
    st = skip_nl(st)
    {ins, st} = ins(st, [])
    {whens, st} = whens(st, [])

    {els, st} =
      case peek(st) do
        {:kw, "else", el, _} ->
          {b, st} = statements(skip1(st))
          {node("else_node", el, %{"statements" => stmts(b, el)}), st}

        _ ->
          {nil, st}
      end

    st = expect(st, :kw, "end")

    if ins != [],
      do: {Patterns.case_in(subject, ins, els, l), st},
      else: {node("case_node", l, %{"predicate" => subject, "conditions" => whens, "else_clause" => els}), st}
  end

  defp ins(st, acc) do
    case peek(st) do
      {:kw, "in", l, _} ->
        {p, st} = pattern_top(skip1(st))

        {guard, st} =
          case peek(st) do
            {:kw, "if", _, _} -> expr_stmt(skip1(st))
            {:kw, "unless", _, _} -> (fn {g, st} -> {call(g, "!", nil, nil, l), st} end).(expr_stmt(skip1(st)))
            _ -> {nil, st}
          end

        {body, st} = statements(skip_then(st))
        ins(st, [{p, guard, body, l} | acc])

      _ ->
        {Enum.reverse(acc), st}
    end
  end

  # --- patterns (see RuBEAM.Patterns for what they're read as) ---

  # without its brackets: `in a, *rest`, `in x:, y: 1`
  defp pattern_top(st) do
    case peek(st) do
      {:label, _, _, _} ->
        hash_pattern(nil, st, nil)

      {:op, "**", _, _} ->
        hash_pattern(nil, st, nil)

      {:op, "*", _, _} ->
        array_pattern(nil, st, nil)

      _ ->
        {p, st2} = pattern(st)
        if is?(st2, :op, ","), do: array_pattern(nil, st, nil), else: {p, st2}
    end
  end

  defp pattern(st) do
    {p, st} = pattern_primary(st)
    pattern_more(p, st)
  end

  defp pattern_more(p, st) do
    case peek(st) do
      {:op, "|", _, _} ->
        {q, st} = pattern_primary(skip_nl(skip1(st)))
        pattern_more({:alt, p, q}, st)

      {:op, "=>", _, _} ->
        case peek(skip1(st)) do
          {:ident, n, _, _} -> pattern_more({:bind, p, n}, declare(skip1(skip1(st)), n))
          t -> fail(st, "unexpected #{describe(t)} after '=>' in a pattern")
        end

      _ ->
        {p, st}
    end
  end

  defp pattern_primary(st) do
    case peek(st) do
      {:op, "[", _, _} ->
        array_pattern(nil, skip1(st), "]")

      {:op, "{", _, _} ->
        hash_pattern(nil, skip1(st), "}")

      {:op, "(", _, _} ->
        {p, st} = pattern(skip_nl(skip1(st)))
        {p, expect(skip_nl(st), :op, ")")}

      {:op, "^", _, _} ->
        case peek(skip1(st)) do
          {:op, "(", _, _} ->
            {e, st} = with_do(skip_nl(skip1(skip1(st))), &expr_stmt/1)
            {{:value, e}, expect(skip_nl(st), :op, ")")}

          {:ident, n, l, _} ->
            {{:value, lvar(n, l)}, skip1(skip1(st))}

          _ ->
            {e, st} = primary(skip1(st))
            {{:value, e}, st}
        end

      {:ident, n, _, _} ->
        {{:var, n}, declare(skip1(st), n)}

      {t, _, l, _} = tok when t == :const or tok == {:op, "::", l, true} or tok == {:op, "::", l, false} ->
        {c, st} = pattern_const(st)

        case peek(st) do
          {:op, "(", _, false} -> const_pattern(c, skip1(st), ")")
          {:op, "[", _, false} -> const_pattern(c, skip1(st), "]")
          _ -> pattern_range(c, st)
        end

      {:op, r, l, _} when r in ["..", "..."] ->
        {right, st} = expr(skip1(st), 80)
        {{:value, node("range_node", l, %{"left" => nil, "right" => right, "exclude_end" => r == "..."})}, st}

      _ ->
        {e, st} = expr(st, 80)
        pattern_range(e, st)
    end
  end

  defp pattern_range(left, st) do
    case peek(st) do
      {:op, r, _, _} when r in ["..", "..."] ->
        st = skip1(st)
        {right, st} = if starts_expr?(peek(st)) and not is?(st, :kw, "if") and not is?(st, :kw, "unless"), do: expr(st, 80), else: {nil, st}
        {{:value, node("range_node", left["line"], %{"left" => left, "right" => right, "exclude_end" => r == "..."})}, st}

      _ ->
        {{:value, left}, st}
    end
  end

  defp pattern_const(st) do
    case st.toks do
      [{:op, "::", l, _}, {:const, n, _, _} | rest] -> pattern_const(node("constant_path_node", l, %{"parent" => nil, "name" => n}), %{st | toks: rest})
      [{:const, n, l, _} | rest] -> pattern_const(node("constant_read_node", l, %{"name" => n}), %{st | toks: rest})
    end
  end

  # (`A::B(…)`: the lexer has the last name as a method's)
  defp pattern_const(c, st) do
    case st.toks do
      [{:op, "::", l, _}, {t, n, _, _} | rest] when t in [:const, :ident] -> pattern_const(node("constant_path_node", l, %{"parent" => c, "name" => n}), %{st | toks: rest})
      _ -> {c, st}
    end
  end

  # `Point(x:, y:)`, `Point[x, y]`
  defp const_pattern(c, st, close) do
    case peek(skip_nl(st)) do
      {:label, _, _, _} -> hash_pattern(c, st, close)
      {:op, "**", _, _} -> hash_pattern(c, st, close)
      _ -> array_pattern(c, st, close)
    end
  end

  # close: the bracket that ends it, or nil at the end of the clause
  defp array_pattern(const, st, close) do
    {items, trailing, st} = pattern_items(st, close, [])
    splats = Enum.count(items, &match?({:rest, _}, &1))

    p =
      case {splats, items} do
        # (`in a,` takes the first of any number)
        {0, _} -> {:array, const, items, if(trailing and items != [], do: {:rest, nil}), []}
        {1, _} -> (fn {b, [r | a]} -> {:array, const, b, r, a} end).(Enum.split_while(items, &(not match?({:rest, _}, &1))))
        {2, [{:rest, b} | mid]} -> {:find, const, b, Enum.drop(mid, -1), elem(List.last(mid), 1)}
        _ -> fail(st, "unexpected * in a pattern")
      end

    {p, st}
  end

  defp pattern_items(st, close, acc) do
    st = if close, do: skip_nl(st), else: st

    if pattern_end?(st, close) do
      {Enum.reverse(acc), acc != [], if(close, do: skip1(st), else: st)}
    else
      {p, st} =
        case peek(st) do
          {:op, "*", _, _} ->
            case peek(skip1(st)) do
              {:ident, n, _, _} -> {{:rest, n}, declare(skip1(skip1(st)), n)}
              _ -> {{:rest, nil}, skip1(st)}
            end

          _ ->
            pattern(st)
        end

      {more, st} = accept(if(close, do: skip_nl(st), else: st), :op, ",")

      if more,
        do: pattern_items(st, close, [p | acc]),
        else: {Enum.reverse([p | acc]), false, if(close, do: expect(st, :op, close), else: st)}
    end
  end

  defp pattern_end?(st, nil), do: match?({:nl, _, _, _}, peek(st)) or match?({:eof, _, _, _}, peek(st)) or match?({:kw, k, _, _} when k in ~w(then if unless and or), peek(st)) or term?(st)
  defp pattern_end?(st, close), do: is?(st, :op, close)

  defp hash_pattern(const, st, close), do: hash_pattern(const, st, close, [], nil)

  defp hash_pattern(const, st, close, pairs, rest) do
    st = if close, do: skip_nl(st), else: st

    if pattern_end?(st, close) do
      {{:hash, const, Enum.reverse(pairs), rest}, if(close, do: skip1(st), else: st)}
    else
      {pairs, rest, st} =
        case peek(st) do
          {:op, "**", _, _} ->
            case peek(skip1(st)) do
              {:kw, "nil", _, _} -> {pairs, :none, skip1(skip1(st))}
              {:ident, n, _, _} -> {pairs, {:rest, n}, declare(skip1(skip1(st)), n)}
              t -> fail(st, "unexpected #{describe(t)} after '**' in a pattern")
            end

          {:label, k, _, _} ->
            st = skip1(st)

            if is?(st, :op, ",") or pattern_end?(st, close) or pattern_end?(st, nil) do
              {[{k, nil} | pairs], rest, declare(st, k)}
            else
              {p, st} = pattern(st)
              {[{k, p} | pairs], rest, st}
            end

          t ->
            fail(st, "unexpected #{describe(t)} in a hash pattern")
        end

      {more, st} = accept(if(close, do: skip_nl(st), else: st), :op, ",")

      if more,
        do: hash_pattern(const, st, close, pairs, rest),
        else: {{:hash, const, Enum.reverse(pairs), rest}, if(close, do: expect(st, :op, close), else: st)}
    end
  end

  defp whens(st, acc) do
    case peek(st) do
      {:kw, "when", l, _} ->
        {conds, st} = when_conds(st |> skip1() |> skip_nl(), [])
        {body, st} = statements(skip_then(st))
        whens(st, [node("when_node", l, %{"conditions" => conds, "statements" => stmts(body, l)}) | acc])

      _ ->
        {Enum.reverse(acc), st}
    end
  end

  defp when_conds(st, acc) do
    {c, st} =
      case peek(st) do
        {:op, "*", l, _} ->
          {e, st} = expr(skip1(st), 0)
          {node("splat_node", l, %{"expression" => e}), st}

        _ ->
          without_do(st, &expr(&1, 0))
      end

    {more, st} = accept(st, :op, ",")
    if more, do: when_conds(skip_nl(st), [c | acc]), else: {Enum.reverse([c | acc]), st}
  end

  # a def's body owns its `do`s even as a command argument (`private def x = 1.step do … end`)
  defp def_expr(st), do: with_do(st, &def_expr_body/1)

  defp def_expr_body(st) do
    l = line(st)
    {recv, name, st} = def_name(skip1(st))
    outer_scopes = st.scopes
    st = push_scope(st, :def)

    {params, st} =
      cond do
        is?(st, :op, "(") ->
          {p, st} = param_list(skip1(st), ")")
          {p, expect(skip_nl(st), :op, ")")}

        match?({:nl, _, _, _}, peek(st)) or is?(st, :op, "=") ->
          {nil, st}

        true ->
          param_list(st, :bare)
      end

    {body, st} =
      if is?(st, :op, "=") do
        {e, st} = expr_stmt(skip_nl(skip1(st)))

        {e, st} =
          case peek(st) do
            {:kw, "rescue", _, _} ->
              {r, st} = expr_stmt(skip1(st))
              {node("rescue_modifier_node", e["line"], %{"expression" => e, "rescue_expression" => r}), st}

            _ ->
              {e, st}
          end

        {stmts([e], l), st}
      else
        body_with_rescue(st, l, false)
      end

    # `def f((a, b))`: the parameter's destructuring assignments open the body
    {params, body} =
      case params do
        %{"__destructure" => writes} = p ->
          body =
            case body do
              %{"type" => "statements_node", "body" => b} = n -> %{n | "body" => writes ++ b}
              nil -> stmts(writes, l)
              other -> stmts(writes ++ [other], l)
            end

          {Map.delete(p, "__destructure"), body}

        p ->
          {p, body}
      end

    st = %{st | scopes: outer_scopes}
    fields = %{"name" => name, "receiver" => recv, "parameters" => params, "body" => body}
    fields = if sig = st.sigs[l], do: Map.put(fields, "signature", sig), else: fields

    case recv do
      %{"type" => "__value_singleton", "name" => v} ->
        msg = "singleton methods on a value (def #{v}.#{name}) aren't supported: values have no identity; " <>
                "define the method in a class (or a module the value's class includes)"

        # (the method is kept, in a tuple that no pass walks into: a constant's object can have it, Lower.constant_singletons)
        {node("call_node", l, %{"receiver" => nil, "name" => "raise", "block" => nil, "__value_def" => {v, node("def_node", l, fields)},
                                "arguments" => node("arguments_node", l, %{"arguments" => [
                                  node("constant_read_node", l, %{"name" => "NotImplementedError"}),
                                  node("string_node", l, %{"unescaped" => msg})]})}), st}

      _ ->
        {node("def_node", l, fields), st}
    end
  end

  defp def_name(st) do
    case {peek(st), peek2(st)} do
      {{t, "self", l, _}, {:op, dot, _, _}} when t in [:ident, :kw] and dot in [".", "::"] ->
        st = skip1(skip1(st))
        {_, name, st} = def_name(st)
        {node("self_node", l, %{}), name, st}

      # `def XChar.unicode(s)` inside `module XChar`: the idiom for `def self.unicode`
      {{:const, c, l, _}, {:op, dot, _, _}} when dot in [".", "::"] ->
        st = skip1(skip1(st))
        {_, name, st} = def_name(st)
        {node("self_node", l, %{"const" => c}), name, st}

      # (read whole, and made a raise where it runs: minitest's `def opts.…`
      # mustn't stop a program that never runs it from compiling)
      {{t, v, l, _}, {:op, ".", _, _}} when t in [:ident, :ivar] ->
        st = skip1(skip1(st))
        {_, name, st} = def_name(st)
        {node("__value_singleton", l, %{"name" => v}), name, st}

      # an `=` against the name makes a setter, parameters in parentheses or
      # not (`def name= o`, minitest): Ruby has no endless setter
      {{t, n, _, _}, {:op, "=", _, false}} when t in [:ident, :const, :kw] ->
        {nil, n <> "=", skip1(skip1(st))}

      {{t, n, _, _}, _} when t in [:ident, :const, :kw] ->
        {nil, n, skip1(st)}

      {{:label, n, _, _}, _} ->
        fail(st, "unexpected label #{n}: in def")

      {{:op, "[", _, _}, {:op, "]", _, _}} ->
        st = skip1(skip1(st))
        if match?({:op, "=", _, false}, peek(st)), do: {nil, "[]=", skip1(st)}, else: {nil, "[]", st}

      {{:op, op, _, _}, {:op, "@", _, false}} when op in ["+", "-", "!", "~"] ->
        {nil, op <> "@", skip1(skip1(st))}

      {{:op, op, _, _}, _} when op in @op_methods or op in ["~", "+@", "-@"] ->
        {nil, op, skip1(st)}

      {t, _} ->
        fail(st, "unexpected #{describe(t)} after def")
    end
  end

  # Parameters for def / blocks / lambdas. closer: ")" | "|" | :bare | :lambda
  defp param_list(st, closer) do
    acc = %{req: [], opt: [], rest: nil, post: [], kw: [], kwrest: nil, block: nil, destr: []}
    {acc, st} = params_loop(st, closer, acc)

    empty = acc == %{req: [], opt: [], rest: nil, post: [], kw: [], kwrest: nil, block: nil, destr: []}

    pn =
      if empty,
        do: nil,
        else:
          node("parameters_node", line(st), %{
            "requireds" => Enum.reverse(acc.req),
            "optionals" => Enum.reverse(acc.opt),
            "rest" => acc.rest,
            "posts" => Enum.reverse(acc.post),
            "keywords" => Enum.reverse(acc.kw),
            "keyword_rest" => acc.kwrest,
            "block" => acc.block
          })
          |> then(fn pn -> if acc.destr == [], do: pn, else: Map.put(pn, "__destructure", Enum.reverse(acc.destr)) end)

    {pn, st}
  end

  defp params_done?(st, closer) do
    case closer do
      c when c in [")", "|"] -> is?(skip_nl(st), :op, c)
      :bare -> match?({:nl, _, _, _}, peek(st)) or is?(st, :op, "=")
      :lambda -> is?(st, :op, "{") or is?(st, :kw, "do")
    end
  end

  defp params_loop(st, closer, acc) do
    st = if closer in [")", "|"], do: skip_nl(st), else: st

    if params_done?(st, closer) do
      {acc, st}
    else
      {acc, st} = param(st, closer, acc)
      {more, st} = accept(st, :op, ",")

      cond do
        # `|a, |` is `|a, *|`: the first of the values
        more and closer == "|" and params_done?(st, closer) and acc.rest == nil ->
          {name, st} = anon_name(st, "__anon_rest")
          {%{acc | rest: node("rest_parameter_node", line(st), %{"name" => name})}, st}

        more -> params_loop(st, closer, acc)
        true -> {acc, st}
      end
    end
  end

  defp default_bp("|"), do: 80
  defp default_bp(_), do: 0

  defp param(st, closer, acc) do
    case peek(st) do
      {:ident, n, l, _} ->
        st = declare(skip1(st), n)

        cond do
          is?(st, :op, "=") ->
            {v, st} = expr(skip_nl(skip1(st)), default_bp(closer))
            {%{acc | opt: [node("optional_parameter_node", l, %{"name" => n, "value" => v}) | acc.opt]}, st}

          acc.rest != nil or acc.opt != [] ->
            {%{acc | post: [node("required_parameter_node", l, %{"name" => unused_name(n, acc)}) | acc.post]}, st}

          true ->
            {%{acc | req: [node("required_parameter_node", l, %{"name" => unused_name(n, acc)}) | acc.req]}, st}
        end

      # anonymous `*` / `**` get hidden names that a bare `*` / `**` argument reads
      {:op, "*", l, _} ->
        {name, st} = anon_name(skip1(st), "__anon_rest")
        {%{acc | rest: node("rest_parameter_node", l, %{"name" => name})}, st}

      {:op, "**", l, _} ->
        {name, st} = anon_name(skip1(st), "__anon_kwrest")

        # `**nil`: a hidden **, which must be empty
        if name == nil do
          kwrest = node("keyword_rest_parameter_node", l, %{"name" => "__nokey"})
          {%{acc | kwrest: kwrest, destr: [no_keywords(l) | acc.destr]}, declare(skip1(st), "__nokey")}
        else
          {%{acc | kwrest: node("keyword_rest_parameter_node", l, %{"name" => name})}, st}
        end

      {:op, "&", l, _} ->
        st = skip1(st)

        # `&nil`: a hidden block, which mustn't be given
        if is?(st, :kw, "nil") do
          {%{acc | block: node("block_parameter_node", l, %{"name" => "__noblock"}), destr: [no_block(l) | acc.destr]}, declare(skip1(st), "__noblock")}
        else
          {name, st} = opt_name(st)
          {%{acc | block: node("block_parameter_node", l, %{"name" => name})}, st}
        end

      {:label, n, l, _} ->
        st = declare(skip1(st), n)

        if is?(st, :op, ",") or params_done?(st, closer) do
          {%{acc | kw: [node("required_keyword_parameter_node", l, %{"name" => n}) | acc.kw]}, st}
        else
          {v, st} = expr(st, default_bp(closer))
          {%{acc | kw: [node("optional_keyword_parameter_node", l, %{"name" => n, "value" => v}) | acc.kw]}, st}
        end

      # |(a, b), c|: a hidden parameter, destructured at the top of the body
      {:op, "(", l, _} ->
        {tmp, writes, st} = destructure_param(st, l)
        param_node = node("required_parameter_node", l, %{"name" => tmp})
        acc = if acc.rest != nil or acc.opt != [], do: %{acc | post: [param_node | acc.post]}, else: %{acc | req: [param_node | acc.req]}
        {%{acc | destr: Enum.reverse(writes) ++ acc.destr}, st}

      # `def f(a, ...)`: hidden *rest, **kw and &block that `g(...)` passes on
      {:op, "...", l, _} ->
        st = st |> skip1() |> declare("__fwd_rest") |> declare("__fwd_kw") |> declare("__fwd_blk")

        {%{
           acc
           | rest: node("rest_parameter_node", l, %{"name" => "__fwd_rest"}),
             kwrest: node("keyword_rest_parameter_node", l, %{"name" => "__fwd_kw"}),
             block: node("block_parameter_node", l, %{"name" => "__fwd_blk"})
         }, st}

      t ->
        fail(st, "unexpected #{describe(t)} in parameter list")
    end
  end

  defp no_keywords(l) do
    %{"statements" => %{"body" => [_, check]}} =
      parse_string!("__nokey = nil\nraise ArgumentError, 'no keywords accepted' unless __nokey.empty?")

    at_line(check, l)
  end

  defp no_block(l) do
    %{"statements" => %{"body" => [_, check]}} =
      parse_string!("__noblock = nil\nraise ArgumentError, 'no block accepted' if __noblock")

    at_line(check, l)
  end

  defp at_line(%{} = n, l), do: Map.new(n, fn {k, v} -> {k, if(k == "line", do: l, else: at_line(v, l))} end)
  defp at_line(ns, l) when is_list(ns), do: Enum.map(ns, &at_line(&1, l))
  defp at_line(x, _), do: x

  # `(a, *b, (c, d))` at the current "(" -> {hidden name, [multi_write], st}
  defp destructure_param(st, l) do
    tmp = "__destructure_#{RuBEAM.Fresh.id(l)}"
    st = declare(skip1(st), tmp)
    {lefts, rest, nested, st} = destructure_targets(skip_nl(st), [], nil, [])
    st = expect(skip_nl(st), :op, ")")
    value = node("local_variable_read_node", l, %{"name" => tmp})
    write = multi_write(l, lefts, rest, 0, value)
    {tmp, [write | nested], st}
  end

  defp destructure_targets(st, acc, rest, nested) do
    {acc, rest, nested, st} =
      case peek(st) do
        {:ident, n, l, _} ->
          {[node("local_variable_target_node", l, %{"name" => n}) | acc], rest, nested, declare(skip1(st), n)}

        {:op, "*", l, _} ->
          {n, st} = opt_name(skip1(st))
          target = if n, do: node("local_variable_target_node", l, %{"name" => n})
          {acc, {node("splat_node", l, %{"expression" => target}), length(acc)}, nested, st}

        {:op, "(", l, _} ->
          {tmp, writes, st} = destructure_param(st, l)
          {[node("local_variable_target_node", l, %{"name" => tmp}) | acc], rest, nested ++ writes, st}

        t ->
          fail(st, "unexpected #{describe(t)} in a destructuring parameter")
      end

    {more, st} = accept(skip_nl(st), :op, ",")
    if more, do: destructure_targets(skip_nl(st), acc, rest, nested), else: {Enum.reverse(acc), rest, nested, st}
  end

  # a block body with its parameters' destructuring assignments first
  defp destructured_body({:explicit, %{"__destructure" => writes}, _}, body, l) do
    case body do
      nil -> stmts(writes, l)
      %{"type" => "statements_node", "body" => b} = n -> %{n | "body" => writes ++ b}
      other -> stmts(writes ++ [other], l)
    end
  end

  defp destructured_body(_, body, _l), do: body

  defp anon_name(st, hidden) do
    case opt_name(st) do
      {nil, st} -> if(is?(st, :kw, "nil"), do: {nil, st}, else: {hidden, declare(st, hidden)})
      found -> found
    end
  end

  defp lvar(name, l), do: node("local_variable_read_node", l, %{"name" => name})

  defp opt_name(st) do
    case peek(st) do
      {:ident, n, _, _} -> {n, declare(skip1(st), n)}
      _ -> {nil, st}
    end
  end

  # body ... [rescue ...]* [else ...] [ensure ...] end
  defp body_with_rescue(st, l, force_begin) do
    {body, st} = statements(st)
    {resc, st} = rescue_clauses(st)

    {els, st} =
      case peek(st) do
        {:kw, "else", el, _} ->
          {b, st} = statements(skip1(st))
          {node("else_node", el, %{"statements" => stmts(b, el)}), st}

        _ ->
          {nil, st}
      end

    {ens, st} =
      case peek(st) do
        {:kw, "ensure", el, _} ->
          {b, st} = statements(skip1(st))
          {node("ensure_node", el, %{"statements" => stmts(b, el)}), st}

        _ ->
          {nil, st}
      end

    st = expect(st, :kw, "end")

    if force_begin or resc != nil or els != nil or ens != nil do
      {node("begin_node", l, %{
         "statements" => stmts(body, l),
         "rescue_clause" => resc,
         "else_clause" => els,
         "ensure_clause" => ens
       }), st}
    else
      {stmts(body, l), st}
    end
  end

  defp rescue_clauses(st) do
    case peek(st) do
      {:kw, "rescue", l, _} ->
        st = skip1(st)

        {excs, st} =
          if match?({:nl, _, _, _}, peek(st)) or is?(st, :kw, "then") or is?(st, :op, "=>"),
            do: {[], st},
            else: exc_list(st, [])

        {ref, st} =
          if is?(st, :op, "=>") do
            mlhs_target(skip1(st))
          else
            {nil, st}
          end

        {body, st} = statements(skip_then(st))
        {sub, st} = rescue_clauses(st)

        {node("rescue_node", l, %{
           "exceptions" => excs,
           "reference" => ref,
           "statements" => stmts(body, l),
           "subsequent" => sub
         }), st}

      _ ->
        {nil, st}
    end
  end

  defp exc_list(st, acc) do
    {e, st} =
      case peek(st) do
        {:op, "*", l, _} ->
          {x, st} = expr(skip1(st), 0)
          {node("splat_node", l, %{"expression" => x}), st}

        _ ->
          expr(st, 0)
      end

    {more, st} = accept(st, :op, ",")
    if more, do: exc_list(skip_nl(st), [e | acc]), else: {Enum.reverse([e | acc]), st}
  end

  defp class_expr(st) do
    l = line(st)
    st = skip1(st)

    if is?(st, :op, "<<") do
      {target, st} = expr(skip1(st), 0)
      outer = st.scopes
      {body, st} = body_with_rescue(push_scope(st, :class), l, false)
      {node("singleton_class_node", l, %{"expression" => target, "body" => body}), %{st | scopes: outer}}
    else
      {cpath, name, st} = const_path(st)

      {sup, st} =
        if is?(st, :op, "<"), do: expr(skip1(st), 0), else: {nil, st}

      outer = st.scopes
      {body, st} = body_with_rescue(push_scope(st, :class), l, false)

      # (__keyword: its body sees no locals from outside, as `X = Class.new do … end`'s does)
      {node("class_node", l, %{"constant_path" => cpath, "name" => name, "superclass" => sup, "body" => body, "__keyword" => true}),
       %{st | scopes: outer}}
    end
  end

  defp module_expr(st) do
    l = line(st)
    {cpath, name, st} = const_path(skip1(st))
    outer = st.scopes
    {body, st} = body_with_rescue(push_scope(st, :class), l, false)
    {node("module_node", l, %{"constant_path" => cpath, "name" => name, "body" => body, "__keyword" => true}), %{st | scopes: outer}}
  end

  # `module ::Kernel`, `class ::A::B` inside another module: top-level (the
  # root as Prism has it, a path with no parent)
  defp const_path(%{toks: [{:op, "::", _, _}, {:const, n, l, _} | _]} = st),
    do: const_path_rest(node("constant_path_node", l, %{"parent" => nil, "name" => n}), n, skip1(skip1(st)))

  defp const_path(st) do
    case peek(st) do
      {:const, n, l, _} -> const_path_rest(node("constant_read_node", l, %{"name" => n}), n, skip1(st))
      t -> fail(st, "expected a constant name, found #{describe(t)}")
    end
  end

  defp const_path_rest(path, name, st) do
    case {peek(st), peek2(st)} do
      {{:op, "::", _, _}, {:const, n, _, _}} ->
        const_path_rest(node("constant_path_node", path["line"], %{"parent" => path, "name" => n}), n, skip1(skip1(st)))

      _ ->
        {path, name, st}
    end
  end

  defp begin_expr(st) do
    l = line(st)
    body_with_rescue(skip1(st), l, true)
  end

  defp yield_expr(st) do
    l = line(st)
    st = skip1(st)

    cond do
      match?({:op, "(", _, false}, peek(st)) ->
        {args, _, st} = paren_args(st)
        {node("yield_node", l, %{"arguments" => args_node(args)}), st}

      cmd_start?(st) ->
        {args, _, st} = command_args(st)
        {node("yield_node", l, %{"arguments" => args_node(args)}), st}

      true ->
        {node("yield_node", l, %{"arguments" => nil}), st}
    end
  end

  defp super_expr(st) do
    l = line(st)
    st = skip1(st)

    cond do
      match?({:op, "(", _, false}, peek(st)) ->
        {args, blk, st} = paren_args(st)
        {node("super_node", l, %{"arguments" => args_node(args), "block" => blk}), st}

      cmd_start?(st) ->
        {args, blk, st} = command_args(st)
        {node("super_node", l, %{"arguments" => args_node(args), "block" => blk}), st}

      true ->
        {node("forwarding_super_node", l, %{"block" => nil}), st}
    end
  end

  defp jump(kw, st) do
    l = line(st)
    st = skip1(st)
    tok = peek(st)

    modifier = match?({:kw, k, _, _} when k in ~w(if unless while until rescue and or), tok)

    if starts_expr?(tok) and not modifier do
      # `return proc do ... end`: return/break/next aren't methods, so a do-block
      # belongs to the call in the argument
      {args, _, st} = with_do(st, &arg_list(&1, :command))
      {node("#{kw}_node", l, %{"arguments" => args_node(args)}), st}
    else
      {node("#{kw}_node", l, %{"arguments" => nil}), st}
    end
  end

  defp alias_expr(kw, st) do
    l = line(st)
    st = skip1(st)
    {a, st} = alias_name(st)
    {b, st} = if kw == "alias", do: alias_name(st), else: {nil, st}
    # the lexer joins a line ending in an operator (`alias eq ==`) to the next
    # one; here the operator is a name, so the line break ends the statement
    st =
      case peek(st) do
        {t, _, l2, _} when t not in [:nl, :eof] and l2 > l -> %{st | toks: [{:nl, nil, l, false} | st.toks]}
        _ -> st
      end

    n = node("#{kw}_node", l, %{"new_name" => a, "old_name" => b})

    # `undef a, b`: one for each
    if kw == "undef" and is?(st, :op, ",") do
      {more, st} = alias_expr(kw, st)
      {Map.put(more, "names", [a | more["names"] || [more["new_name"]]]), st}
    else
      {n, st}
    end
  end

  # a method name, including a setter's `=` written against it (`alias x= y=`)
  defp alias_name(st) do
    case peek(st) do
      # operator method names: [] []= == + -@ <=> ...
      {:op, "[", _, _} ->
        st = expect(skip1(st), :op, "]")

        case peek(st) do
          {:op, "=", _, false} -> {"[]=", skip1(st)}
          _ -> {"[]", st}
        end

      {:op, op, _, _} when op in ~w(+ - ! ~) ->
        case peek(skip1(st)) do
          {:op, "@", _, false} -> {op <> "@", skip1(skip1(st))}
          _ -> {op, skip1(st)}
        end

      {:op, op, _, _} ->
        {op, skip1(st)}

      _ ->
        alias_ident(st)
    end
  end

  defp alias_ident(st) do
    name = elem(peek(st), 1)
    st = skip1(st)

    case peek(st) do
      {:op, "=", _, false} -> {name <> "=", skip1(st)}
      _ -> {name, st}
    end
  end

  # ===================================================================
  # Blocks & lambdas
  # ===================================================================

  defp brace_block(st) do
    l = line(st)
    st = push_scope(skip1(st), :block)
    {params, st} = block_params(st)
    {body, st} = with_do(st, &statements/1)
    st = expect(skip_nl(st), :op, "}")
    {sc, st} = pop_scope(st)
    {node("block_node", l, %{"parameters" => finalize_params(params, sc, l), "body" => destructured_body(params, stmts(body, l), l)}) |> own_names(params, st) |> own_vars(sc, st), st}
  end

  defp do_block(st) do
    l = line(st)
    st = push_scope(skip1(st), :block)
    st = skip_nl(st)
    {params, st} = block_params(st)
    {body, st} = with_do(st, &body_with_rescue(&1, l, false))
    {sc, st} = pop_scope(st)
    {node("block_node", l, %{"parameters" => finalize_params(params, sc, l), "body" => destructured_body(params, body, l)}) |> own_names(params, st) |> own_vars(sc, st), st}
  end

  defp block_params(st) do
    case peek(st) do
      {:op, "||", l, _} ->
        {{:explicit, nil, l}, mark_explicit(skip1(st))}

      {:op, "|", l, _} ->
        st = mark_explicit(skip1(st))
        {pn, st} = param_list(st, "|")
        {{:explicit, pn, l}, expect(skip_nl(st), :op, "|")}

      _ ->
        {:none, st}
    end
  end

  # The variables that are the block's: those not there outside it so far. (One of
  # the same name assigned after the block is another.)
  defp own_vars(blk, sc, st) do
    case Enum.reject(sc.vars, &local?(st, &1)) do
      [] -> blk
      own -> Map.put(blk, "own", own)
    end
  end

  # Parameters that become assignments in the block's body (destructured ones,
  # and those after a splat) would assign an outer variable of the same name:
  # they get names of their own then.
  defp own_names(blk, {:explicit, %{} = pn, _}, st) do
    names = for(%{"name" => n} <- pn["posts"], do: n) ++ Enum.flat_map(pn["__destructure"] || [], &target_names/1)

    case Enum.filter(names, &local?(st, &1)) do
      [] -> blk
      shadowing -> rename(blk, Map.new(shadowing, &{&1, "#{&1}__own#{RuBEAM.Fresh.id(blk["line"])}"}))
    end
  end

  defp own_names(blk, _, _), do: blk

  defp target_names(%{"lefts" => lefts, "rest" => rest}),
    do: for(%{"type" => "local_variable_target_node", "name" => n} <- [rest && rest["expression"] | lefts], do: n)

  # (no_keywords)
  defp target_names(_), do: []

  defp rename(n, names) when map_size(names) == 0, do: n
  defp rename(l, names) when is_list(l), do: Enum.map(l, &rename(&1, names))
  defp rename(%{"type" => t} = n, _) when t in ["def_node", "class_node", "module_node", "singleton_class_node"], do: n

  # (a nested block's keyword keeps its name, and is another variable)
  defp rename(%{"type" => t, "parameters" => %{"parameters" => %{"keywords" => [_ | _] = kws}}} = n, names) when t in ["block_node", "lambda_node"],
    do: rename_all(n, Map.drop(names, Enum.map(kws, & &1["name"])))

  defp rename(%{"type" => "local_variable_" <> _, "name" => v} = n, names), do: rename_all(%{n | "name" => Map.get(names, v, v)}, names)

  defp rename(%{"type" => t, "name" => v} = n, names) when t in ["required_parameter_node", "optional_parameter_node", "rest_parameter_node", "keyword_rest_parameter_node", "block_parameter_node"],
    do: rename_all(%{n | "name" => Map.get(names, v, v)}, names)

  defp rename(%{} = n, names), do: rename_all(n, names)
  defp rename(t, names) when is_tuple(t), do: t |> Tuple.to_list() |> rename(names) |> List.to_tuple()
  defp rename(x, _), do: x

  defp rename_all(n, names) when map_size(names) == 0, do: n
  defp rename_all(n, names), do: Map.new(n, fn {k, v} -> {k, rename(v, names)} end)

  defp mark_explicit(st), do: update_scope(st, &%{&1 | explicit: true})

  defp finalize_params({:explicit, pn, l}, _sc, _), do: node("block_parameters_node", l, %{"parameters" => pn})
  defp finalize_params(:none, %{it: true}, l), do: node("it_parameters_node", l, %{})
  defp finalize_params(:none, %{numbered: n}, l) when n > 0, do: node("numbered_parameters_node", l, %{"maximum" => n})
  defp finalize_params(:none, _, _), do: nil

  defp lambda(st) do
    l = line(st)
    st = push_scope(skip1(st), :block)

    {params, st} =
      cond do
        is?(st, :op, "(") ->
          st = mark_explicit(skip1(st))
          {pn, st} = param_list(st, ")")
          {{:explicit, pn, l}, expect(skip_nl(st), :op, ")")}

        is?(st, :op, "{") or is?(st, :kw, "do") ->
          {:none, st}

        true ->
          st = mark_explicit(st)
          {pn, st} = param_list(st, :lambda)
          {{:explicit, pn, l}, st}
      end

    {body, st} =
      case peek(st) do
        {:op, "{", _, _} ->
          {b, st} = with_do(skip1(st), &statements/1)
          {stmts(b, l), expect(skip_nl(st), :op, "}")}

        {:kw, "do", _, _} ->
          with_do(skip1(st), &body_with_rescue(&1, l, false))

        t ->
          fail(st, "expected lambda body, found #{describe(t)}")
      end

    {sc, st} = pop_scope(st)
    {node("lambda_node", l, %{"parameters" => finalize_params(params, sc, l), "body" => destructured_body(params, body, l)}) |> own_names(params, st) |> own_vars(sc, st), st}
  end

  # $1.. and $& $` $' $+ are match references in Prism, not globals
  defp gvar_node("$" <> rest = v, l) do
    cond do
      rest =~ ~r/^[1-9][0-9]*$/ -> node("numbered_reference_read_node", l, %{"number" => String.to_integer(rest)})
      rest in ["&", "`", "'", "+"] -> node("back_reference_read_node", l, %{"name" => v})
      true -> node("global_variable_read_node", l, %{"name" => v})
    end
  end

end
