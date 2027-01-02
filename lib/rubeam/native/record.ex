defmodule RuBEAM.Native.Record do
  @moduledoc """
  Records built from query results (`instantiate_instance_of`, the patch in
  shims/patches/active_record/persistence.after.rb). A record a query loads
  differs from any other of its class only in `@attributes`: everything
  `init_with_attributes` sets besides (`init_internals` of Core and of each
  module Base includes) comes from the class. So the first record of a class is
  built by Rails, its state is kept as the class's template, and the others are
  that template with their own attributes: one map write instead of eleven
  `init_internals` levels and two callback runs.

  The template is kept with a key the patch computes from what the state
  depends on (the primary key, strict loading); a different key makes a new
  template. It's shared by every process (`persistent_term`: written once per
  class, read without copying).
  """
  alias RuBEAM.{Holder, Obj}

  @doc "keeps `record`'s state as its class's template for `key`; returns the record"
  def keep(%Obj{class: c, ivars: %{__holder__: _} = iv} = record, key) do
    st = Map.drop(Holder.state(iv), [:"@attributes", :__kept__])
    # (only plain values: the template is copied into other records, and read
    # by every process)
    # (kept already by a request that was first: replacing it would make the VM
    # scan every process)
    with false <- match?({^key, _, _}, :persistent_term.get({__MODULE__, c}, nil)), true <- RuBEAM.Native.Memo.plain?(st) do
      new = {key, record, st}
      if not match?({^key, _, _}, RuBEAM.Once.put({__MODULE__, c}, new)), do: :persistent_term.put({__MODULE__, c}, new)
    end

    record
  end

  def keep(record, _key), do: record

  @doc "a record of class c with `attributes`, from its template for `key`; nil when there's none (or it was made for another key)"
  def build({:class, c}, key, attributes) do
    case :persistent_term.get({__MODULE__, c}, nil) do
      {^key, proto, st} -> %{proto | ivars: Holder.new(Map.put(st, :"@attributes", attributes))}
      _ -> nil
    end
  end

  @doc """
  The records of class c for `rows` (laid out for its attributes), from its
  template for `key`, each with a copy of `set`, an attribute set built from
  the first row, with that row swapped for its own: what `_load_from_sql` makes
  for a load with no callbacks or block. nil when the class has no template yet.
  """
  def build_rows({:class, c}, key, rows, %Obj{class: "ActiveModel::LazyIndexedAttributeSet", ivars: siv} = set) when not is_map_key(siv, :__holder__) do
    case :persistent_term.get({__MODULE__, c}, nil) do
      {^key, proto, st} ->
        for row <- RuBEAM.Values.to_list(RuBEAM.Runtime.unvec(rows)) do
          %{proto | ivars: Holder.new(Map.put(st, :"@attributes", %{set | ivars: %{siv | "@row": row}}))}
        end

      _ ->
        nil
    end
  end

  def build_rows(_, _, _, _), do: nil

  @doc """
  `records`, all just loaded, note the owner they were loaded through (`note` = [the belongs_to's name, the owner, its
  key]: associations/association.after.rb). false, and none has it, when one of them has another key in `column`, or
  associations already.
  """
  def note_inverse([%Obj{class: c} | _] = records, column, [_, _, key] = note) do
    if Enum.all?(records, &notes?(&1, c, column, key)) do
      Enum.each(records, &Holder.put(&1, :"@__inverse", note))
      true
    else
      false
    end
  end

  def note_inverse(_, _, _), do: false

  defp notes?(%Obj{class: c, ivars: %{__holder__: id} = iv}, c, column, key) when is_integer(id) do
    case Holder.state(iv) do
      %{"@attributes": set} = st -> Map.get(st, :"@__inverse") == nil and Map.get(st, :"@association_cache") == nil and value_named(set, column) === key
      _ -> false
    end
  end

  defp notes?(_, _, _, _), do: false

  @doc "are `columns` the first of an attribute set's, in its order? Its rows are then used as they are"
  def in_order?(columns, {:hash, pairs}), do: in_order?(RuBEAM.Values.to_list(RuBEAM.Runtime.unvec(columns)), pairs, 0)
  def in_order?(_, _), do: false

  defp in_order?([], _, _), do: true
  defp in_order?([c | cols], [{c, i} | pairs], i), do: in_order?(cols, pairs, i + 1)
  defp in_order?(_, _, _), do: false

  @doc "`result`, an ActiveRecord::Result without rows, with these"
  def result(%Obj{ivars: iv} = result, rows, affected), do: %{result | ivars: %{iv | "@rows": rows, "@affected_rows": affected}}

  # --- reading an attribute ------------------------------------------------
  # `record.title` reads slot 1 of its LazyIndexedAttributeSet: the value cast
  # earlier, or the row's value cast by the column's type, which Rails then
  # caches in the set. Under value semantics that cache is a change to the set,
  # written back into the record on each first read (1.7 µs a read). For the
  # types whose cast from the database is plain (an integer, a string, a float,
  # a boolean) the value is cast here, each time, and the set isn't changed;
  # anything else answers :__rubeam_fallback__ and Rails reads it.

  @fallback {:sym, "__rubeam_fallback__"}

  @doc "the value at slot i of a LazyIndexedAttributeSet, or :__rubeam_fallback__"
  def value_at(%Obj{class: "ActiveModel::LazyIndexedAttributeSet", ivars: iv}, i) when is_integer(i) and i >= 0 and not is_map_key(iv, :__holder__) do
    case iv do
      %{"@attributes": nil, "@casted_values": cv, "@row": row, "@ctx": %Obj{ivars: %{"@types": types}}} ->
        case at(cv, i) do
          # UNCAST (`Object.new`, which has only its identity): not cast yet
          %Obj{class: "Object", ivars: m} when map_size(m) == 0 or (map_size(m) == 1 and is_map_key(m, :__identity__)) ->
            case {at(row, i), at(types, i)} do
              {:__none, _} -> @fallback
              {_, :__none} -> @fallback
              {raw, %Obj{class: tc}} -> cast(tc, raw)
              _ -> @fallback
            end

          :__none ->
            @fallback

          v ->
            v
        end

      _ ->
        @fallback
    end
  end

  def value_at(_, _), do: @fallback

  @doc "the value of attribute `name` (`_read_attribute`: `id`, `[]`), as value_at by its slot"
  def value_named(%Obj{class: "ActiveModel::LazyIndexedAttributeSet", ivars: %{"@indexes": idx}} = set, name) when is_binary(name) do
    case slot(idx, name) do
      i when is_integer(i) -> value_at(set, i)
      _ -> @fallback
    end
  end

  def value_named(_, _), do: @fallback

  # --- readers compiled from the schema cache (RuBEAM.SchemaReaders) -------
  # A model's compiled `title` asks here. Its columns are registered when Rails
  # has defined its attribute methods (define_attribute_methods), so a read
  # before that, or of a class not registered, is Rails' own reader (`super`).

  @doc """
  The value of the class's i-th compiled reader, or :__rubeam_fallback__ (Rails'
  reader). What a read needs besides the record is worked out when the columns
  are registered: `{slot, how its type casts}`, found by the class's module (an
  atom: hashing the class's name took as long as the rest).
  """
  def column(%Obj{mod: mod, ivars: %{__holder__: id}} = record, i) do
    with cols when cols != nil <- :persistent_term.get({:rubeam_columns, mod}, nil),
         {slot, kind} <- elem(cols, i),
         %{"@attributes": %Obj{class: "ActiveModel::LazyIndexedAttributeSet", ivars: %{"@attributes": nil, "@casted_values": cv, "@row": row}}} <- Holder.state(%{__holder__: id}) do
      case nth(cv, slot) do
        # (UNCAST, as in value_at)
        %Obj{class: "Object", ivars: m} when map_size(m) == 0 or (map_size(m) == 1 and is_map_key(m, :__identity__)) -> cast_kind(kind, nth(row, slot))
        :__none -> @fallback
        v -> v
      end
    else
      # (compiled code calls the compiled reader directly: it passes the call on)
      {:defined, _owner, name} -> call_defined(record, name)
      _ -> @fallback
    end
  end

  def column(_, _), do: @fallback

  defp nth([v | _], 0), do: v
  defp nth([_ | l], i), do: nth(l, i - 1)
  defp nth([], _), do: :__none
  defp nth(l, i), do: at(l, i)

  defp cast_kind(_, nil), do: nil
  defp cast_kind(:string, v) when is_binary(v), do: v
  defp cast_kind(:integer, v) when is_integer(v), do: v
  defp cast_kind(tc, v) when is_binary(tc) and v != :__none, do: cast(tc, v)
  defp cast_kind(_, _), do: @fallback

  @doc """
  The compiled readers of `record`'s class answer from now on: `cols` has
  [name, slot, type] of each. A method of that name which the class or a module of
  it got at run time (other than in `generated`, Rails' own module) is called
  instead.
  """
  def register_columns(%Obj{class: c, mod: mod}, cols, generated) when mod != nil do
    main = program_of(mod).main

    cols =
      for col <- list(cols) do
        [name, slot, type] = list(col)
        {name, if(is_integer(slot) and is_struct(type, Obj), do: {slot, kind(type.class)})}
      end

    names = Enum.map(cols, &elem(&1, 0))
    own = defined(mod, c, generated)
    put_columns(mod, for({n, col} <- cols, do: if(own[n], do: {:defined, own[n], n}, else: col)))
    key = {:rubeam_column_classes, main}
    known = :persistent_term.get(key, %{})
    if known[c] != {mod, names, generated}, do: :persistent_term.put(key, Map.put(known, c, {mod, names, generated}))
    nil
  end

  def register_columns(_, _, _), do: nil

  # (written once a class: rewriting a key makes the VM scan every process)
  defp put_columns(mod, cols) do
    t = List.to_tuple(cols)
    if :persistent_term.get({:rubeam_columns, mod}, nil) != t, do: :persistent_term.put({:rubeam_columns, mod}, t)
  end

  @doc "CodeGenerator's methods: [[name, instance_method(x)]], defined in `owner` together"
  def define_methods(%Obj{mod: mod}, owner, methods), do: RuBEAM.Builtins.define_methods(owner, methods, env_of(mod))

  @doc "methods of these names were defined at run time (Runtime.put_dyns): readers registered before them call them"
  def methods_defined(main, new) do
    new = MapSet.new(new)

    for {c, {mod, names, generated}} <- :persistent_term.get({:rubeam_column_classes, main}, %{}),
        Enum.any?(names, &(&1 in new)),
        cols = :persistent_term.get({:rubeam_columns, mod}, nil) do
      owners = defined(mod, c, generated)
      put_columns(mod, for({name, col} <- Enum.zip(names, Tuple.to_list(cols)), do: if(name in new and owners[name] != nil, do: {:defined, owners[name], name}, else: col)))
    end

    :ok
  end

  defp call_defined(%Obj{class: c, mod: mod} = record, name) do
    env = env_of(mod)
    {_, _, generated} = :persistent_term.get({:rubeam_column_classes, env.program.main})[c]
    RuBEAM.Runtime.call_dyn(env, record, RuBEAM.Runtime.dyn_table(env.program.main, defined(mod, c, generated)[name])[name], [], nil, nil)
  end

  defp list(v), do: RuBEAM.Values.to_list(RuBEAM.Runtime.unvec(v))

  @doc "c's attribute methods were undefined (reset_column_information): Rails' readers until they're defined again"
  def unregister_columns(%Obj{mod: mod}) when mod != nil do
    if :persistent_term.get({:rubeam_columns, mod}, nil) != nil, do: :persistent_term.erase({:rubeam_columns, mod})
    nil
  end

  def unregister_columns(_), do: nil

  @doc "the env of the program a class module belongs to, which holds the class table"
  def env_of(mod) do
    [main | _] = String.split(Atom.to_string(mod), ".C_")
    Module.concat([main, "Env__"]).__env__()
  end

  defp program_of(mod), do: env_of(mod).program

  # name -> the first of the class's ancestors with a method of it defined at
  # run time: its own first, then the modules included at run time, latest first
  defp defined(mod, c, generated) do
    %{main: main} = program = program_of(mod)
    skip = with({:class, g} <- generated, do: g)

    for k <- Enum.uniq([c | RuBEAM.Runtime.dyn_includes(main, c) ++ RuBEAM.Values.ancestors(c, program)]),
        k != skip,
        n <- Map.keys(RuBEAM.Runtime.dyn_table(main, k)),
        reduce: %{} do
      acc -> Map.put_new(acc, n, k)
    end
  end

  defp slot({:hash, pairs}, name) do
    case List.keyfind(pairs, name, 0) do
      {_, i} -> i
      nil -> nil
    end
  end

  defp slot({:mhash, m, _}, name), do: Map.get(m, name)
  defp slot(_, _), do: nil

  defp at(l, i) when is_list(l) do
    case Enum.drop(l, i) do
      [v | _] -> v
      [] -> :__none
    end
  end

  defp at({:vt, t}, i) when i < tuple_size(t), do: elem(t, i)
  defp at({:pv, n, _, _} = pv, i) when i < n, do: RuBEAM.PVec.get(pv, i)
  defp at(_, _), do: :__none

  # (each as the type's deserialize: Integer#deserialize, Value#cast with
  # String#cast_value, Float#cast_value, Boolean#cast_value)
  @integers ["ActiveRecord::ConnectionAdapters::SQLite3Adapter::SQLite3Integer", "ActiveModel::Type::Integer", "ActiveModel::Type::BigInteger"]
  @strings ["ActiveModel::Type::String", "ActiveModel::Type::ImmutableString", "ActiveRecord::Type::Text"]

  @boolean "ActiveModel::Type::Boolean"

  defp kind(tc) when tc in @integers, do: :integer
  defp kind(tc) when tc in @strings, do: :string
  defp kind(tc) when is_binary(tc), do: tc

  defp cast(_, nil), do: nil
  # (UNSET, `Module.new`: the row has no value there)
  defp cast(_, {:class, _}), do: @fallback
  defp cast(tc, v) when tc in @integers and is_integer(v), do: v
  defp cast(tc, v) when tc in @strings and is_binary(v), do: v
  defp cast(tc, v) when tc in @strings and is_integer(v), do: Integer.to_string(v)
  defp cast("ActiveModel::Type::Float", v) when is_float(v), do: v
  defp cast("ActiveModel::Type::Float", v) when is_integer(v), do: v * 1.0
  defp cast("ActiveModel::Type::Boolean", 0), do: false
  defp cast("ActiveModel::Type::Boolean", 1), do: true
  defp cast(_, _), do: @fallback

  # --- binds ---------------------------------------------------------------
  # A kept statement's binds (StatementCache::BindMap) for new values, and what the
  # database is given for them. Only integers and strings for a column of
  # Rails' own type for them; nil for anything else, and Rails does it.

  @query_attribute "ActiveRecord::Relation::QueryAttribute"

  @doc "rows as `pluck` gives them, each value cast by its column's type: one value a row, or a list; nil when a cast isn't plain"
  def cast_rows(rows, types) do
    case for(%Obj{class: tc} <- list(types), do: tc) do
      [tc] -> plain(list(rows), &(&1 |> list() |> hd() |> then(fn v -> cast(tc, v) end)), [])
      tcs -> plain(list(rows), &plain_row(tcs, list(&1), []), [])
    end
  end

  defp plain([x | rest], f, acc) do
    case f.(x) do
      @fallback -> nil
      v -> plain(rest, f, [v | acc])
    end
  end

  defp plain([], _, acc), do: :lists.reverse(acc)

  defp plain_row([tc | tcs], [v | vs], acc) do
    case cast(tc, v) do
      @fallback -> @fallback
      v -> plain_row(tcs, vs, [v | acc])
    end
  end

  defp plain_row([], [], acc), do: :lists.reverse(acc)
  defp plain_row(_, _, _), do: @fallback

  @doc "the statement's attributes with `values` in them, an Array or a Hash by column; nil when one isn't plain"
  def bind(substitutes, attributes, {:hash, _} = values), do: bind(list(substitutes), list(attributes), values, [])
  # (a lambda, a large Hash: Rails asks them)
  def bind(_, _, values) when is_map(values) or is_function(values) or (is_tuple(values) and elem(values, 0) not in [:vt, :pv]), do: nil
  def bind(substitutes, attributes, values), do: bind(list(substitutes), list(attributes), list(values), [])

  defp bind([%Obj{class: "ActiveRecord::StatementCache::Substitute", ivars: %{"@key": k}} | subs], [%Obj{class: @query_attribute, ivars: %{"@name": name, "@type": %Obj{class: tc} = type}} = a | attrs], values, acc) do
    v = given(values, k)

    if (is_integer(v) and tc in @integers) or (is_binary(v) and tc in @strings) or (is_boolean(v) and tc == @boolean) do
      a = %{a | ivars: %{"@name": name, "@value_before_type_cast": v, "@type": type, "@original_attribute": nil}}
      bind(subs, attrs, values, [a | acc])
    end
  end

  defp bind([nil | subs], [a | attrs], values, acc), do: bind(subs, attrs, values, [a | acc])
  # (no substitute for the last ones: the list ends before)
  defp bind([], attrs, _values, acc), do: :lists.reverse(acc, attrs)
  defp bind(_, _, _, _), do: nil

  defp given({:hash, pairs}, k), do: with([{_, v} | _] <- Enum.filter(pairs, &(elem(&1, 0) === k)), do: v, else: (_ -> :__none))
  defp given(values, k) when is_integer(k), do: at(values, k)
  defp given(_, _), do: :__none

  @doc "`type_casted_binds` of integers in the range of their columns' type, strings and booleans; nil when there's something else"
  def casted_binds(binds), do: casted(list(binds), [])

  defp casted([%Obj{class: @query_attribute, ivars: %{"@value_before_type_cast": v, "@type": %Obj{class: tc, ivars: %{"@min": min, "@max": max}}}} | rest], acc)
       when is_integer(v) and tc in @integers and is_integer(min) and is_integer(max) and v >= min and v < max,
       do: casted(rest, [v | acc])

  defp casted([%Obj{class: @query_attribute, ivars: %{"@value_before_type_cast": v, "@type": %Obj{class: @boolean}}} | rest], acc) when is_boolean(v),
    do: casted(rest, [if(v, do: 1, else: 0) | acc])

  # (one that isn't UTF-8 has to be encoded, or is refused)
  defp casted([%Obj{class: @query_attribute, ivars: %{"@value_before_type_cast": v, "@type": %Obj{class: tc}}} | rest], acc) when is_binary(v) and tc in @strings,
    do: if(String.valid?(v), do: casted(rest, [v | acc]))

  # (a LIMIT's)
  defp casted([%Obj{class: "ActiveModel::Attribute::WithCastValue", ivars: %{"@value_before_type_cast": v, "@type": %Obj{class: "ActiveModel::Type::Value"}}} | rest], acc)
       when is_integer(v) and v >= -0x8000000000000000 and v <= 0x7FFFFFFFFFFFFFFF,
       do: casted(rest, [v | acc])

  defp casted([], acc), do: :lists.reverse(acc)
  defp casted(_, _), do: nil
end
