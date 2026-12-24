defmodule Corundum.Native.Arel do
  @moduledoc """
  SQL from an Arel tree, for SQLite with prepared statements: what
  `Arel::Visitors::SQLite#compile` gives with the adapter's collector (SQL with
  `?` for each bind, and the binds), for the nodes common queries are made of.
  Rails' visitor took 40 µs of a 300 µs query here, most of it dispatch and
  collector calls; walking the tree as a term takes a few.

  Any node it doesn't know, by exact class (a subclass may have a visitor
  method of its own), makes it answer `:fallback`, and Rails' visitor does the
  work: so does anything whose SQL depends on Ruby code (`quote`, type casts,
  `unboundable?`). The patch that calls it (`to_sql_and_binds`) checks what is
  left to Ruby: each bind's `nil?` and `unboundable?`, which turn a comparison
  into `IS NULL` or `1=0`.

  Mirrors `arel/visitors/to_sql.rb` and `sqlite.rb` of Rails master: a change
  to those for one of these nodes must be made here too.
  """

  alias Corundum.Obj

  @fallback {:sym, "fallback"}

  @doc "[sql, binds, preparable, retryable], or :fallback"
  def compile(node) do
    st = %{binds: [], preparable: true, retryable: true}

    try do
      {io, st} = visit(node, st)
      [IO.iodata_to_binary(io), Enum.reverse(st.binds), st.preparable, st.retryable]
    catch
      :fallback -> @fallback
    end
  end

  @doc """
  For statements that aren't prepared (`to_sql`): [the SQL's text around each
  bind, binds, retryable], or :fallback. Ruby quotes the binds' values, and
  `fill` puts them in.
  """
  def compile_parts(node) do
    st = %{binds: [], preparable: true, retryable: true, unprepared: true}

    try do
      {io, st} = visit(node, st)
      [parts(io), Enum.reverse(st.binds), st.retryable]
    catch
      :fallback -> @fallback
    end
  end

  # the iodata with a :bind for each bind -> the strings between them
  defp parts(io) do
    {cur, done} = parts(io, [], [])
    Enum.reverse([IO.iodata_to_binary(cur) | done])
  end

  defp parts([], cur, done), do: {cur, done}
  defp parts([h | t], cur, done), do: ({cur, done} = parts(h, cur, done); parts(t, cur, done))
  defp parts(:bind, cur, done), do: {[], [IO.iodata_to_binary(cur) | done]}
  defp parts(x, cur, done), do: {[cur, x], done}

  @doc "the parts with a quoted value after each but the last"
  def fill(parts, quoted), do: parts |> fill_io(quoted) |> IO.iodata_to_binary()
  defp fill_io([p | ps], [q | qs]), do: [p, q | fill_io(ps, qs)]
  defp fill_io([p], []), do: [p]

  defp fallback, do: throw(:fallback)

  # (an unset ivar reads as nil, as in Ruby; a holder's are elsewhere)
  defp iv(%Obj{ivars: %{__holder__: _}}, _k), do: fallback()
  defp iv(%Obj{ivars: iv}, k), do: Map.get(iv, k)

  # visit(node, state) -> {iodata, state}
  defp visit(%Obj{class: c} = o, st), do: node(c, o, st)
  defp visit(i, st) when is_integer(i), do: {Integer.to_string(i), st}
  defp visit(l, st) when is_list(l), do: join(l, ", ", st)
  defp visit(_, _), do: fallback()

  defp node("Arel::Nodes::SelectStatement", o, st) do
    if iv(o, :"@with") != nil, do: fallback()
    # (SQLite's visitor adds a LIMIT -1 to an OFFSET without one, by changing the tree)
    if iv(o, :"@offset") != nil and iv(o, :"@limit") == nil, do: fallback()

    {cores, st} =
      Enum.reduce(iv(o, :"@cores"), {[], st}, fn core, {acc, st} ->
        {io, st} = select_core(core, st)
        {[acc | io], st}
      end)

    {orders, st} = nodes_for(iv(o, :"@orders"), " ORDER BY ", ", ", st)
    {limit, st} = maybe(iv(o, :"@limit"), st)
    {offset, st} = maybe(iv(o, :"@offset"), st)
    # (SQLite has no locks: its visitor writes nothing but the space before)
    lock = if iv(o, :"@lock"), do: " ", else: []
    {[cores, orders, limit, offset, lock], st}
  end

  defp node("Arel::Nodes::JoinSource", o, st) do
    {l, st} = if (left = iv(o, :"@left")), do: visit(left, st), else: {[], st}

    case iv(o, :"@right") do
      [] -> {l, st}
      right ->
        {r, st} = join(right, " ", st)
        {[l, if(iv(o, :"@left"), do: " ", else: []), r], st}
    end
  end

  defp node("Arel::Table", o, st) do
    if iv(o, :"@table_alias") != nil, do: fallback()
    {table_name(o), st}
  end

  defp node("Arel::Attributes::Attribute", o, st) do
    rel = iv(o, :"@relation")

    case rel do
      %Obj{class: "Arel::Table"} -> if iv(rel, :"@table_alias") != nil, do: fallback()
      _ -> fallback()
    end

    {[table_name(rel), ".", column_name(iv(o, :"@name"))], st}
  end

  defp node("Arel::Nodes::SqlLiteral", o, st) do
    retry = st.retryable && iv(o, :"@retryable")
    {iv(o, :__value__), %{st | preparable: false, retryable: retry}}
  end

  # `where("votes > ? AND id IN (?)", 1, [2, 3])`, and with names
  defp node("Arel::Nodes::BoundSqlLiteral", o, st) do
    sql = iv(o, :"@sql_with_placeholders")
    if not is_binary(sql), do: fallback()
    st = %{st | retryable: false}

    case iv(o, :"@positional_binds") do
      nil -> named(sql, iv(o, :"@named_binds"), st)
      binds -> positional(:binary.split(sql, "?", [:global]), binds, [], st)
    end
  end

  defp node("Arel::Nodes::BindParam", o, st), do: bind(iv(o, :"@value"), st)

  defp node(c, o, st) when c in ["ActiveRecord::Relation::QueryAttribute", "ActiveModel::Attribute::WithCastValue",
                                  "ActiveModel::Attribute::FromDatabase", "ActiveModel::Attribute::FromUser"],
       do: bind(o, st)

  defp node("Arel::Nodes::Equality", o, st) do
    if iv(o, :"@right") == nil, do: fallback()
    infix(o, " = ", st)
  end

  defp node("Arel::Nodes::NotEqual", o, st) do
    if iv(o, :"@right") == nil, do: fallback()
    infix(o, " != ", st)
  end

  defp node("Arel::Nodes::GreaterThan", o, st), do: infix(o, " > ", st)
  defp node("Arel::Nodes::GreaterThanOrEqual", o, st), do: infix(o, " >= ", st)
  defp node("Arel::Nodes::LessThan", o, st), do: infix(o, " < ", st)
  defp node("Arel::Nodes::LessThanOrEqual", o, st), do: infix(o, " <= ", st)
  defp node("Arel::Nodes::As", o, st), do: infix(o, " AS ", st)
  defp node("Arel::Nodes::Between", o, st), do: infix(o, " BETWEEN ", st)
  defp node("Arel::Nodes::And", o, st), do: join(iv(o, :"@children"), " AND ", st)

  defp node("Arel::Nodes::Or", o, st) do
    case iv(o, :"@children") do
      [] -> {"1=0", st}
      cs -> join(cs, " OR ", st)
    end
  end

  defp node("Arel::Nodes::Grouping", o, st) do
    case iv(o, :"@expr") do
      %Obj{class: "Arel::Nodes::Grouping"} = e -> visit(e, st)
      e -> wrap("(", e, ")", st)
    end
  end

  defp node("Arel::Nodes::Not", o, st), do: wrap("NOT (", iv(o, :"@expr"), ")", st)
  defp node("Arel::Nodes::Ascending", o, st), do: wrap([], iv(o, :"@expr"), " ASC", st)
  defp node("Arel::Nodes::Descending", o, st), do: wrap([], iv(o, :"@expr"), " DESC", st)
  defp node("Arel::Nodes::Limit", o, st), do: wrap("LIMIT ", iv(o, :"@expr"), [], st)
  defp node("Arel::Nodes::Offset", o, st), do: wrap("OFFSET ", iv(o, :"@expr"), [], st)
  defp node("Arel::Nodes::On", o, st), do: wrap("ON ", iv(o, :"@expr"), [], st)
  defp node("Arel::Nodes::Group", o, st), do: visit(iv(o, :"@expr"), st)
  defp node("Arel::Nodes::Distinct", _o, st), do: {"DISTINCT", st}

  defp node("Arel::Nodes::InnerJoin", o, st) do
    {l, st} = wrap("INNER JOIN ", iv(o, :"@left"), [], st)

    case iv(o, :"@right") do
      nil -> {l, st}
      r -> wrap([l, " "], r, [], st)
    end
  end

  defp node("Arel::Nodes::OuterJoin", o, st) do
    {l, st} = wrap("LEFT OUTER JOIN ", iv(o, :"@left"), " ", st)
    wrap(l, iv(o, :"@right"), [], st)
  end

  defp node("Arel::Nodes::StringJoin", o, st), do: visit(iv(o, :"@left"), st)

  defp node(c, o, st) when c in ["Arel::Nodes::Count", "Arel::Nodes::Sum", "Arel::Nodes::Max", "Arel::Nodes::Min", "Arel::Nodes::Avg"] do
    name = c |> String.replace_prefix("Arel::Nodes::", "") |> String.upcase()
    distinct = if iv(o, :"@distinct"), do: "DISTINCT ", else: []
    {args, st} = join(iv(o, :"@expressions"), ", ", st)
    {[name, "(", distinct, args, ")"], st}
  end

  defp node(_c, _o, _st), do: fallback()

  defp positional([sql], _, acc, st), do: {[acc, sql], st}

  defp positional([sql | rest], [v | binds], acc, st) do
    {io, st} = bound(v, st)
    positional(rest, binds, [acc, sql, io], st)
  end

  defp positional(_, _, _, _), do: fallback()

  defp named(sql, {:hash, binds}, st) do
    ~r/:(?<!::)([a-zA-Z]\w*)|([^:]+|.)/
    |> Regex.scan(sql)
    |> Enum.reduce({[], st}, fn
      [_, _, text], {acc, st} ->
        {[acc, text], st}

      [_, name], {acc, st} ->
        case List.keyfind(binds, {:sym, name}, 0) do
          {_, v} -> ({io, st} = bound(v, st); {[acc, io], st})
          nil -> fallback()
        end
    end)
  end

  defp named(_, _, _), do: fallback()

  # a value given with SQL (the visitor's `new_bind`). An object is a bind only
  # if it's surely no Arel node.
  @values ~w(ActiveSupport::TimeWithZone Time Date DateTime BigDecimal ActiveSupport::SafeBuffer)
  @doc false
  def values, do: @values

  defp bound([], st), do: {"NULL", st}
  defp bound(l, st) when is_list(l), do: l |> Enum.map_intersperse(:comma, & &1) |> Enum.reduce({[], st}, fn :comma, {acc, st} -> {[acc, ", "], st}; v, {acc, st} -> ({io, st} = scalar(v, st); {[acc, io], st}) end)
  defp bound(v, st), do: scalar(v, st)

  defp scalar(%Obj{class: "Arel::" <> _} = o, st), do: visit(o, st)
  defp scalar(%Obj{class: c} = o, st), do: if(c in @values, do: bind(o, st), else: fallback())
  defp scalar(l, _) when is_list(l), do: fallback()
  defp scalar(v, st), do: bind(v, st)

  defp select_core(%Obj{class: "Arel::Nodes::SelectCore"} = o, st) do
    for k <- [:"@optimizer_hints", :"@comment"], iv(o, k) != nil, do: fallback()
    if iv(o, :"@windows") != [], do: fallback()

    {quant, st} =
      case iv(o, :"@set_quantifier") do
        nil -> {[], st}
        %Obj{class: "Arel::Nodes::Distinct"} = q -> maybe(q, st)
        _ -> fallback()
      end

    {proj, st} = nodes_for(iv(o, :"@projections"), " ", ", ", st)

    {from, st} =
      case iv(o, :"@source") do
        %Obj{class: "Arel::Nodes::JoinSource"} = s ->
          if iv(s, :"@left") == nil and iv(s, :"@right") == [], do: {[], st}, else: wrap(" FROM ", s, [], st)

        _ ->
          fallback()
      end

    {wheres, st} = nodes_for(iv(o, :"@wheres"), " WHERE ", " AND ", st)
    {groups, st} = nodes_for(iv(o, :"@groups"), " GROUP BY ", ", ", st)
    {havings, st} = nodes_for(iv(o, :"@havings"), " HAVING ", " AND ", st)
    {["SELECT", quant, proj, from, wheres, groups, havings], st}
  end

  defp select_core(_, _), do: fallback()

  # Rails checks a bind's nil? and unboundable? where it's compared; the
  # caller checks every bind for both, and falls back if any is.
  defp bind(v, %{unprepared: true} = st), do: {:bind, %{st | binds: [v | st.binds]}}
  defp bind(v, st), do: {"?", %{st | binds: [v | st.binds]}}

  defp infix(o, op, st) do
    {l, st} = visit(iv(o, :"@left"), st)
    {r, st} = visit(iv(o, :"@right"), st)
    {[l, op, r], st}
  end

  defp wrap(pre, x, post, st) do
    {io, st} = visit(x, st)
    {[pre, io, post], st}
  end

  defp maybe(nil, st), do: {[], st}
  defp maybe(x, st), do: wrap(" ", x, [], st)

  defp nodes_for([], _spacer, _conn, st), do: {[], st}

  defp nodes_for(l, spacer, conn, st) do
    {io, st} = join(l, conn, st)
    {[spacer, io], st}
  end

  defp join(l, sep, st) do
    {io, st, _} =
      Enum.reduce(l, {[], st, true}, fn x, {acc, st, first} ->
        {io, st} = visit(x, st)
        {[acc, if(first, do: [], else: sep), io], st, false}
      end)

    {io, st}
  end

  # SQLite3::Quoting.quote_table_name / quote_column_name
  defp table_name(table) do
    case iv(table, :"@name") do
      nil -> quote_table(klass_table_name(iv(table, :"@klass"), table))
      %Obj{class: "Arel::Nodes::SqlLiteral", ivars: %{__value__: s}} -> s
      name -> quote_table(name)
    end
  end

  defp column_name(%Obj{class: "Arel::Nodes::SqlLiteral", ivars: %{__value__: s}}), do: s
  defp column_name(s) when is_binary(s), do: ["\"", :binary.replace(s, "\"", "\"\"", [:global]), "\""]
  defp column_name({:sym, s}), do: column_name(s)
  defp column_name(_), do: fallback()

  defp quote_table(s) when is_binary(s) do
    s = :binary.replace(s, "\"", "\"\"", [:global])
    ["\"", :binary.replace(s, ".", "\".\"", [:global]), "\""]
  end

  defp quote_table({:sym, s}), do: quote_table(s)
  defp quote_table(_), do: fallback()

  # Table#name is `@name || @klass&.table_name`; ModelSchema#table_name is the
  # class's @table_name once it's computed (the first query computes it, in Ruby)
  def klass_table_name({:class, c}, %Obj{mod: mod}), do: klass_table_name({:class, c}, mod)

  def klass_table_name({:class, c}, mod) when is_atom(mod) do
    main = mod |> Module.split() |> Enum.drop(-1) |> Module.concat()

    case :persistent_term.get({:corundum_civar, main, c, :"@table_name"}, nil) do
      s when is_binary(s) -> s
      _ -> fallback()
    end
  end

  def klass_table_name(_, _), do: fallback()
end
