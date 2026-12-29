defmodule RuBEAM.Holder do
  require RuBEAM.PD, as: PD
  @moduledoc """
  Objects whose state lives outside the value: an internal tool for shims and
  patches, not a language feature. A class that includes `RuBEAM::Holder`
  (shims/rubeam/holder.rb) keeps its instance variables in the process
  dictionary; the object itself is a small handle, so every copy of it sees the
  same state.

  It is for the few library objects that are identities, not values: a database
  connection, its transactions. The model is Ecto's: DBConnection gives a
  process a `pool_ref`, keeps the connection's state in a table behind it, and
  each operation reads the state there and writes it back. As there, the state
  belongs to one process at a time; `give/1` and `take/1` move it when a
  connection goes to or from its pool.

  Only programs with such a class have holder-aware instance variable code
  (`mode/1`); in the others nothing changes.
  """
  alias RuBEAM.Obj
  @shared RuBEAM.Holder.Shared

  @doc "The ivars map of a new holder-backed object."
  def new(ivars \\ %{}) do
    id = new_id()
    PD.put(id, ivars)
    %{__holder__: id}
  end

  # An object's id is its state's key in the process dictionary: an integer,
  # which the VM's dictionary doesn't hash (a read 31 -> 8 ns, a write 38 -> 12
  # against `{:rubeam_holder, ref}`). Nothing else keeps anything there under one.
  # The VM hands these out 32 apart, and the dictionary's buckets go by the low
  # bits, so those that never change go to the top (with 10,000 objects a read is
  # 13 ns so, 78 without). No two alike in this VM; another one has the same, so
  # what leaves it takes the states with it (pack/1)
  defp new_id do
    u = :erlang.unique_integer([:positive])
    :erlang.bor(:erlang.bsr(u, 5), :erlang.bsl(:erlang.band(u, 31), 53))
  end

  # --- out of this VM, and back (Marshal) ----------------------------------
  @doc "v with the state of every holder it reaches, for unpack/1; v itself when there's none"
  def pack(v) do
    case collect(v, %{}) do
      none when none == %{} -> v
      states -> (for {_, nil} <- states, do: elsewhere(nil); {:rubeam_holders, v, states})
    end
  end

  @doc "What pack/1 made, as new objects: a copy, as Marshal.load's is"
  def unpack({:rubeam_holders, v, states}) do
    states = Map.new(states, fn {id, st} -> {id, Map.delete(st, :__kept__)} end)
    ids = Map.new(states, fn {id, _} -> {id, new_id()} end)
    for {id, st} <- states, do: PD.put(:erlang.map_get(id, ids), renew(st, ids))
    renew(v, ids)
  end

  def unpack(v), do: v

  defp renew(%{__holder__: id} = iv, ids) when is_map_key(ids, id), do: %{iv | __holder__: :erlang.map_get(id, ids)}
  defp renew(m, ids) when is_map(m), do: m |> :maps.to_list() |> Map.new(fn {k, v} -> {renew(k, ids), renew(v, ids)} end)
  defp renew([h | t], ids), do: [renew(h, ids) | renew(t, ids)]
  defp renew(t, ids) when is_tuple(t), do: t |> Tuple.to_list() |> renew(ids) |> List.to_tuple()
  defp renew(v, _ids), do: v

  # --- an object every process shares --------------------------------------
  # (Compiler.SharedObjects: one a constant holds, with a lock of its own.) Its
  # id is `{:shared, ref}` and its instance variables are rows of a table:
  # `{{ref, name}, value}`. Reading one copies it out, but for strings longer
  # than 64 bytes, which processes share.

  @doc "The object `make` creates of that class (its first) is every process's"
  def sharing(class, make) do
    PD.put(:rubeam_sharing, class)
    make.()
  after
    PD.delete(:rubeam_sharing)
  end

  @doc "new/0, for a class whose objects may be shared"
  def new_of(class) do
    if PD.get(:rubeam_sharing) == class, do: (PD.delete(:rubeam_sharing); new_shared()), else: new()
  end

  @doc "new/0, for a class that includes RuBEAM::Shared"
  def new_shared do
    RuBEAM.Native.SharedMap.start_table(@shared)
    %{__holder__: {:shared, make_ref()}}
  end

  # what another process is to read: maps and holders of this one with it
  def share_out(v) when is_binary(v) or is_number(v) or is_atom(v), do: v

  def share_out(v) do
    RuBEAM.Native.SharedMap.share(v)

    # (values nearly always: only a quick walk to see that)
    if inner(v, []) != [] do
      RuBEAM.Kept.keep(v)

      for {id, _} <- collect(v, %{}), st = PD.get(id), st != nil, not RuBEAM.Kept.held?(id) do
        :persistent_term.put({:rubeam_holder, id}, st)
        PD.delete(id)
      end
    end

    v
  end

  @doc "f folded over what the objects every process shares hold (RuBEAM.Kept)"
  def shared_values(acc, f) do
    for t <- [@shared, RuBEAM.Native.SharedTable], :ets.whereis(t) != :undefined, reduce: acc do
      acc -> :ets.foldl(f, acc, t)
    end
  end

  defp shared_row(ref, key, v), do: {{ref, key}, share_out(v)}

  def state(%{__holder__: id}), do: state_of(id)
  def state(ivars), do: ivars

  @doc "An ivar the object's own map doesn't have: in its holder, or nil."
  # (the dictionary read here, not through state_of: every holder ivar read of
  # compiled code comes here, a few hundred a request; ~34 -> 32 ns. Inlined
  # into the compiled read instead it was 30 ns, with 1.6% more code and no
  # request measurably faster)
  def miss(%{__holder__: id}, key) do
    case :erlang.get(id) do
      %{^key => v} -> v
      x when x in [:undefined, nil] -> shared_miss(id, key)
      _ -> nil
    end
  end

  def miss(_, _), do: nil

  defp shared_miss({:shared, ref}, key) do
    case :ets.lookup(@shared, {ref, key}) do
      [{_, v}] -> v
      [] -> nil
    end
  end

  # (state published for every process, Holder.publish: this one has no copy)
  defp shared_miss(id, key) do
    case :persistent_term.get({:rubeam_holder, id}, nil) do
      %{__kept__: _} = st -> RuBEAM.Kept.seen(id, key, st)
      %{^key => v} -> v
      nil -> elsewhere(key)
      _ -> nil
    end
  end

  # No state here and none published: another process made the object. Its state can't be
  # read from here, and nil would look like a value.
  defp elsewhere(key) do
    what = if key, do: "read #{key} of", else: "use"

    RuBEAM.RubyError.raise!(
      "NotImplementedError",
      "can't #{what} an object that another thread made: a job, a record, a connection or a mailer stays in its thread. " <>
        "Give the thread its id or its attributes, or make the object there"
    )
  end

  def get(%{__holder__: {:shared, _} = id}, key), do: shared_miss(id, key)
  def get(%{__holder__: id}, key) do
    case PD.get(id) do
      nil -> shared_miss(id, key)
      st -> Map.get(st, key)
    end
  end

  def get(ivars, key), do: Map.get(ivars, key)
  def key?(%{__holder__: {:shared, ref}}, key), do: :ets.member(@shared, {ref, key})
  def key?(ivars, key), do: is_map_key(state(ivars), key)

  # (most writes put back what was there: a call that may have changed the ivar)
  def put(%Obj{ivars: %{__holder__: {:shared, ref}}} = o, key, v), do: (:ets.insert(@shared, shared_row(ref, key, v)); o)

  def put(%Obj{ivars: %{__holder__: id}} = o, key, v) do
    case PD.get(id) do
      %{^key => ^v} -> o
      nil -> (published_put(id, key, v); o)
      st -> (PD.put(id, Map.put(st, key, v)); o)
    end
  end

  def put(%Obj{ivars: iv} = o, key, v) do
    case iv do
      %{^key => ^v} -> o
      _ -> %{o | ivars: Map.put(iv, key, v)}
    end
  end

  @doc "put/3 of several ivars (key => value): one write"
  # (all at once: no other process sees some of them set)
  def put_many(%Obj{ivars: %{__holder__: {:shared, ref}}} = o, kvs) do
    :ets.insert(@shared, for({k, v} <- kvs, do: shared_row(ref, k, v)))
    o
  end

  def put_many(%Obj{ivars: %{__holder__: id}} = o, kvs) do
    # (a new object's has none yet: it's the map as it is)
    case PD.get(id) do
      nil -> write(id, kvs)
      st -> PD.put(id, :maps.merge(st, kvs))
    end

    o
  end

  def put_many(%Obj{ivars: iv} = o, kvs), do: %{o | ivars: :maps.merge(iv, kvs)}

  def drop(%Obj{ivars: %{__holder__: {:shared, ref}}} = o, key), do: (:ets.delete(@shared, {ref, key}); o)

  def drop(%Obj{ivars: %{__holder__: id}} = o, key) do
    write(id, %{}, [key])
    o
  end

  def drop(%Obj{ivars: iv} = o, key), do: %{o | ivars: Map.delete(iv, key)}

  def merge(%{__holder__: {:shared, ref}} = iv, new) do
    :ets.insert(@shared, Enum.map(new, fn {k, v} -> shared_row(ref, k, v) end))
    iv
  end

  def merge(%{__holder__: id} = iv, new) do
    write(id, new)
    iv
  end

  def merge(iv, new), do: Map.merge(iv, new)

  @doc "put/3 for `@key ||= v`, which reading an object may do: one that a class keeps, too (RuBEAM.Kept)"
  def memo(%Obj{ivars: %{__holder__: id}} = o, key, v) when is_integer(id) do
    if PD.get(id) == nil and RuBEAM.Kept.kept?(id), do: (RuBEAM.Kept.memo(id, key, v); o), else: put(o, key, v)
  end

  def memo(o, key, v), do: put(o, key, v)

  @doc "the same for `@key[k] ||= …`: v is @key with the new entry"
  def memo_in(%Obj{ivars: %{__holder__: id}} = o, key, v) when is_integer(id) do
    if PD.get(id) == nil and RuBEAM.Kept.kept?(id) and get(o.ivars, key) !== v, do: (RuBEAM.Kept.memo_in(id, key, v); o), else: put(o, key, v)
  end

  def memo_in(o, key, v), do: put(o, key, v)

  # (one that a class keeps is changed for every process, or not at all; another that's
  # published, here only)
  defp write(id, set, gone \\ []) do
    if PD.get(id) == nil and RuBEAM.Kept.kept?(id),
      do: RuBEAM.Kept.change(id, set, gone),
      else: PD.put(id, state_of(id) |> Map.merge(set) |> Map.drop(gone))
  end

  defp published_put(id, key, v) do
    # (`@total = nil` by the program is for every process, though it was nil here)
    if not match?(%{^key => ^v}, state_of(id)) or (v == nil and RuBEAM.Kept.resets?(id, key)), do: write(id, %{key => v})
  end

  def holder?(%Obj{ivars: %{__holder__: _}}), do: true
  def holder?(_), do: false

  def dup(%Obj{ivars: %{__holder__: _} = iv} = o), do: %{o | ivars: new(Map.delete(state(iv), :__kept__))}

  @doc "Forget an object's state (its handles read as empty)."
  def release(%Obj{ivars: %{__holder__: {:shared, ref}}}), do: (:ets.match_delete(@shared, {{ref, :_}, :_}); nil)
  def release(%Obj{ivars: %{__holder__: id}}), do: (PD.delete(id); nil)
  def release(_), do: nil

  defp state_of({:shared, ref}), do: Map.new(:ets.match(@shared, {{ref, :"$1"}, :"$2"}), fn [k, v] -> {k, v} end)

  defp state_of(id), do: PD.get(id) || published_state(id) || elsewhere(nil)

  defp published_state(id) do
    case :persistent_term.get({:rubeam_holder, id}, nil) do
      %{__kept__: _} = st -> RuBEAM.Kept.seen(id, st)
      st -> st
    end
  end

  @doc "state/1, or nil for an object of another process: for walks over whole values"
  def known_state(%{__holder__: {:shared, _}} = iv), do: state(iv)
  def known_state(%{__holder__: id}), do: PD.get(id) || published_state(id)
  def known_state(ivars), do: ivars

  @doc """
  Make an object's state (and that of every holder reachable from it) readable
  in every process: for what's set up at boot and then only read, like a route
  set. A process that changes it changes its own copy.
  """
  def publish(v) do
    RuBEAM.Native.SharedMap.share(v)

    for {id, _} <- collect(v, %{}), st = PD.get(id), st != nil, not RuBEAM.Kept.held?(id) do
      :persistent_term.put({:rubeam_holder, id}, st)
      PD.delete(id)
    end

    RuBEAM.Native.Notify.bump()

    v
  end

  @doc """
  What this process has set on objects published to all of them: [[the names of the
  object's instance variables, those set]]. A request that works out a setting and
  keeps it so (`@app_env_config ||= …`) keeps it for itself: the next one does it again.
  """
  def set_here do
    for {id, st} when is_integer(id) <- :erlang.get(), base = :persistent_term.get({:rubeam_holder, id}, nil), base != nil,
        set = (for {k, v} <- st, not match?(%{^k => ^v}, base), do: Atom.to_string(k)), set != [],
        do: [base |> Map.keys() |> Enum.map(&Atom.to_string/1) |> Enum.sort(), Enum.sort(set)]
  end

  # --- moving between processes -------------------------------------------
  # A connection's state is big (types, schema, configuration) and goes to the
  # pool and back for every request, nearly all of it unchanged. So the first
  # time it's given back it is published as the base, read by every process
  # without copying, and from then on only what differs from the base travels.
  # When the difference has grown (statements prepared since), it becomes part
  # of a new base: rarely, as replacing one makes the VM scan every process.
  # One process publishes at a time, and nobody waits to: the VM writes persistent
  # terms one by one, and of 100 connections opened together under load the last
  # held up its request for 0.9 s. Until its turn comes a connection has no base
  # (its limit is nil), and its whole state travels.
  @rebase_words 20_000

  @doc """
  Take the state of v (and of every holder reachable from it) out of this
  process, for another one to `take/1`.
  """
  def give(%Obj{ivars: %{__holder__: root}} = v) do
    case PD.delete({:rubeam_held, root}) do
      nil ->
        ids = for {id, _} <- collect(v, %{}), PD.get(id) != nil, do: id
        if publish_now(v, root, @rebase_words), do: {v, %{}}, else: carry(v, {ids, nil}, changes(ids))

      {_, nil} = held ->
        if publish_now(v, root, @rebase_words), do: {v, %{}}, else: carry(v, held, changes(elem(held, 0)))

      {ids, limit} = held ->
        delta = changes(ids)
        grown? = map_size(delta) > 0 and :erts_debug.flat_size(delta) > limit
        if grown? and publish_now(v, root, limit * 2), do: {v, %{}}, else: carry(v, held, delta)
    end
  end

  defp carry(v, held, delta) do
    RuBEAM.Native.SharedMap.share(delta)
    forget(held, delta)
    {v, delta}
  end

  # false when another process is publishing
  defp publish_now(v, root, limit) do
    turn = turn()

    if :atomics.compare_exchange(turn, 1, 0, 1) == :ok do
      try do
        publish_base(v, root, limit)
        true
      after
        :atomics.put(turn, 1, 0)
      end
    else
      false
    end
  end

  defp turn, do: :persistent_term.get({__MODULE__, :turn}, nil) || RuBEAM.Once.put({__MODULE__, :turn}, :atomics.new(1, []))

  @doc "Install what `give/1` returned in this process."
  def take({%Obj{ivars: %{__holder__: root}} = v, delta}) do
    PD.put({:rubeam_held, root}, :persistent_term.get({:rubeam_base, root}, nil) || {Map.keys(delta), nil})

    for {id, {changed, dropped}} <- delta do
      st = :persistent_term.get({:rubeam_holder, id}, %{}) |> Map.merge(changed) |> Map.drop(dropped)
      PD.put(id, st)
    end

    v
  end

  @doc "Remove v's state from this process for good (a connection that's closed)."
  def drop_held(%Obj{ivars: %{__holder__: root}} = v) do
    case PD.delete({:rubeam_held, root}) do
      nil -> for {id, _} <- collect(v, %{}), do: PD.delete(id)
      {ids, _} = held -> forget(held, changes(ids)); erase_base(v)
    end

    # (who still has the object reads that it has nothing, as `active?` after `disconnect!`)
    PD.put(root, %{})
    nil
  end

  @doc "Remove the base of a connection that's gone."
  def erase_base(%Obj{} = v), do: erase_base_of(id(v))

  def id(%Obj{ivars: %{__holder__: id}}), do: id

  def erase_base_of(root) do
    with {ids, _} <- :persistent_term.get({:rubeam_base, root}, nil) do
      :persistent_term.erase({:rubeam_base, root})
      for id <- ids, do: :persistent_term.erase({:rubeam_holder, id})
    end

    nil
  end

  defp publish_base(v, root, limit) do
    RuBEAM.Native.SharedMap.share(v)
    old = case :persistent_term.get({:rubeam_base, root}, nil) do
      {ids, _} -> ids
      nil -> []
    end

    # (a holder another owner published, like a route set, stays its own)
    own = for {id, st} <- collect(v, %{}), id in old or PD.get(id) != nil, do: {id, st}

    changed? =
      for {id, st} <- own, reduce: false do
        changed? ->
          PD.delete(id)

          case :persistent_term.get({:rubeam_holder, id}, nil) do
            ^st -> changed?
            was -> (:persistent_term.put({:rubeam_holder, id}, st); changed? or was != nil)
          end
      end

    # (a new connection's state is nothing another process has read: when each
    # one opened made every request work its kept answers out again, 100 opening
    # under load wrote 7 of them 1,800 times, and the VM's scans for that kept
    # 3 cores busy for seconds)
    if changed?, do: RuBEAM.Native.Notify.bump()

    ids = Enum.map(own, &elem(&1, 0))
    for id <- old -- ids, do: :persistent_term.erase({:rubeam_holder, id})
    :persistent_term.put({:rubeam_base, root}, {ids, limit})
  end

  defp forget({ids, _}, delta) do
    for id <- ids, do: PD.delete(id)
    for {id, _} <- delta, do: PD.delete(id)
  end

  # id => {instance variables set since the base, those removed}
  defp changes(ids), do: Enum.reduce(ids, %{}, &changed/2)

  defp changed(id, delta) do
    with false <- is_map_key(delta, id), st when st != nil <- PD.get(id) do
      base = :persistent_term.get({:rubeam_holder, id}, %{})
      set = :maps.filter(fn k, v -> not match?(%{^k => ^v}, base) end, st)
      gone = for {k, _} <- base, not is_map_key(st, k), do: k

      if set == %{} and gone == [] do
        delta
      else
        # what's new may hold holders the base doesn't know
        Enum.reduce(inner(set, []), Map.put(delta, id, {set, gone}), &changed/2)
      end
    else
      _ -> delta
    end
  end

  # (one that's shared goes nowhere: it's read where it is)
  defp inner(%Obj{ivars: %{__holder__: {:shared, _}}}, acc), do: acc
  defp inner(%Obj{ivars: %{__holder__: id}}, acc), do: [id | acc]
  defp inner(%_{} = s, acc), do: inner(Map.from_struct(s), acc)
  defp inner(m, acc) when is_map(m), do: :maps.fold(fn k, v, acc -> inner(v, inner(k, acc)) end, acc, m)
  defp inner([h | t], acc), do: inner(t, inner(h, acc))
  defp inner(t, acc) when is_tuple(t), do: t |> Tuple.to_list() |> inner(acc)
  defp inner(_, acc), do: acc

  defp collect(%Obj{ivars: %{__holder__: {:shared, _}}}, seen), do: seen

  defp collect(%Obj{ivars: %{__holder__: id} = iv}, seen) do
    if is_map_key(seen, id) do
      seen
    else
      st = known_state(iv)
      collect(st, Map.put(seen, id, st))
    end
  end

  defp collect(%_{} = s, seen), do: collect(Map.from_struct(s), seen)
  defp collect(%{} = m, seen), do: Enum.reduce(m, seen, fn {k, v}, seen -> collect(v, collect(k, seen)) end)
  defp collect([h | t], seen), do: collect(t, collect(h, seen))
  defp collect(t, seen) when is_tuple(t), do: t |> Tuple.to_list() |> Enum.reduce(seen, &collect/2)
  defp collect(_, seen), do: seen

  # --- a process that lives on ---------------------------------------------
  @doc """
  Forget the state of every holder nothing in this process refers to. The BEAM
  collects a handle, not the state kept under it: a request's ends with its
  process, but a WebSocket's process would keep every record it ever loaded.
  Only for when no Ruby is running, as what the stack refers to isn't seen:
  the roots are the process dictionary's other entries.

  Any integer met that is a holder's id counts as one, so an id kept on its own keeps its state.
  """
  def sweep do
    {holders, roots} = Enum.split_with(:erlang.get(), &is_integer(elem(&1, 0)))
    held = Map.new(holders)
    dead = mark(roots, held)
    for id <- Map.keys(dead), do: PD.delete(id)
    map_size(dead)
  end

  # `left`: the holders not met yet. (Each is walked once: its state is taken out
  # of the map as it's met.)
  defp mark([h | t], left), do: mark(t, mark(h, left))

  defp mark(id, left) when is_integer(id) do
    case left do
      %{^id => st} -> mark(st, Map.delete(left, id))
      _ -> left
    end
  end

  # (a program's class table, in a block's environment: no state of this process)
  defp mark(%{classes: _, main: _}, left), do: left
  defp mark(%{} = m, left), do: :maps.fold(fn k, v, left -> mark(v, mark(k, left)) end, left, m)
  defp mark(t, left) when is_tuple(t), do: mark_tuple(t, tuple_size(t), left)

  defp mark(f, left) when is_function(f) do
    {:env, env} = :erlang.fun_info(f, :env)
    mark(env, left)
  end

  defp mark(_, left), do: left

  defp mark_tuple(_, 0, left), do: left
  defp mark_tuple(t, i, left), do: mark_tuple(t, i - 1, mark(:erlang.element(i, t), left))

  # --- code generation -----------------------------------------------------
  @doc "Is the program being compiled one with holder classes?"
  def mode, do: PD.get(:rubeam_holders, false)
  def mode(on?), do: PD.put(:rubeam_holders, on?)
end
