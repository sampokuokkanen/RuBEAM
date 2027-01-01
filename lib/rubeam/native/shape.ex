defmodule RuBEAM.Native.Shape do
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
  alias RuBEAM.{Native.Memo, Obj}

  @fallback {:sym, "fallback"}
  # what the SQL doesn't depend on
  @aside ~w(includes preload readonly skip_preloading skip_query_cache create_with strict_loading reordering)
  @known ~w(where order distinct joins left_outer_joins references)

  # (Relation#reset's)
  @read [:"@records", :"@arel", :"@to_sql", :"@delegate_to_model", :"@future_result", :"@should_eager_load", :"@offsets", :"@take", :"@cache_keys",
         :"@cache_versions"]

  @doc "a relation's copy, if it has nothing yet of what reading it gives; or nil"
  def copy(%Obj{ivars: %{"@loaded": loaded} = iv} = relation) when loaded in [nil, false] do
    cond do
      not unread(@read, iv) or extended?(iv) -> nil
      loaded == nil -> relation
      # (as `reset` leaves it)
      true -> %{relation | ivars: %{iv | "@loaded": nil}}
    end
  end

  def copy(_), do: nil

  # (a module given to `extending` may have an initialize_copy)
  defp extended?(%{"@values": {:hash, vs}}), do: List.keymember?(vs, {:sym, "extending"}, 0)
  defp extended?(%{"@values": {:mhash, m, _}}), do: is_map_key(m, {:sym, "extending"})
  defp extended?(_), do: false

  @doc "the same, of one that runs a scope's block (@delegate_to_model), with no scope in force"
  def copy_in_scope(%Obj{ivars: %{"@delegate_to_model": true} = iv} = relation), do: copy(out_of_scope(relation, iv))
  def copy_in_scope(_), do: nil

  @doc "what a scope's block gave, when that's the relation it ran on"
  def out_of_scope(%Obj{ivars: %{"@delegate_to_model": true} = iv} = relation), do: out_of_scope(relation, iv)
  def out_of_scope(v), do: v

  defp out_of_scope(relation, iv), do: %{relation | ivars: %{iv | "@delegate_to_model": false}}

  defp unread([k | rest], iv) do
    case iv do
      %{^k => v} when v not in [nil, false] -> false
      _ -> unread(rest, iv)
    end
  end

  defp unread([], _), do: true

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
    name = Map.get(iv, :"@name") || RuBEAM.Native.Arel.klass_table_name(Map.get(iv, :"@klass"), mod)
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

  defp scalar(%Obj{class: c} = o), do: if(c in RuBEAM.Native.Arel.values(), do: o, else: fallback())
  defp scalar(v) when is_list(v), do: fallback()
  defp scalar(v), do: v

  # (in a decimal's or a float's column 2, 2.0 and a BigDecimal are equal: Rails' key tells)
  @types ~w(ActiveModel::Type::Value ActiveModel::Type::Integer ActiveModel::Type::BigInteger ActiveModel::Type::String ActiveModel::Type::ImmutableString
            ActiveModel::Type::Boolean ActiveRecord::Type::Text ActiveModel::Type::UnsignedInteger
            ActiveRecord::Type::UnsignedInteger ActiveRecord::ConnectionAdapters::SQLite3Adapter::SQLite3Integer)
  @texts ~w(ActiveModel::Type::Value ActiveModel::Type::String ActiveModel::Type::ImmutableString ActiveRecord::Type::Text)
  @attributes ~w(ActiveRecord::Relation::QueryAttribute ActiveModel::Attribute::WithCastValue ActiveModel::Attribute::FromUser ActiveModel::Attribute::FromDatabase)

  @doc """
  A query's key in the query cache, as an Array of plain values: [sql, what makes each
  bind equal to another]. nil when a bind has more than a plain value and a
  type of Rails' with settings: Rails' own key asks each object for its `hash`.
  """
  def cache_key(sql, binds) do
    try do
      [sql | Enum.map(binds, &bind_key/1)]
    catch
      :fallback -> nil
    end
  end

  defp bind_key(%Obj{class: c, ivars: %{"@name": n, "@type": t, "@value_before_type_cast": v}}) when c in @attributes, do: [c, plain(n), given_as(v, t), type_key(t)]
  defp bind_key(%Obj{}), do: fallback()
  defp bind_key(v), do: given_as(v)

  # (what two values are in the database tells too: 1 and 1.0 are one value in an integer's column, two in a text's)
  defp given_as(v, %Obj{class: c}) when is_float(v) and c not in @texts, do: if(v == trunc(v), do: trunc(v), else: v)
  defp given_as(v, _), do: given_as(v)

  # (marked: a small Hash, as the cache may be, takes 1 and 1.0 in a key as equal)
  defp given_as(v) when is_float(v), do: [v]
  defp given_as(v), do: plain(v)

  defp type_key(%Obj{class: c, ivars: iv}) when c in @types and not is_map_key(iv, :__holder__), do: [c | Enum.flat_map(:lists.keysort(1, :maps.to_list(iv)), fn {k, v} -> [Atom.to_string(k), setting(v)] end)]
  defp type_key(_), do: fallback()

  defp setting({:range, a, b, x}), do: [plain(a), plain(b), plain(x)]
  defp setting(v), do: plain(v)

  # --- the links of a chain -----------------------------------------------

  @doc """
  What `where(status: x, votes: 3)` asks but for the values: [key, values], the
  key being the columns with the kind of each value. nil when a value isn't one
  plain value (an Array, a Range, a record), or there's none.
  """
  def asked({:hash, [_ | _] = ps}) do
    kinds = for {k, v} <- ps, do: {column(k), kind(v)}
    if Enum.all?(kinds, fn {c, k} -> c != nil and k != nil end), do: [[{:sym, "where"} | Enum.map(kinds, &Tuple.to_list/1)], Enum.map(ps, &elem(&1, 1))]
  end

  def asked(_), do: nil

  defp column({:sym, s}), do: s
  defp column(s) when is_binary(s), do: s
  defp column(_), do: nil

  defp kind(nil), do: "nil"
  defp kind(v) when is_boolean(v), do: "boolean"
  defp kind(v) when is_integer(v), do: "integer"
  defp kind(v) when is_float(v), do: "float"
  defp kind(v) when is_binary(v), do: "string"
  defp kind({:sym, _}), do: "symbol"
  defp kind(_), do: nil

  @doc """
  The predicates Rails made, if each is `column = value` with the value nowhere
  else; nil otherwise. A type may work something out from the value as the
  predicate is made (a serialized column): that one isn't kept.
  """
  def template(predicates, {:hash, ps}) do
    if length(predicates) == length(ps) and Enum.all?(Enum.zip(predicates, ps), &template?/1) and Memo.plain?(predicates), do: predicates
  end

  defp template?({%Obj{class: "Arel::Nodes::Equality", ivars: %{"@left": %Obj{ivars: left}, "@right": %Obj{class: "ActiveRecord::Relation::QueryAttribute", ivars: r}}}, {k, v}}),
    do: Map.get(left, :"@name") == column(k) and r[:"@value_before_type_cast"] === v and Enum.all?(r, fn {n, x} -> n in [:"@name", :"@type", :"@value_before_type_cast"] or x == nil end)

  defp template?(_), do: false

  @doc "The predicates with these values"
  def fill([], []), do: []
  def fill([%Obj{ivars: %{"@right": %Obj{ivars: r} = right} = iv} = p | ps], [v | vs]),
    do: [%{p | ivars: %{iv | "@right": %{right | ivars: %{r | "@value_before_type_cast": v}}}} | fill(ps, vs)]

  @doc "Whether an order's arguments are columns by name: `:id`, `{ id: :desc }`"
  def plain_order([_ | _] = args) do
    Enum.all?(args, fn
      {:sym, _} -> true
      {:hash, [_ | _] = ps} -> Enum.all?(ps, &match?({{:sym, _}, {:sym, _}}, &1))
      _ -> false
    end)
  end

  def plain_order(_), do: false

  # --- an association's scope ----------------------------------------------

  @doc """
  Whether a relation's `@values` hold the owner's key in one place: a
  `column = key` of its where clause. (An other predicate with the same value,
  a type's name, isn't on that column.)
  """
  def scope_template(values, column, key) do
    kind(key) != nil and key != nil and Memo.plain?(values) and
      case where(values) do
        ps when is_list(ps) -> Enum.count(ps, &on?(&1, column)) == 1 and Enum.any?(ps, &template?({&1, {column, key}}))
        _ -> false
      end
  end

  @doc "Those values with another owner's key; nil when it isn't one plain value"
  def fill_scope({:hash, vs}, column, key) do
    if key != nil and kind(key) != nil do
      {:hash,
       Enum.map(vs, fn
         {{:sym, "where"} = k, %Obj{ivars: %{"@predicates": ps} = iv} = w} ->
           {k, %{w | ivars: %{iv | "@predicates": Enum.map(ps, &if(on?(&1, column), do: hd(fill([&1], [key])), else: &1))}}}

         kv ->
           kv
       end)}
    end
  end

  defp where({:hash, vs}) do
    with {_, %Obj{ivars: %{"@predicates": ps}}} <- List.keyfind(vs, {:sym, "where"}, 0), do: ps
  end

  defp where(_), do: nil

  defp on?(%Obj{class: "Arel::Nodes::Equality", ivars: %{"@left": %Obj{ivars: %{"@name": n}}}}, column), do: n == column
  defp on?(_, _), do: false
end
