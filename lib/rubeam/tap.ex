defmodule RuBEAM.Tap do
  @moduledoc """
  `x.tap { |o| o.name = n }` is `x.__rubeam_tap { |o| o.name = n; o }` (RuBEAM.Desugar): with value semantics the object
  that the block leaves in its parameter is the result. (`__rubeam_tap` is Ruby's `yield_self`, by a name no class has.)

  With several parameters, as Rack's middleware has them (`app.call(env).tap { |status, headers, body| … }`), they are the
  elements of an Array, and what the block leaves in them goes back into it (`RuBEAM.Native.Tap.back`).

  A parameter that the block assigns is another object from then on. What it was is kept as the assignment runs.
  """
  alias RuBEAM.Fresh

  # results that are an object of their own, also when they're equal to what the parameter was: always, and a core class's
  @always ~w(dup clone new)
  @copies ~w(+ - * | & map collect flat_map select filter reject sort sort_by uniq compact flatten reverse except slice
             transform_values transform_keys strip sub gsub upcase downcase merge)
  @literals ~w(array_node hash_node string_node interpolated_string_node)

  @doc "the call that `call`, a `tap` with a block, stands for; nil: it stays a `tap`"
  def rewrite(%{"block" => %{"parameters" => ps} = blk, "line" => l} = call) do
    with %{} = ps <- parameters(ps, l), {one?, shape} <- shape(ps) do
      names = names(shape)
      {opening, body} = split(blk["body"], ps)
      {kept, body} = keep(body, names, l)
      read = fn n -> if k = kept[n], do: either(undef?(k, l), read(n, l), read(k, l), l), else: read(n, l) end
      unset = for {_, k} <- kept, do: write(k, kernel("__rubeam_undef", nil, l), l)
      then = fn call, left ->
        body = opening ++ unset ++ next_giving(body, left) ++ [left]
        %{call | "name" => "__rubeam_tap", "block" => blk |> Map.put("parameters", ps) |> Map.put("body", statements(body, l))}
      end

      case {one?, shape} do
        {true, [n]} when is_binary(n) -> then.(call, read.(n))
        _ -> several(call, one?, shape, read, then, l)
      end
    else
      _ -> nil
    end
  end

  # (a class's own `tap` is called as it's written)
  defp several(call, one?, shape, read, then, l) do
    held = "__tap_#{Fresh.id(l)}"
    on = %{call | "receiver" => read(held, l)}
    values = if one?, do: hd(array(shape, read, l)["elements"]), else: array(shape, read, l)
    flat = if one?, do: hd(shape), else: shape
    left = native("back", [kernel("__rubeam_env", nil, l), read(held, l), values, array(flat, fn _ -> %{"type" => "nil_node", "line" => l} end, l)], l)
    own = native("own?", [kernel("__rubeam_env", nil, l), read(held, l)], l)

    parens([write(held, call["receiver"], l), either(own, Map.put(on, "__as_written", true), then.(on, left), l)], l)
  end

  defp parameters(%{"type" => "numbered_parameters_node", "maximum" => n}, l) do
    %{"type" => "block_parameters_node", "line" => l,
      "parameters" => %{"type" => "parameters_node", "line" => l, "optionals" => [], "rest" => nil, "posts" => [], "keywords" => [],
                        "keyword_rest" => nil, "block" => nil,
                        "requireds" => for(i <- 1..n, do: %{"type" => "required_parameter_node", "name" => "_#{i}", "line" => l})}}
  end

  defp parameters(%{"parameters" => %{"requireds" => _}} = ps, _), do: ps
  defp parameters(_, _), do: nil

  # {is the object itself the only parameter?, the parameters' names, a list for `(a, b)`}. (Those after a splat or an
  # optional one aren't there: docs/limits.md)
  defp shape(%{"parameters" => ps}) do
    inner = for %{"value" => %{"name" => tmp}} = w <- ps["__destructure"] || [], into: %{}, do: {tmp, before_splat(w)}

    case Enum.map(ps["requireds"] ++ ps["optionals"], &named(&1["name"], inner)) do
      [] -> nil
      [_] = one -> {ps["rest"] == nil and ps["posts"] == [], one}
      all -> {false, all}
    end
  end

  defp before_splat(%{"lefts" => lefts} = w), do: Enum.drop(lefts, -(w["after_rest"] || 0))

  defp named(n, inner) do
    case inner do
      %{^n => lefts} -> Enum.map(lefts, &named(&1["name"], inner))
      _ -> n
    end
  end

  defp names(shape), do: shape |> List.flatten() |> MapSet.new()

  defp array(shape, leaf, l) do
    %{"type" => "array_node", "line" => l, "elements" => Enum.map(shape, &if(is_list(&1), do: array(&1, leaf, l), else: leaf.(&1)))}
  end

  # (the parser opens the body with the assignments of `(a, b)`)
  defp split(nil, _), do: {[], []}
  defp split(%{"type" => "statements_node", "body" => b}, %{"parameters" => ps}), do: Enum.split(b, length(ps["__destructure"] || []))
  defp split(body, _), do: {[], [body]}

  ## Keeping what a parameter was

  defp keep(body, names, l) do
    assigned = for n <- names, assigns?(body, n), into: %{}, do: {n, "__tap_#{Fresh.id(l)}_#{n}"}
    {assigned, if(assigned == %{}, do: body, else: Enum.flat_map(body, &statement(&1, assigned)))}
  end

  defp assigns?(%{"type" => "local_variable_" <> how, "name" => n} = w, n), do: how != "read_node" or assigns?(Map.values(w), n)
  defp assigns?(%{"type" => t}, _) when t in ["def_node", "class_node", "module_node", "singleton_class_node"], do: false
  defp assigns?(%{"type" => _} = w, n), do: not own?(w, n) and assigns?(Map.values(w), n)
  defp assigns?(l, n) when is_list(l), do: Enum.any?(l, &assigns?(&1, n))
  defp assigns?(_, _), do: false

  defp own?(w, n), do: n in own(w)

  # the names that are a block's own
  defp own(%{"type" => t, "parameters" => ps} = b) when t in ["block_node", "lambda_node"], do: (b["own"] || []) ++ parameter_names(ps)
  defp own(_), do: []

  defp parameter_names(%{"type" => "multi_write_node", "lefts" => lefts}), do: for(%{"name" => n} <- lefts, do: n)
  defp parameter_names(%{"type" => t, "name" => n}) when is_binary(n) and t != "local_variable_read_node", do: [n]
  defp parameter_names(%{} = ps) when not is_struct(ps), do: ps |> Map.values() |> parameter_names()
  defp parameter_names(l) when is_list(l), do: Enum.flat_map(l, &parameter_names/1)
  defp parameter_names(_), do: []

  defp statement(st, kept) do
    # (`in {k: a}`: kept before the whole of it)
    for({n, k} <- kept, targets?(st, n), do: keep_now(n, k, st["line"])) ++ [kept(st, kept)]
  end

  defp targets?(%{"type" => "local_variable_target_node", "name" => n}, n), do: true
  defp targets?(%{"type" => "multi_write_node", "value" => v}, n), do: targets?(v, n)
  defp targets?(%{"type" => "rescue_node"} = r, n), do: targets?(Map.values(%{r | "reference" => nil}), n)
  defp targets?(%{"type" => "for_node"} = f, n), do: targets?(Map.values(%{f | "index" => nil}), n)
  defp targets?(%{"type" => t}, _) when t in ["statements_node", "def_node", "class_node", "module_node", "singleton_class_node"], do: false
  defp targets?(%{"type" => _} = w, n), do: not own?(w, n) and targets?(Map.values(w), n)
  defp targets?(l, n) when is_list(l), do: Enum.any?(l, &targets?(&1, n))
  defp targets?(_, _), do: false

  defp kept(%{"type" => "statements_node", "body" => b} = n, kept), do: %{n | "body" => Enum.flat_map(b, &statement(&1, kept))}
  defp kept(%{"type" => t} = n, _) when t in ["def_node", "class_node", "module_node", "singleton_class_node"], do: n

  # `h = h.dup if h.frozen?`: what isn't frozen says it is too, so the copy stands for the object
  defp kept(%{"type" => "if_node", "subsequent" => nil, "statements" => %{"body" => [%{"type" => "local_variable_write_node", "name" => n, "value" =>
                %{"name" => copy, "receiver" => %{"type" => "local_variable_read_node", "name" => n}}}]},
              "predicate" => %{"name" => "frozen?", "receiver" => %{"type" => "local_variable_read_node", "name" => n}}} = i, kept)
       when is_map_key(kept, n) and copy in ["dup", "clone"],
       do: i

  defp kept(%{"type" => "local_variable_write_node", "name" => n, "value" => v, "line" => l} = w, kept) when is_map_key(kept, n) do
    new = "__tap_new_#{Fresh.id(l)}"
    now = keep_now(n, kept[n], l)
    write = &parens([write(new, kept(v, kept), l), &1, %{w | "value" => read(new, l)}], l)

    cond do
      # (a `tap` gives the object as it left it: what it's called on isn't changed here)
      tap_of?(v, n) -> %{w | "value" => kept(v, kept)}
      copy?(v, @always) -> write.(now)
      # (a class of the program's may have a `map` that gives self, as a Set's `merge` does)
      copy?(v, @copies) -> write.(either(native("same_object?", [read(new, l), read(n, l)], l), nil, now, l))
      # `c = c.add(1)`, `h = h || {}`: when it's what the parameter has become by now, it's that object still
      true -> write.(either(native("same?", [read(new, l), read(n, l)], l), nil, now, l))
    end
  end

  # `a, b = v`, `rescue => a`, `for a in v`: into other names, and from those as one by one
  defp kept(%{"type" => "multi_write_node", "line" => l} = w, kept) do
    value = "__tap_value_#{Fresh.id(l)}"

    case renamed(Map.drop(w, ["value"]), kept, l) do
      {_, []} -> each(w, kept)
      {targets, writes} ->
        parens([write(value, kept(w["value"], kept), l), targets |> each(kept) |> Map.put("value", read(value, l))] ++ kept(writes, kept) ++ [read(value, l)], l)
    end
  end

  defp kept(%{"type" => "rescue_node"} = r, kept), do: opened(r, "reference", kept)
  defp kept(%{"type" => "for_node"} = f, kept), do: opened(f, "index", kept)

  defp kept(%{"type" => "local_variable_operator_write_node", "name" => n, "value" => v, "line" => l} = w, kept) when is_map_key(kept, n),
    do: kept(write(n, call(read(n, l), w["binary_operator"], [v], l), l), kept)

  defp kept(%{"type" => "local_variable_or_write_node", "name" => n, "value" => v, "line" => l}, kept) when is_map_key(kept, n),
    do: %{"type" => "or_node", "line" => l, "left" => read(n, l), "right" => kept(write(n, v, l), kept)}

  defp kept(%{"type" => "local_variable_and_write_node", "name" => n, "value" => v, "line" => l}, kept) when is_map_key(kept, n),
    do: %{"type" => "and_node", "line" => l, "left" => read(n, l), "right" => kept(write(n, v, l), kept)}

  defp kept(%{} = n, kept) when not is_struct(n), do: each(n, Map.drop(kept, own(n)))
  defp kept(l, kept) when is_list(l), do: Enum.map(l, &kept(&1, kept))
  defp kept(x, _), do: x

  defp each(n, kept), do: Map.new(n, fn {k, v} -> {k, kept(v, kept)} end)

  defp opened(n, target, kept) do
    l = n["line"]
    {to, writes} = renamed(n[target], kept, l)
    body = (n["statements"] && n["statements"]["body"]) || []
    each(if(writes == [], do: n, else: %{n | target => to, "statements" => statements(writes ++ body, l)}), kept)
  end

  # {the targets with a name of their own for each parameter, the parameters' assignments from those}
  defp renamed(targets, kept, l) do
    to = for {n, _} <- kept, targets?(if(targets["type"] == "multi_write_node", do: Map.values(targets), else: targets), n), do: {n, "__tap_to_#{Fresh.id(l)}_#{n}"}
    {rename(targets, Map.new(to)), for({n, t} <- to, do: write(n, read(t, l), l))}
  end

  defp rename(%{"type" => "local_variable_target_node", "name" => n} = t, to), do: %{t | "name" => to[n] || n}
  defp rename(%{} = n, to) when not is_struct(n), do: Map.new(n, fn {k, v} -> {k, rename(v, to)} end)
  defp rename(l, to) when is_list(l), do: Enum.map(l, &rename(&1, to))
  defp rename(x, _), do: x

  defp keep_now(n, k, l), do: either(undef?(k, l), write(k, read(n, l), l), nil, l)

  defp tap_of?(%{"type" => "call_node", "name" => "tap", "receiver" => %{} = r, "block" => b}, n),
    do: not breaks?(b["body"]) and (match?(%{"type" => "local_variable_read_node", "name" => ^n}, r) or tap_of?(r, n))

  defp tap_of?(_, _), do: false

  defp breaks?(%{"type" => "break_node"}), do: true
  defp breaks?(%{} = n) when not is_struct(n), do: Enum.any?(n, fn {_, v} -> breaks?(v) end)
  defp breaks?(l) when is_list(l), do: Enum.any?(l, &breaks?/1)
  defp breaks?(_), do: false

  defp copy?(%{"type" => t}, _) when t in @literals, do: true
  defp copy?(%{"type" => "call_node", "name" => m, "receiver" => %{}}, names), do: m in names
  defp copy?(_, _), do: false

  ## `next` ends the block: with what the parameters are then

  defp next_giving(%{"type" => "next_node", "line" => l} = n, left),
    do: %{n | "arguments" => arguments([parens(given(n["arguments"], l) ++ [left], l)], l)}

  defp next_giving(%{"type" => t} = n, _) when t in ["block_node", "lambda_node", "def_node", "while_node", "until_node", "for_node"], do: n
  defp next_giving(%{} = n, left) when not is_struct(n), do: Map.new(n, fn {k, v} -> {k, next_giving(v, left)} end)
  defp next_giving(l, left) when is_list(l), do: Enum.map(l, &next_giving(&1, left))
  defp next_giving(x, _), do: x

  defp given(%{"arguments" => [%{"type" => t} = v]}, _) when t != "splat_node", do: [v]
  defp given(%{"arguments" => vs}, l), do: [%{"type" => "array_node", "elements" => vs, "line" => l}]
  defp given(nil, _), do: []

  ## Nodes

  defp read(n, l), do: %{"type" => "local_variable_read_node", "name" => n, "line" => l}
  defp write(n, v, l), do: %{"type" => "local_variable_write_node", "name" => n, "value" => v, "line" => l}
  defp statements(b, l), do: %{"type" => "statements_node", "body" => b, "line" => l}
  defp parens(b, l), do: %{"type" => "parentheses_node", "body" => statements(b, l), "line" => l}
  defp arguments(a, l), do: %{"type" => "arguments_node", "arguments" => a, "line" => l}

  defp call(r, n, args, l),
    do: %{"type" => "call_node", "name" => n, "receiver" => r, "arguments" => args && arguments(args, l), "block" => nil, "line" => l}

  defp kernel(n, args, l), do: call(nil, n, args, l)
  defp undef?(n, l), do: kernel("__rubeam_undef?", [read(n, l)], l)
  defp native(f, args, l), do: kernel("__native__", [symbol("Tap", l), symbol(f, l) | args], l)
  defp symbol(s, l), do: %{"type" => "symbol_node", "unescaped" => s, "value" => s, "line" => l}

  defp either(test, a, b, l) do
    %{"type" => "if_node", "line" => l, "predicate" => test, "statements" => a && statements([a], l),
      "subsequent" => b && %{"type" => "else_node", "line" => l, "statements" => statements([b], l)}}
  end
end
