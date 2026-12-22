defmodule Corundum.KeptQueries do
  @moduledoc """
  Queries written out in the program, `Post.where(id: x).order(:id).to_a`: only
  their values differ from one run to the next, so the SQL is made once, as
  Ecto does with its queries at compile time. The chain becomes

      Post.__kept_query("where(id:).order(:id)", ["id"], [x]) { |v| Post.where(id: v[0]).order(:id) }

  and shims/patches/active_record/querying.after.rb keeps the statement in
  Rails' own statement cache (`find`'s), or runs the block as written when the
  statement would depend on more than the values.

  Only the application's code, chains on a constant ending in a bare `to_a`,
  and these calls: `where(column: value, …)`, `order` by literal symbols, and
  `limit` with a literal number.
  """
  alias Corundum.Loader

  @param "__kept_values"

  def run(stmts), do: if(Enum.any?(stmts, &active_record?/1), do: Enum.map(stmts, &walk/1), else: stmts)

  defp active_record?(%{"type" => "module_node", "name" => "ActiveRecord"}), do: true
  defp active_record?(_), do: false

  defp walk(%{"type" => "call_node", "name" => "to_a", "receiver" => %{"type" => "call_node"} = chain, "arguments" => nil, "block" => nil, "safe_navigation" => false} = n) do
    with false <- Loader.library_line?(n["line"]),
         {:ok, const, calls} <- chain(chain, []),
         {:ok, parts, {_, cols, vals}} <- parts(calls) do
      kept(n, const, parts, Enum.reverse(cols), vals |> Enum.reverse() |> Enum.map(&walk/1))
    else
      _ -> descend(n)
    end
  end

  defp walk(%{} = n), do: descend(n)
  defp walk(l) when is_list(l), do: Enum.map(l, &walk/1)
  defp walk(x), do: x

  defp descend(n), do: Map.new(n, fn {k, v} -> {k, walk(v)} end)

  defp chain(%{"type" => "call_node", "receiver" => r, "block" => nil, "safe_navigation" => false, "arguments" => %{"arguments" => [_ | _]}} = c, acc), do: chain(r, [c | acc])
  defp chain(%{"type" => t} = const, [_ | _] = acc) when t in ["constant_read_node", "constant_path_node"], do: {:ok, const, acc}
  defp chain(_, _), do: :error

  # each call as {key text, call reading its values from the block's parameter}
  defp parts(calls) do
    Enum.reduce_while(calls, {:ok, [], {0, [], []}}, fn c, {:ok, done, st} ->
      case part(c, c["arguments"]["arguments"], st) do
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
  defp part(_, _, _), do: :error

  defp direction(%{"type" => "assoc_node", "key" => %{"type" => "symbol_node", "unescaped" => k}, "value" => %{"type" => "symbol_node", "unescaped" => d}}), do: k <> ":" <> d
  defp direction(_), do: nil

  defp with_args(c, args), do: put_in(c, ["arguments", "arguments"], args)

  defp value(i, line) do
    %{"type" => "call_node", "name" => "[]", "line" => line, "block" => nil, "safe_navigation" => false,
      "receiver" => %{"type" => "local_variable_read_node", "name" => @param, "line" => line},
      "arguments" => %{"type" => "arguments_node", "line" => line, "arguments" => [%{"type" => "integer_node", "value" => i, "line" => line}]}}
  end

  defp kept(n, const, parts, cols, vals) do
    l = n["line"]
    body = Enum.reduce(parts, const, fn {_, c}, recv -> %{c | "receiver" => recv} end)

    # (parsed, so its nodes are the parser's own; then filled in)
    [call] =
      "X.__kept_query(#{inspect(Enum.map_join(parts, ".", &elem(&1, 0)))}, #{inspect(cols)}, []) { |#{@param}| nil }"
      |> Corundum.Parser.parse_string!("(kept query)")
      |> get_in(["statements", "body"])
      |> relined(l)

    call
    |> put_in(["receiver"], const)
    |> update_in(["arguments", "arguments"], fn [key, cols, vs] -> [key, cols, %{vs | "elements" => vals}] end)
    |> put_in(["block", "body", "body"], [body])
  end

  defp relined(%{} = n, l), do: Map.new(n, fn {"line", _} -> {"line", l}; {k, v} -> {k, relined(v, l)} end)
  defp relined(list, l) when is_list(list), do: Enum.map(list, &relined(&1, l))
  defp relined(x, _), do: x
end
