defmodule RuBEAM.Kept do
  require RuBEAM.PD, as: PD
  @moduledoc """
  Records that a class or a constant keeps (`@default ||= Setting.first`) can be read by
  every process, as in Ruby, where a record is otherwise its own process's
  (`RuBEAM.Holder`). For classes that include `RuBEAM::Kept`: a record and its
  associations. A connection, a job or a request isn't one: it stays where it was made.

  When one is stored there its state moves from the process dictionary to
  `persistent_term`, with that of every record it reaches: reading it copies nothing.

  Only the program's main process can change one, for all (0.6 ms, as the VM looks
  through every process when such a term is replaced; a save does it once, `hold/1`). In a
  thread or a request it raises, also in the one that stored it, so that the first request
  does as the second. What such a process works out as it reads (`@x ||= …`, a cast
  value, an association it loads) it keeps for itself, in the process dictionary.

  Nothing says when the last process has let go of one that the class replaced, so it's
  freed by a walk from what's kept (`free/1`), ten to thirty minutes after.
  """
  alias RuBEAM.{Obj, Values}
  alias RuBEAM.Native.{Lock, SharedMap}
  @wait 600_000
  # (what tracks the changes casts the attributes it holds, too)
  @attributes [:"@attributes", :"@mutations_before_last_save", :"@mutations_from_database"]
  # what a validation notes in a record while it runs
  @notes ~w(@errors @validation_context @context_for_validation @_already_called @_nested_records_changed_for_autosave_already_called
            @validating_belongs_to_for @autosaving_belongs_to_for @__inverse)a

  @doc "v, for every process to read; what this process has of it is moved"
  def keep(v) do
    seen = walk(v, %{})
    new = for {id, st} when is_integer(id) and is_map(st) <- seen, do: {id, st}
    # (in the place of another, maybe)
    if new != [], do: send(sweeper(), :replaced)

    for {id, st} <- new do
      share(id, st)
      PD.delete(id)
    end

    # One that's being saved, by the callback that stored it: the others read it as it is
    # now, while the save goes on with what this process has. Shared again when it's done.
    for {id, {:held, st}} <- seen, PD.get({__MODULE__, id}) == :own do
      PD.put({__MODULE__, id}, :wanted)
      for {id, st} when is_integer(id) and st not in [nil, true, false] <- walk(st, %{id => st}), do: share(id, with({:held, st} <- st, do: st))
    end

    v
  end

  @doc "Whether keep/1 would move something of this process's"
  def moves?(v), do: Enum.any?(walk(v, %{}), fn {id, st} -> is_integer(id) and st not in [nil, true, false] end)

  defp share(id, st), do: :persistent_term.put({:rubeam_holder, id}, Map.put(st, :__kept__, {version(), %{}}))

  # `__kept__` in the state: its version, which a process notes with what it worked out from
  # it, and the version in which the program last set each instance variable
  defp version, do: :erlang.unique_integer([:positive, :monotonic])

  @doc "Whether a class keeps it: said in its state, as every read of a published object asks"
  def kept?(id), do: is_map_key(:persistent_term.get({:rubeam_holder, id}, %{}), :__kept__)

  @doc "A kept object's state `st` as this process sees it: with what it has worked out itself"
  def seen(id, st) do
    case PD.get({__MODULE__, :mine, id}) do
      nil -> st
      {v, mine} when elem(:erlang.map_get(:__kept__, st), 0) == v -> Map.merge(st, mine)
      {v, mine} -> Map.merge(st, still(id, v, mine, st))
    end
  end

  def seen(id, key, st) do
    case PD.get({__MODULE__, :mine, id}) do
      nil -> Map.get(st, key)
      {v, %{^key => x}} when elem(:erlang.map_get(:__kept__, st), 0) == v -> x
      {v, _} when elem(:erlang.map_get(:__kept__, st), 0) == v -> Map.get(st, key)
      {v, mine} -> Map.get(still(id, v, mine, st), key, Map.get(st, key))
    end
  end

  # The program has changed the object since: what it set, this process forgets its own of.
  # (Not the rest: `@h ||= {}; @h[k] ||= v` would find no @h.)
  defp still(id, v, mine, %{__kept__: {now, set}} = st) do
    since? = fn k -> Map.get(set, k, 0) > v end

    mine =
      cond do
        association?(st) -> %{}
        since?.(:"@attributes") -> Map.drop(mine, @attributes)
        true -> mine
      end

    # (one that's nil was set to that: `@total = nil` in a save, which may have been nil)
    mine = Map.reject(mine, fn {k, _} -> since?.(k) or (is_map_key(st, k) and Map.get(st, k) == nil and k not in @attributes and k not in @notes) end)
    PD.put({__MODULE__, :mine, id}, {now, mine})
    mine
  end

  defp association?(st), do: match?(%{"@owner": _, "@reflection": _}, st)

  @doc "`@key ||= v` of a kept object: worked out by whoever reads it first, or by each"
  def memo(id, key, v) do
    st = :persistent_term.get({:rubeam_holder, id})
    # (`@x = v if @x.nil?`, compiled to this too, is for one that has none)
    if Map.get(st, key) in [nil, false], do: memo_in(id, key, v), else: change(id, %{key => v})
  end

  @doc "`@key[k] ||= …`: v is @key with the new entry"
  # (the program's entry is in the hash of a process that had made its own, too: that one goes)
  def memo_in(id, key, v), do: if(main?(), do: write(id, %{key => v}, [], true, [key]), else: mine(id, %{key => v}))

  @doc "Whether writing nil where it's nil says something: the program forgets what others may have worked out"
  def resets?(id, key), do: main?() and kept?(id) and key not in @attributes and key not in @notes and not String.starts_with?(Atom.to_string(key), "@_")

  @doc "Set and remove instance variables of a kept object"
  def change(id, set, gone \\ []) do
    shared = :persistent_term.get({:rubeam_holder, id})
    st = seen(id, shared)
    reset = for {k, nil} <- set, resets?(id, k), do: k
    set = for {k, v} <- set, not match?(%{^k => ^v}, st), do: {k, v}

    cond do
      # (how a transaction ended is said by the one thread that runs it, of records it may
      # have stored already: its TransactionState, which is no record)
      main?() or (match?(%{"@children": _, "@state": _}, st) and not is_map_key(st, :"@attributes")) ->
        read = gone == [] and not association?(st) and Enum.all?(set, fn {k, v} -> k != :"@association_cache" and read?(k, Map.get(st, k), v) end)
        write(id, Map.new(set), gone, not (read and reset == []), reset)

      # (its records are changed through methods that ask changeable/1 first)
      association?(st) ->
        mine(id, Map.new(set))

      true ->
        for {k, v} <- set, not read?(k, Map.get(st, k), v), do: refuse(k)
        if gone != [], do: refuse(hd(gone))
        mine(id, Map.new(set))
    end
  end

  defp mine(_, set) when set == %{}, do: nil

  defp mine(id, set) do
    st = :persistent_term.get({:rubeam_holder, id})

    mine =
      case PD.get({__MODULE__, :mine, id}) do
        nil -> noted(id); %{}
        {v, mine} when elem(:erlang.map_get(:__kept__, st), 0) == v -> mine
        {v, mine} -> still(id, v, mine, st)
      end

    PD.put({__MODULE__, :mine, id}, {elem(st.__kept__, 0), Map.merge(mine, set)})
    nil
  end

  # (a thread that lives long forgets what it noted of objects that were freed since)
  defp noted(id) do
    {n, max, ids} = PD.get({__MODULE__, :noted}) || {0, 64, []}

    if n < max do
      PD.put({__MODULE__, :noted}, {n + 1, max, [id | ids]})
    else
      {left, freed} = Enum.split_with(ids, &kept?/1)
      for id <- freed, do: PD.delete({__MODULE__, :mine, id})
      n = length(left)
      PD.put({__MODULE__, :noted}, {n + 1, max(64, 2 * n), [id | left]})
    end
  end

  # (the one process that runs the program's files, for as long as it runs)
  defp main?, do: PD.get(:rubeam_booting) == true

  # `changed?`: not only what reading works out. `also`: what was set, though to what it was.
  defp write(id, set, gone, changed?, also \\ []) do
    SharedMap.share(set)
    old = :persistent_term.get({:rubeam_holder, id})
    new = old |> Map.merge(set) |> Map.drop(gone)

    if new !== old or also != [] do
      new = keep(new)
      changed = if changed?, do: also ++ gone ++ for({k, v} <- set, not match?(%{^k => ^v}, old), do: k), else: []
      :persistent_term.put({:rubeam_holder, id}, if(changed == [], do: new, else: set_now(new, changed)))
      replaced(old)
    end

    nil
  end

  defp set_now(%{__kept__: {_, set}} = st, keys) do
    v = version()
    %{st | __kept__: {v, Enum.into(keys, set, &{&1, v})}}
  end

  @doc "The program changed what an association that isn't loaded would load: a process that has loaded it does again"
  def changed(%Obj{ivars: %{__holder__: id}}) do
    if PD.get(id) == nil and kept?(id), do: :persistent_term.put({:rubeam_holder, id}, set_now(:persistent_term.get({:rubeam_holder, id}), []))
    nil
  end

  defp refuse(what) do
    RuBEAM.RubyError.raise!(
      "NotImplementedError",
      "can't change #{what} of a record that a class or a constant keeps: every thread reads the same one, and only the main program can " <>
        "change it. Load one to change (`Setting.find(Setting.default.id)`), and store that in its place"
    )
  end

  @doc "Whether this process can only read the object"
  def read_only?(%Obj{ivars: %{__holder__: id}}) when is_integer(id), do: PD.get(id) == nil and kept?(id) and not main?()
  def read_only?(_), do: false

  def shared?(%Obj{ivars: %{__holder__: id}}), do: PD.get(id) == nil and kept?(id)

  @doc """
  Raises for an object that this process can only read: asked first by what changes the
  database too. An association that wasn't loaded may be changed: the others load it.
  """
  def changeable(%Obj{ivars: %{__holder__: id}} = o) do
    if read_only?(o) do
      st = :persistent_term.get({:rubeam_holder, id})
      if not association?(st) or st[:"@loaded"] == true or st[:"@target"] not in [nil, []], do: refuse("anything")
    end

    nil
  end

  @doc "Whether an association was loaded, and there's no record"
  def none?(%Obj{ivars: iv}), do: match?(%{"@loaded": true, "@target": nil}, RuBEAM.Holder.state(iv))

  @doc "objects, with this process's own copy of each that it can't change"
  def own(objects), do: Enum.map(objects, &if(read_only?(&1), do: RuBEAM.Holder.dup(&1), else: &1))

  # what reading a record writes in it, for the process that reads
  defp read?(k, _, _) when k in @notes or k == :"@association_cache", do: true
  defp read?(k, was, v) when k in @attributes, do: same?(was, v)
  defp read?(_, _, _), do: false

  # attributes that were read: the cast value is new, or one made of the row
  defp same?(v, v), do: true
  defp same?(nil, %Obj{class: "ActiveModel::Attribute::FromUser"}), do: false
  defp same?(nil, %Obj{ivars: %{"@forced_changes": f}}), do: Values.hn(f) == {:hash, []}
  defp same?(nil, v), do: not is_list(v) or Enum.all?(v, &same?(nil, &1))

  defp same?(%Obj{class: c, ivars: a}, %Obj{class: c, ivars: b}) do
    Enum.all?(b, fn
      {k, _} when k in [:"@value", :"@casted_values"] -> true
      {:"@forced_changes", v} -> Map.get(a, :"@forced_changes") == v
      {k, v} -> same?(Map.get(a, k), v)
    end)
  end

  defp same?(a, b) when is_tuple(a) and is_tuple(b) and elem(a, 0) in [:hash, :mhash] and elem(b, 0) in [:hash, :mhash] do
    {{:hash, a}, {:hash, b}} = {Values.hn(a), Values.hn(b)}
    a = Map.new(a)
    map_size(a) <= length(b) and Enum.all?(b, fn {k, v} -> same?(Map.get(a, k), v) end)
  end

  defp same?(a, b) do
    {a, b} = {RuBEAM.Runtime.unvec(a), RuBEAM.Runtime.unvec(b)}
    is_list(a) and is_list(b) and length(a) == length(b) and Enum.all?(Enum.zip(a, b), fn {a, b} -> same?(a, b) end)
  end

  @doc """
  Around a save, which sets dozens of instance variables, some after a callback that may
  store the record in a class: until settle/1 its state is this process's own. For one
  that's kept, only in the main process, which then shares the state in one go (others read
  the object as it was meanwhile). Whether it does: a save inside the save doesn't.
  `ended`: its transaction has, which the thread that ran it says of one that it stored.
  """
  def hold(o, ended \\ false)

  def hold(%Obj{ivars: %{__holder__: id}}, ended) when is_integer(id) do
    cond do
      held?(id) ->
        false

      PD.get(id) != nil ->
        PD.put({__MODULE__, id}, :own)
        true

      kept?(id) ->
        if not (ended or main?()), do: refuse("anything")
        PD.put(id, seen(id, :persistent_term.get({:rubeam_holder, id})))
        own = with({_, mine} <- PD.delete({__MODULE__, :mine, id}), do: mine)
        PD.put({__MODULE__, id}, {:kept, own || %{}})
        true

      true ->
        false
    end
  end

  def hold(_, _), do: false

  @doc "Whether it's being saved: keep/1 leaves it to the end of that"
  def held?(id), do: PD.get({__MODULE__, id}) != nil

  def settle(%Obj{ivars: %{__holder__: id}} = o) do
    case PD.delete({__MODULE__, id}) do
      :own ->
        nil

      # (stored somewhere by a callback)
      :wanted ->
        keep(o)

      # (what this process had worked out itself, for whoever it works for, stays its own)
      {:kept, own} ->
        st = PD.delete(id)
        shared = :persistent_term.get({:rubeam_holder, id})
        own = Map.filter(own, fn {k, v} -> match?(%{^k => ^v}, st) end)
        st = st |> Map.drop(Map.keys(own)) |> Map.merge(Map.take(shared, Map.keys(own)))
        write(id, Map.delete(st, :__kept__), Map.keys(shared) -- Map.keys(st), true)
        mine(id, own)
    end

    nil
  end

  @doc "To call with what a class kept until now: the records in it may be nobody's"
  def replaced(old) do
    if holds?(old), do: send(sweeper(), :replaced)
    nil
  end

  # id => its state here, or nil when it's kept already (and a class => whether it's kept)
  defp walk(%Obj{class: c, mod: mod, ivars: %{__holder__: id}}, seen) when is_integer(id) do
    with false <- is_map_key(seen, id), %{^c => true} = seen <- Map.put_new_lazy(seen, c, fn -> keepable?(c, mod) end) do
      st = PD.get(id)
      if st != nil and held?(id), do: Map.put(seen, id, {:held, st}), else: walk(st, Map.put(seen, id, st))
    else
      true -> seen
      seen -> seen
    end
  end

  # (what a subscriber's block can reach isn't kept: a subscription may be for a moment,
  # `subscribed(callback) { … }`, and its records went on being the thread's to change)
  defp walk(%Obj{class: "ActiveSupport::Notifications::" <> _}, seen), do: seen
  # (Fanout#groups_for keeps them by the class of their group)
  defp walk({{:class, "ActiveSupport::Notifications::" <> _}, _}, seen), do: seen
  defp walk(v, seen), do: inside(v, seen, &walk/2)


  # (a closure's environment, not the whole program with it)
  defp inside(%{program: _}, acc, _), do: acc
  defp inside(m, acc, f) when is_map(m), do: :maps.fold(fn k, v, acc -> f.(v, f.(k, acc)) end, acc, m)
  defp inside([h | t], acc, f), do: f.(t, f.(h, acc))
  defp inside(t, acc, f) when is_tuple(t), do: t |> Tuple.to_list() |> f.(acc)

  defp inside(fun, acc, f) when is_function(fun) do
    case :erlang.fun_info(fun, :env) do
      {:env, env} when is_list(env) -> f.(env, acc)
      _ -> acc
    end
  end

  defp inside(_, acc, _), do: acc

  defp keepable?(_, nil), do: false
  defp keepable?(c, mod), do: "RuBEAM::Kept" in Values.ancestors(c, RuBEAM.Native.Record.env_of(mod).program)

  defp holds?(v), do: kept_in(v, false)
  defp kept_in(_, true), do: true
  defp kept_in(%Obj{ivars: %{__holder__: id}}, _), do: is_integer(id) and kept?(id)
  defp kept_in(v, acc), do: inside(v, acc, &kept_in/2)

  # --- freeing ---------------------------------------------------------------
  defp sweeper do
    case :persistent_term.get({__MODULE__, :sweeper}, nil) do
      nil -> Lock.with_lock({__MODULE__, :sweeper}, fn -> :persistent_term.get({__MODULE__, :sweeper}, nil) || RuBEAM.Once.put({__MODULE__, :sweeper}, spawn(&wait/0)) end)
      pid -> pid
    end
  end

  defp wait do
    receive do: (:replaced -> :ok)
    Process.sleep(@wait)
    drain()
    # (nobody's twice: one that a request took out of the class and put in another is somebody's)
    first = nobodys()
    if first != [], do: Process.sleep(@wait)
    freed = free(first)
    if freed != %{}, do: Process.sleep(5_000)
    give_back(freed)
    :erlang.garbage_collect()
    wait()
  end

  defp drain do
    receive do: (:replaced -> drain()), after: (0 -> :ok)
  end

  @doc "Free those of ids that nothing kept refers to: gives id => state of what was freed"
  def free(ids) do
    now = MapSet.new(nobodys())

    # (each makes the VM look through every process, and who wants to keep something waits)
    for id <- ids, MapSet.member?(now, id), st = :persistent_term.get({:rubeam_holder, id}, nil), st != nil, into: %{} do
      :persistent_term.erase({:rubeam_holder, id})
      Process.sleep(2)
      {id, st}
    end
  end

  @doc "Of what free/1 gave, what a thread that still had it put in a class again meanwhile"
  def give_back(freed) when freed == %{}, do: nil

  def give_back(freed) do
    all = :persistent_term.get()
    nobodys = all |> unreached(Map.merge(states(all), freed)) |> MapSet.new()
    for {id, st} <- freed, not MapSet.member?(nobodys, id), do: :persistent_term.put({:rubeam_holder, id}, st)
    nil
  end

  @doc "The kept objects that no class, constant or shared object refers to, itself or through others"
  def nobodys do
    all = :persistent_term.get()
    unreached(all, states(all))
  end

  defp states(all), do: for({{:rubeam_holder, id}, %{__kept__: _} = st} <- all, into: %{}, do: {id, st})

  defp unreached(all, states) do
    if states == %{} do
      []
    else
      left =
        Enum.reduce(all, states, fn
          {{:rubeam_holder, id}, _}, left when is_map_key(states, id) -> left
          # (a Concurrent::Map's keys are in the term's)
          {{SharedMap, _, k}, v}, left -> found(k, found(v, left))
          {_, v}, left -> found(v, left)
        end)

      Map.keys(RuBEAM.Holder.shared_values(left, &found/2))
    end
  end

  defp found(_, left) when left == %{}, do: left

  defp found(%Obj{ivars: %{__holder__: id}}, left) do
    case left do
      %{^id => st} -> found(st, Map.delete(left, id))
      _ -> left
    end
  end

  defp found(v, left), do: inside(v, left, &found/2)
end
