defmodule Corundum.Native.Shape do
  @moduledoc """
  The SQL of a relation, remembered by its shape: what it asks for without the
  values. `Post.where(author_id: 3).order(:id).limit(2)` differs from one run to
  the next in 3 and 2 only, so its SQL is made once
  (shims/patches/active_record/relation.after.rb).

  `find` walks the relation's `@values`. A value that is sent as a bind (a
  QueryAttribute, a value given with SQL, a limit) is collected and leaves a
  mark; the rest is the shape. What the walk doesn't know makes it answer
  :fallback, and Rails builds the query.

  `store` is given the SQL Rails made and its binds, and finds each of them
  among the collected values. If one isn't there, or a value isn't among them, or two are the same value, the
  order isn't known and nothing is kept: a later run with other values will do.
  """
  alias Corundum.{Native.Memo, Obj}

  @fallback {:sym, "fallback"}
  # what the SQL doesn't depend on
  @aside ~w(includes preload readonly skip_preloading skip_query_cache create_with strict_loading reordering)
  @known ~w(where order distinct joins left_outer_joins references)

  @doc "[sql, binds, preparable, retryable] | [nil, key, values] when it isn't kept yet | :fallback"
  def find(model, values) do
    try do
      {shape, found} = pairs(values, [], [])
      key = {model, shape}
      found = Enum.reverse(found)

      case Memo.get(:shape, key) do
        {sql, order, preparable, retryable} -> [sql, in_order(order, found), preparable, retryable]
        _ -> [nil, key, found]
      end
    catch
      :fallback -> @fallback
    end
  end

  def store(key, found, sql, binds, preparable, retryable) do
    order = Enum.map(binds, &place(&1, found))
    # (a value left over changed the SQL itself: nil makes it IS NULL)
    if :error not in order and length(order) == length(found), do: Memo.put(:shape, key, {sql, order, preparable, retryable})
    nil
  end

  defp in_order([], _), do: []
  # (the common case: in the order they were found)
  defp in_order(order, found) do
    found = List.to_tuple(found)

    Enum.map(order, fn
      {i, template} -> put_in(template.ivars[:"@value_before_type_cast"], elem(elem(found, i), 1))
      i -> elem(found, i)
    end)
  end

  # where a bind of the SQL comes from: the index of the one value it is
  defp place(%Obj{class: "ActiveModel::Attribute::WithCastValue", ivars: %{"@name": n, "@value_before_type_cast": v}} = b, found) when n in ["LIMIT", "OFFSET"] do
    case Enum.find_index(found, &(&1 === {n, v})) do
      nil -> :error
      i -> {i, b}
    end
  end

  defp place(b, found) do
    case for({f, i} <- Enum.with_index(found), f === b, do: i) do
      [i] -> i
      _ -> :error
    end
  end

  defp fallback, do: throw(:fallback)

  defp pairs({:hash, ps}, acc, found), do: pairs(ps, acc, found)
  defp pairs([], acc, found), do: {acc, found}
  defp pairs([{{:sym, k}, _} | ps], acc, found) when k in @aside, do: pairs(ps, acc, found)
  defp pairs([{{:sym, "limit"}, n} | ps], acc, found) when is_integer(n), do: pairs(ps, [:limit | acc], [{"LIMIT", n} | found])
  defp pairs([{{:sym, "offset"}, n} | ps], acc, found) when is_integer(n), do: pairs(ps, [:offset | acc], [{"OFFSET", n} | found])

  defp pairs([{{:sym, k}, v} | ps], acc, found) when k in @known do
    {s, found} = walk(v, found)
    pairs(ps, [{k, s} | acc], found)
  end

  defp pairs(_, _, _), do: fallback()

  defp walk(l, found) when is_list(l), do: Enum.map_reduce(l, found, &walk/2)
  defp walk(%Obj{ivars: %{__holder__: _}}, _), do: fallback()
  defp walk(%Obj{class: "ActiveRecord::Relation::QueryAttribute"} = o, found), do: {:bind, [o | found]}

  defp walk(%Obj{class: "Arel::Table", mod: mod, ivars: iv}, found) do
    name = Map.get(iv, :"@name") || Corundum.Native.Arel.klass_table_name(Map.get(iv, :"@klass"), mod)
    {{:table, name, plain(Map.get(iv, :"@table_alias"))}, found}
  end

  defp walk(%Obj{class: "Arel::Nodes::BoundSqlLiteral", ivars: %{"@sql_with_placeholders": sql} = iv}, found) do
    case iv do
      %{"@positional_binds": vs} when is_list(vs) -> given(vs, {:sql, sql}, found)
      %{"@named_binds": {:hash, ps}} -> given(Enum.map(ps, &elem(&1, 1)), {:sql, sql, Enum.map(ps, &plain(elem(&1, 0)))}, found)
      _ -> fallback()
    end
  end

  defp walk(%Obj{class: "Arel::" <> _ = c, ivars: iv}, found), do: ivars(c, iv, found)
  defp walk(%Obj{class: "ActiveRecord::Relation::WhereClause" = c, ivars: iv}, found), do: ivars(c, iv, found)
  defp walk(v, found), do: {plain(v), found}

  defp ivars(c, iv, found) do
    {iv, found} = Enum.map_reduce(:maps.to_list(iv), found, fn {k, v}, found -> ({s, found} = walk(v, found); {{k, s}, found}) end)
    {{c, iv}, found}
  end

  defp plain(v) when is_binary(v) or is_number(v) or is_atom(v), do: v
  defp plain({:sym, _} = v), do: v
  defp plain(_), do: fallback()

  # values given with SQL: how many an Array has is in the SQL
  defp given(vs, shape, found) do
    {marks, found} =
      Enum.map_reduce(vs, found, fn
        l, found when is_list(l) -> {length(l), Enum.reduce(l, found, &[scalar(&1) | &2])}
        v, found -> {:bind, [scalar(v) | found]}
      end)

    {{shape, marks}, found}
  end

  defp scalar(%Obj{class: c} = o), do: if(c in Corundum.Native.Arel.values(), do: o, else: fallback())
  defp scalar(v) when is_list(v), do: fallback()
  defp scalar(v), do: v
end
