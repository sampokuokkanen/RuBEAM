defmodule RuBEAM.Tap do
  @moduledoc """
  `x.tap { |o| o.name = n }` is `x.yield_self { |o| o.name = n; o }` (RuBEAM.Desugar): with value semantics the object
  that the block leaves in its parameter is the result.

  With several parameters, as Rack's middleware has them (`app.call(env).tap { |status, headers, body| … }`), they are the
  elements of an Array, and what the block leaves in them goes back into it (`RuBEAM.Native.Tap.back`).

  A parameter that the block assigns is another object from then on. What it was is kept as the assignment runs.
  """
  alias RuBEAM.Fresh

  # what gives back the object it's called on, changed
  @itself ~w(push append << concat prepend unshift insert merge! update replace clear fill sort! sort_by! map! collect! reverse!
             shuffle! rotate! delete_if keep_if force_encoding freeze itself tap)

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
        %{call | "name" => "yield_self", "block" => blk |> Map.put("parameters", ps) |> Map.put("body", statements(body, l))}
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
    left = native("back", [read(held, l), values, array(flat, fn _ -> %{"type" => "nil_node", "line" => l} end, l)], l)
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
    inner = for %{"value" => %{"name" => tmp}} = w <- ps["__destructure"] || [], into: %{}, do: {tmp, w["lefts"]}

    case Enum.map(ps["requireds"] ++ ps["optionals"], &named(&1["name"], inner)) do
      [] -> nil
      [_] = one -> {ps["rest"] == nil and ps["optionals"] == [] and ps["posts"] == [], one}
      all -> {false, all}
    end
  end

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
    # (`a, b = …`, `rescue => a`, `in {k: a}`, `for a in …`: kept before the whole of it)
    for({n, k} <- kept, targets?(st, n), do: keep_now(n, k, st["line"])) ++ [kept(st, kept)]
  end

  defp targets?(%{"type" => "local_variable_target_node", "name" => n}, n), do: true
  defp targets?(%{"type" => t}, _) when t in ["statements_node", "def_node", "class_node", "module_node", "singleton_class_node"], do: false
  defp targets?(%{"type" => _} = w, n), do: not own?(w, n) and targets?(Map.values(w), n)
  defp targets?(l, n) when is_list(l), do: Enum.any?(l, &targets?(&1, n))
  defp targets?(_, _), do: false

  defp kept(%{"type" => "statements_node", "body" => b} = n, kept), do: %{n | "body" => Enum.flat_map(b, &statement(&1, kept))}
  defp kept(%{"type" => t} = n, _) when t in ["def_node", "class_node", "module_node", "singleton_class_node"], do: n

  # `h = h.dup if h.frozen?`: what isn't frozen says it is too, so the copy stands for the object
  defp kept(%{"type" => "if_node", "predicate" => %{"name" => "frozen?", "receiver" => %{"type" => "local_variable_read_node", "name" => n}}} = i, kept)
       when is_map_key(kept, n),
       do: %{i | "statements" => kept(i["statements"], Map.delete(kept, n)), "subsequent" => kept(i["subsequent"], kept)}

  defp kept(%{"type" => "local_variable_write_node", "name" => n, "value" => v, "line" => l} = w, kept) when is_map_key(kept, n) do
    new = "__tap_new_#{Fresh.id(l)}"
    now = keep_now(n, kept[n], l)
    write = &parens([write(new, kept(v, kept), l), &1, %{w | "value" => read(new, l)}], l)

    # the same object goes on being the one that's given back: always in `h = h.merge!(x)`, perhaps in `h = h || {}`
    case itself?(v, n) do
      true -> %{w | "value" => kept(v, kept)}
      :perhaps -> write.(either(native("same?", [read(new, l), read(n, l)], l), nil, now, l))
      false -> write.(now)
    end
  end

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

  defp keep_now(n, k, l), do: either(undef?(k, l), write(k, read(n, l), l), nil, l)

  defp itself?(%{"type" => "local_variable_read_node", "name" => n}, n), do: true
  defp itself?(%{"type" => "call_node", "receiver" => %{} = r, "name" => m}, n) when m in @itself, do: itself?(r, n)
  defp itself?(%{"type" => "parentheses_node", "body" => b}, n), do: itself?(b, n)
  defp itself?(%{"type" => "statements_node", "body" => [_ | _] = b}, n), do: itself?(List.last(b), n)
  defp itself?(%{"type" => "else_node", "statements" => b}, n), do: itself?(b, n)
  defp itself?(%{"type" => t, "left" => a, "right" => b}, n) when t in ["or_node", "and_node"], do: perhaps([a, b], n)
  defp itself?(%{"type" => "if_node"} = v, n), do: perhaps([v["statements"], v["subsequent"]], n)
  defp itself?(%{"type" => "unless_node"} = v, n), do: perhaps([v["statements"], v["else_clause"]], n)
  defp itself?(_, _), do: false

  defp perhaps(branches, n), do: if(Enum.any?(branches, &itself?(&1, n)), do: :perhaps, else: false)

  ## `next` ends the block: with what the parameters are then

  defp next_giving(%{"type" => "next_node", "line" => l} = n, left),
    do: %{n | "arguments" => arguments([parens(((n["arguments"] || %{})["arguments"] || []) ++ [left], l)], l)}

  defp next_giving(%{"type" => t} = n, _) when t in ["block_node", "lambda_node", "def_node", "while_node", "until_node", "for_node"], do: n
  defp next_giving(%{} = n, left) when not is_struct(n), do: Map.new(n, fn {k, v} -> {k, next_giving(v, left)} end)
  defp next_giving(l, left) when is_list(l), do: Enum.map(l, &next_giving(&1, left))
  defp next_giving(x, _), do: x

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
