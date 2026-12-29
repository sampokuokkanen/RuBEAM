defmodule RuBEAM.KeptQueries do
  @moduledoc """
  Queries written out in the program, `Post.where(id: x).order(:id).to_a`: only
  their values differ from one run to the next, so the SQL is made once, as
  Ecto does with its queries at compile time. The chain becomes

      Post.__kept_query("where(id:).order(:id)", ["id"], [x]) { |v| Post.where(id: v[0]).order(:id) }

  and shims/patches/active_record/querying.after.rb keeps the statement in
  Rails' own statement cache (`find`'s), or runs the block as written when the
  statement would depend on more than the values.

  Only the application's code, and chains on a constant that end in a bare
  `to_a`, `first`, `last`, `exists?` or `count`, or in `pluck` of literal symbols
  (its last argument is then their array), and are made of: `where(column: value, …)`,
  `order` by literal symbols, `limit` with a literal number (before `to_a`), and
  the model's scopes that take nothing and are written with literals only
  (`scope :live, -> { where(live: true).order(:id) }`). `Post.first` and the like,
  with nothing between, when Post is seen to be a model.
  """
  alias RuBEAM.Loader

  @param "__kept_values"

  @ends ~w(to_a first last exists? count)

  def run(stmts) do
    if Enum.any?(stmts, &active_record?/1) do
      Process.put(__MODULE__, models(stmts))
      out = Enum.map(stmts, &walk/1)
      Process.delete(__MODULE__)
      out
    else
      stmts
    end
  end

  # the application's models, by name -> the scopes whose SQL is always the same
  # (a class reopened needn't name its superclass again)
  defp models(stmts) do
    all = classes(stmts, [])
    models = for {n, true, _} <- all, into: MapSet.new(), do: n
    for {n, _, body} <- all, n in models, reduce: %{}, do: (acc -> Map.update(acc, n, fixed_scopes(body), &Map.merge(&1, fixed_scopes(body))))
  end

  defp classes(l, acc) when is_list(l), do: Enum.reduce(l, acc, &classes/2)

  defp classes(%{"type" => "class_node", "constant_path" => %{"type" => "constant_read_node", "name" => n}} = c, acc) do
    model? = match?(%{"type" => t, "name" => s} when t in ["constant_read_node", "constant_path_node"] and s in ["Base", "ApplicationRecord"], c["superclass"])
    if Loader.library_line?(c["line"]), do: acc, else: [{n, model?, (c["body"] && c["body"]["body"]) || []} | acc]
  end

  defp classes(_, acc), do: acc

  defp fixed_scopes(body) when is_list(body) do
    for %{"type" => "call_node", "name" => "scope", "receiver" => nil, "arguments" => %{"arguments" => [%{"type" => "symbol_node", "unescaped" => n}, %{"type" => "lambda_node", "parameters" => nil, "body" => b}]}} <- body,
        match?(%{"body" => [_]}, b),
        fixed?(hd(b["body"])),
        into: %{},
        do: {n, true}
  end

  defp fixed_scopes(_), do: %{}

  # (no limit: `first` and `count` ask differently with one)
  defp fixed?(%{"type" => "call_node", "name" => n, "block" => nil, "safe_navigation" => false, "receiver" => r, "arguments" => %{"arguments" => [_ | _] = args}}) when n in ["where", "order"],
    do: (r == nil or fixed?(r)) and Enum.all?(args, &literal?/1)

  # (`where.not(…)`)
  defp fixed?(%{"type" => "call_node", "name" => "not", "block" => nil, "receiver" => %{"type" => "call_node", "name" => "where", "arguments" => nil, "receiver" => r}, "arguments" => %{"arguments" => [_ | _] = args}}),
    do: (r == nil or fixed?(r)) and Enum.all?(args, &literal?/1)

  defp fixed?(_), do: false

  defp literal?(%{"type" => t}) when t in ["string_node", "symbol_node", "integer_node", "true_node", "false_node", "nil_node"], do: true
  defp literal?(%{"type" => "array_node", "elements" => [_ | _] = els}), do: Enum.all?(els, &literal?/1)
  defp literal?(%{"type" => "keyword_hash_node", "elements" => els}), do: Enum.all?(els, &(match?(%{"type" => "assoc_node"}, &1) and literal?(&1["key"]) and literal?(&1["value"])))
  defp literal?(_), do: false

  defp active_record?(%{"type" => "module_node", "name" => "ActiveRecord"}), do: true
  defp active_record?(_), do: false

  defp walk(%{"type" => "call_node", "name" => ending, "receiver" => %{} = chain, "arguments" => nil, "block" => nil, "safe_navigation" => false} = n) when ending in @ends,
    do: ended(n, chain, ending, ":" <> ending)

  defp walk(%{"type" => "call_node", "name" => "pluck", "receiver" => %{} = chain, "arguments" => %{"arguments" => [_ | _] = names}, "block" => nil, "safe_navigation" => false} = n) do
    if Enum.all?(names, &match?(%{"type" => "symbol_node", "unescaped" => <<_, _::binary>>}, &1)),
      do: ended(n, chain, "pluck", inspect(Enum.map(names, & &1["unescaped"]))),
      else: descend(n)
  end

  defp walk(%{} = n), do: descend(n)
  defp walk(l) when is_list(l), do: Enum.map(l, &walk/1)
  defp walk(x), do: x

  # (ending: the method's name; how: what __kept_query is told, as Ruby source)
  defp ended(n, chain, ending, how) do
    with false <- Loader.library_line?(n["line"]),
         {:ok, const, calls} <- chain(chain, []),
         true <- ending == "to_a" or Enum.all?(calls, &(&1["name"] != "limit")),
         {:ok, parts, {_, cols, vals}} <- parts(calls) do
      kept(n, how, const, parts, Enum.reverse(cols), vals |> Enum.reverse() |> Enum.map(&walk/1))
    else
      _ -> descend(n)
    end
  end

  defp descend(n), do: Map.new(n, fn {k, v} -> {k, walk(v)} end)

  defp chain(%{"type" => "call_node", "receiver" => r, "block" => nil, "safe_navigation" => false, "arguments" => %{"arguments" => [_ | _]}} = c, acc), do: chain(r, [c | acc])
  defp chain(%{"type" => "call_node", "receiver" => %{}, "block" => nil, "safe_navigation" => false, "arguments" => nil} = c, acc), do: chain(c["receiver"], [c | acc])

  defp chain(%{"type" => t} = const, acc) when t in ["constant_read_node", "constant_path_node"] do
    scopes = if t == "constant_read_node", do: Map.get(Process.get(__MODULE__), const["name"])

    cond do
      acc == [] -> if(scopes, do: {:ok, const, []}, else: :error)
      Enum.all?(acc, &(&1["arguments"] != nil or (scopes != nil and is_map_key(scopes, &1["name"])))) -> {:ok, const, acc}
      true -> :error
    end
  end

  defp chain(_, _), do: :error

  # each call as {key text, call reading its values from the block's parameter}
  defp parts(calls) do
    Enum.reduce_while(calls, {:ok, [], {0, [], []}}, fn c, {:ok, done, st} ->
      case part(c, c["arguments"] && c["arguments"]["arguments"], st) do
        {:ok, text, c, st} -> {:cont, {:ok, done ++ [{text, c}], st}}
        :error -> {:halt, :error}
      end
    end)
  end

  defp part(%{"name" => "where"} = c, [%{"type" => "keyword_hash_node", "elements" => els} = h], st) do
    if Enum.all?(els, &match?(%{"type" => "assoc_node", "key" => %{"type" => "symbol_node"}, "value" => %{"type" => _}}, &1)) and
         Enum.all?(els, &(&1["value"]["type"] not in ["nil_node", "array_node", "hash_node", "range_node"])) do
      {els, st} =
        Enum.map_reduce(els, st, fn e, {i, cols, vals} ->
          {%{e | "value" => value(i, e["line"])}, {i + 1, [e["key"]["unescaped"] | cols], [e["value"] | vals]}}
        end)

      {:ok, "where(" <> Enum.map_join(els, ",", &(&1["key"]["unescaped"] <> ":")) <> ")", with_args(c, [%{h | "elements" => els}]), st}
    else
      :error
    end
  end

  defp part(%{"name" => "order"} = c, args, st) do
    texts =
      Enum.flat_map(args, fn
        %{"type" => "symbol_node", "unescaped" => s} -> [":" <> s]
        %{"type" => "keyword_hash_node", "elements" => els} -> Enum.map(els, &direction/1)
        _ -> [nil]
      end)

    if nil in texts, do: :error, else: {:ok, "order(" <> Enum.join(texts, ",") <> ")", c, st}
  end

  defp part(%{"name" => "limit"} = c, [%{"type" => "integer_node", "value" => n}], st), do: {:ok, "limit(#{n})", c, st}
  # (a scope that is always the same: `chain` checked)
  defp part(%{"name" => n} = c, nil, st), do: {:ok, n, c, st}
  defp part(_, _, _), do: :error

  defp direction(%{"type" => "assoc_node", "key" => %{"type" => "symbol_node", "unescaped" => k}, "value" => %{"type" => "symbol_node", "unescaped" => d}}), do: k <> ":" <> d
  defp direction(_), do: nil

  defp with_args(c, args), do: put_in(c, ["arguments", "arguments"], args)

  defp value(i, line) do
    %{"type" => "call_node", "name" => "[]", "line" => line, "block" => nil, "safe_navigation" => false,
      "receiver" => %{"type" => "local_variable_read_node", "name" => @param, "line" => line},
      "arguments" => %{"type" => "arguments_node", "line" => line, "arguments" => [%{"type" => "integer_node", "value" => i, "line" => line}]}}
  end

  defp kept(n, how, const, parts, cols, vals) do
    l = n["line"]
    body = Enum.reduce(parts, const, fn {_, c}, recv -> %{c | "receiver" => recv} end)

    # (parsed, so its nodes are the parser's own; then filled in)
    [call] =
      "X.__kept_query(#{inspect(Enum.map_join(parts, ".", &elem(&1, 0)) <> "." <> how)}, #{inspect(cols)}, [], #{how}) { |#{@param}| nil }"
      |> RuBEAM.Parser.parse_string!("(kept query)")
      |> get_in(["statements", "body"])
      |> relined(l)

    call
    |> put_in(["receiver"], const)
    |> update_in(["arguments", "arguments"], fn [key, cols, vs, e] -> [key, cols, %{vs | "elements" => vals}, e] end)
    |> put_in(["block", "body", "body"], [body])
  end

  defp relined(%{} = n, l), do: Map.new(n, fn {"line", _} -> {"line", l}; {k, v} -> {k, relined(v, l)} end)
  defp relined(list, l) when is_list(list), do: Enum.map(list, &relined(&1, l))
  defp relined(x, _), do: x
end
