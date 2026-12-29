defmodule RuBEAM.Native.Pool do
  @moduledoc """
  Connection pools for ActiveRecord. A connection is an ActiveRecord adapter
  (exported by `RuBEAM.Holder`), which one process at a time has.

  Idle ones wait in a stack, the last given back on top. A checkout that finds none
  builds one: it is built and connected by the process that checks it out, so a
  connection error is raised where the query is. A dropped adapter needs no explicit
  close: its NIF handles close the database when collected.

  How many are out is an atomic counter, so taking one asks no other process: every
  request does it, and as calls to one process (Ecto's DBConnection, before) it
  took 6 us of each and 3-5% of the requests/s.

  A process that dies holding one doesn't give it back, so who holds what is in a
  table, and its row is cleared by whoever sees the death: for a server's request
  the process that waits for its answer (`died/1`), for any other process this
  module's own, which watches it from its first checkout. Its connection is closed,
  as it may be inside a transaction.

  Pools and the registry belong to one long-lived process, not to whichever
  process asked first.
  """
  use GenServer
  import Bitwise, only: [<<<: 2]

  alias RuBEAM.{Holder, PD}
  require PD

  @table :rubeam_registry

  # --- a registry every process can read -----------------------------------
  def token, do: System.unique_integer([:positive])

  def reg_get(k) do
    ensure_started()

    case :ets.lookup(@table, k) do
      [{_, v}] -> v
      [] -> nil
    end
  end

  def reg_put(k, v), do: (ensure_started(); :ets.insert(@table, {k, v}); v)
  def reg_delete(k), do: (v = reg_get(k); :ets.delete(@table, k); v)

  # A ConnectionPool is looked up twice a request and replaced only by
  # establish_connection: read from a persistent term, which copies nothing (the
  # table's row is copied each time, 0.7 us). The table has it too, for reg_values.
  def pool_get(k), do: :persistent_term.get({__MODULE__, k}, nil)

  def pool_put(k, v) do
    reg_put(k, v)
    :persistent_term.put({__MODULE__, k}, RuBEAM.Native.SharedMap.share(v))
    # (each model keeps its pool: RuBEAM.Native.Facts)
    RuBEAM.Native.Notify.bump()
    v
  end

  def pool_delete(k), do: (v = reg_delete(k); :persistent_term.erase({__MODULE__, k}); RuBEAM.Native.Notify.bump(); v)

  @doc "Values whose (list) key starts with `first`, oldest first."
  def reg_values(first) do
    ensure_started()
    @table |> :ets.select([{{[first | :_], :"$1"}, [], [:"$1"]}])
  end

  # --- pools ---------------------------------------------------------------
  # A caller that finds no free connection waits, in order of arrival, until one
  # comes back or its time is up.
  #
  # A pool's counters are one array for each start of it: how many of its connections
  # are out, whether it was stopped (disconnect!, establish_connection), which makes
  # what is still out worthless, and how many wait. A pool is {counters, size}.
  @out 1
  @stopped 2
  @waiting 3

  @doc "Check a connection out: [adapter | nil] (nil: the slot has none yet), or nil on timeout."
  def checkout(key, size, timeout_ms) do
    pool = pool(key, size)

    case take_kept(key) || take(pool, key) do
      nil -> wait(pool, key, now_ms() + timeout_ms)
      got -> got
    end
  end

  # who holds a connection: {{pid, pool key}, counters, the adapter's holder id (nil: a new one's)}
  @held :rubeam_pool_held

  # (killed between the count and the row, a process leaves its place counted:
  # those who wait put that right, `recount`)
  defp take({counters, size}, key) do
    if count_one(counters, size), do: placed(counters, key)
  end

  # a place is this process's: with the connection given back last
  defp placed(counters, key) do
    watched()
    state = pop_idle(key)
    :ets.insert(@held, {{self(), key}, counters, state && Holder.id(elem(state, 0))})
    PD.put({:rubeam_pool_ref, key}, counters)
    [state && Holder.take(state)]
  end

  # (never more than size, not even for a moment: another would find it full)
  defp count_one(counters, size) do
    n = :atomics.get(counters, @out)
    n < size and (:atomics.compare_exchange(counters, @out, n, n + 1) == :ok or count_one(counters, size))
  end

  @watched :rubeam_pool_watched

  defp watched do
    if PD.get(@watched) == nil do
      PD.put(@watched, true)
      send(__MODULE__, {:watch, self()})
    end
  end

  @doc "That process is dead: what it held is closed, and its places are free."
  def died(pid) do
    if :ets.whereis(@held) != :undefined,
      do: for({who, _, _} <- :ets.match_object(@held, {{pid, :_}, :_, :_}), do: let_go(who))

    nil
  end

  defp let_go({_, key} = who) do
    # (taken: only one clears it)
    for {_, counters, id} <- :ets.take(@held, who) do
      if id, do: Holder.erase_base_of(id)
      freed(key, counters)
    end
  end

  # One place is free: it goes to the first in line, still counted. (Left for anyone to
  # take, the process that gave it back took it again for its next query, and the one
  # it had woken found none: a page of ten queries answered 20% fewer requests/s from a
  # pool of 5.) Its row is written for it, should it die before it has read this.
  defp freed(key, counters) do
    with true <- :atomics.get(counters, @waiting) > 0,
         {:wait, ^key, _} = slot <- :ets.next(@table, {:wait, key, -(1 <<< 62)}) do
      case :ets.take(@table, slot) do
        [{_, pid}] ->
          :ets.insert(@held, {{pid, key}, counters, nil})
          # (killed while it waited: whoever saw that saw no row. After this, one is there)
          if Process.alive?(pid) or :ets.take(@held, {pid, key}) == [],
            do: send(pid, {:rubeam_pool_yours, slot}),
            else: freed(key, counters)

        # (it has given up, or another place is its)
        [] ->
          freed(key, counters)
      end
    else
      _ ->
        :atomics.sub(counters, @out, 1)
        # (one that came to wait before that saw none free, and this didn't see it)
        if :atomics.get(counters, @waiting) > 0, do: wake(key)
    end

    nil
  end

  # the first in line looks for itself
  defp wake(key) do
    with {:wait, ^key, _} = slot <- :ets.next(@table, {:wait, key, -(1 <<< 62)}),
         [{_, pid}] <- :ets.lookup(@table, slot),
         do: send(pid, {:rubeam_pool_look, slot})
  end

  # --- what this process has leased ------------------------------------------
  # Asked and written twice a query: a short list in one entry of the process
  # dictionary, [{pool key, pool, adapter, whether lease_connection took it}].
  @leases :rubeam_pool_leases

  @doc "the adapter this process has leased from the pool, or nil"
  def leased(key) do
    case :lists.keyfind(key, 1, PD.get(@leases) || []) do
      {_, _, adapter, _} -> adapter
      false -> nil
    end
  end

  def lease_sticky(key) do
    case :lists.keyfind(key, 1, PD.get(@leases) || []) do
      {_, _, _, sticky} -> sticky
      false -> nil
    end
  end

  def lease(key, pool, adapter, sticky) do
    PD.put(@leases, :lists.keystore(key, 1, PD.get(@leases) || [], {key, pool, adapter, sticky}))
    nil
  end

  def unlease(key) do
    with [_ | _] = all <- PD.get(@leases), do: PD.put(@leases, :lists.keydelete(key, 1, all))
    nil
  end

  @doc "Ends a lease that lease_connection didn't take (or any, with `all`): its adapter, or nil"
  def lease_over(key, all) do
    leases = PD.get(@leases) || []

    case :lists.keyfind(key, 1, leases) do
      {_, _, adapter, sticky} when all or not sticky -> (PD.put(@leases, :lists.keydelete(key, 1, leases)); adapter)
      _ -> nil
    end
  end

  def leased_pools, do: for({_, pool, _, _} <- PD.get(@leases) || [], do: pool)

  # --- kept between a request's queries -------------------------------------
  # Rails gives its connection back after every query, for other threads to use in
  # between. Here that moves its state to another process and back, 14 us a query
  # (2 in CRuby). So a process that lives for one unit of work (a request, a
  # Thread) keeps what Rails gave back until it ends, or until its next query.
  # Rails' side of it is as without: the adapter is expired, and leased again.
  #
  # Only while no more than `keep` connections of the pool are out (half of a pool
  # of RuBEAM's own size; none of one the app chose): what's left is always
  # there for others, so nobody waits for a process that isn't using its own.
  @kept :rubeam_pool_kept

  @doc """
  This process ends soon and calls give_back/0 when it does: it may keep connections.
  With `watched?`, its caller calls died/1 if it ends in any other way.
  """
  def keep_here(watched? \\ false) do
    if watched?, do: PD.put(@watched, true)
    PD.put(@kept, %{})
  end

  @doc "Give back what this process kept."
  def give_back do
    case PD.delete(@kept) do
      kept when is_map(kept) -> for {key, adapter} <- kept, do: checkin(key, expired(adapter))
      _ -> nil
    end

    nil
  end

  @doc """
  Keep the adapter as it is, leased still: for a connection that expiring and
  leasing again would leave the same (ConnectionPool#checkin). Whether it's kept.
  """
  def keep_leased(key, adapter, most), do: keep(key, {:leased, adapter}, most)

  @doc "what keep_leased kept, when nothing has happened to its pool"
  def again(key) do
    with %{^key => {:leased, adapter}} = kept <- PD.get(@kept),
         0 <- :atomics.get(PD.get({:rubeam_pool_ref, key}), @stopped) do
      PD.put(@kept, Map.delete(kept, key))
      adapter
    else
      _ -> nil
    end
  end

  # as AbstractAdapter#expire leaves it
  defp expired({:leased, adapter}),
    do: Holder.put_many(adapter, %{"@owner": nil, "@query_cache": nil, "@idle_since": System.monotonic_time(:nanosecond) / 1.0e9})

  defp expired(adapter), do: adapter

  defp keep(key, adapter, most) do
    with true <- most > 0 and adapter != nil,
         kept when is_map(kept) <- PD.get(@kept),
         counters when counters != nil <- PD.get({:rubeam_pool_ref, key}),
         true <- :atomics.get(counters, @out) <= most,
         0 <- :atomics.get(counters, @stopped) do
      PD.put(@kept, Map.put(kept, key, adapter))
      true
    else
      _ -> false
    end
  end

  defp take_kept(key) do
    with %{^key => adapter} = kept <- PD.get(@kept) do
      PD.put(@kept, Map.delete(kept, key))

      if :atomics.get(PD.get({:rubeam_pool_ref, key}), @stopped) == 0 do
        [expired(adapter)]
      else
        # (its pool was stopped: disconnect!, establish_connection)
        checkin(key, expired(adapter))
      end
    else
      _ -> nil
    end
  end

  defp kept_here(key) do
    case PD.get(@kept) do
      %{^key => _} -> 1
      _ -> 0
    end
  end

  # idle adapters, the one given back last first: {key, -n}. (A table of their
  # own, written on every checkout and checkin: in the registry, which every
  # checkout reads and is set for reading, it made /posts/3 8-10% slower)
  @idle :rubeam_pool_idle

  defp push_idle(key, state), do: :ets.insert(@idle, {{key, -System.unique_integer([:monotonic])}, state})

  defp pop_idle(key) do
    case :ets.next(@idle, {key, -(1 <<< 62)}) do
      {^key, _} = k ->
        case :ets.take(@idle, k) do
          [{_, state}] -> state
          # (another process took it first)
          [] -> pop_idle(key)
        end

      _ ->
        nil
    end
  end

  defp wait({counters, _} = pool, key, deadline) do
    slot = {:wait, key, System.unique_integer([:monotonic])}
    watched()
    :atomics.add(counters, @waiting, 1)
    :ets.insert(@table, {slot, self()})

    try do
      wait(pool, key, slot, deadline, 0)
    after
      :atomics.sub(counters, @waiting, 1)
      looks_dropped(slot)
    end
  end

  # A look every 50 ms too, for a connection whose process died unseen. Not sooner:
  # hundreds waiting would look all the time
  defp wait({counters, size} = pool, key, slot, deadline, odd) do
    cond do
      count_one(counters, size) ->
        # (out of the line; or given a place this moment, and one is enough)
        if :ets.take(@table, slot) == [], do: (yours(slot); freed(key, counters))
        placed(counters, key)

      now_ms() >= deadline and :ets.take(@table, slot) != [] ->
        nil

      true ->
        receive do
          {:rubeam_pool_yours, ^slot} -> placed(counters, key)
          {:rubeam_pool_look, ^slot} -> wait(pool, key, slot, deadline, odd)
        after
          max(min(50, deadline - now_ms()), 0) -> wait(pool, key, slot, deadline, recount(counters, key, odd))
        end
    end
  end

  defp yours(slot), do: receive(do: ({:rubeam_pool_yours, ^slot} -> nil))

  defp looks_dropped(slot) do
    receive do
      {:rubeam_pool_look, ^slot} -> looks_dropped(slot)
    after
      0 -> nil
    end
  end

  # What the dead hold is let go, if nobody saw them die. And a place counted that
  # nobody holds, seen `@odd` looks in a row (a process may be between the two
  # for a moment), is no longer counted.
  @odd 10
  defp recount(counters, key, odd) do
    rows = :ets.match_object(@held, {{:_, key}, counters, :_})
    for {{pid, _} = who, _, _} <- rows, not Process.alive?(pid), do: let_go(who)
    out = :atomics.get(counters, @out)

    cond do
      out <= length(rows) -> 0
      odd < @odd -> odd + 1
      true -> (:atomics.compare_exchange(counters, @out, out, out - 1); 0)
    end
  end

  defp now_ms, do: System.monotonic_time(:millisecond)

  @doc """
  Give the connection back; its state leaves this process. (nil: only its place in
  the pool, for a new one.) With `most`, it may stay here for now: see keep/3.
  """
  def checkin(key, adapter, most \\ 0) do
    if not keep(key, adapter, most) do
      with counters when counters != nil <- PD.delete({:rubeam_pool_ref, key}) do
        if :atomics.get(counters, @stopped) == 0 do
          if adapter, do: push_idle(key, Holder.give(adapter))
          # (the pool may have been stopped this moment, its idle ones closed already)
          if :atomics.get(counters, @stopped) == 1, do: close_idle(key)
        else
          if adapter, do: Holder.drop_held(adapter)
        end

        :ets.delete(@held, {self(), key})
        freed(key, counters)
      end
    end

    nil
  end

  @doc "Drop the checked-out connection: the pool starts over with an empty slot."
  def discard(key, adapter) do
    with counters when counters != nil <- PD.delete({:rubeam_pool_ref, key}) do
      if adapter, do: Holder.drop_held(adapter)
      RuBEAM.Native.SQLite.let_go_all()
      :ets.delete(@held, {self(), key})
      freed(key, counters)
    end

    nil
  end

  @doc "An idle connection, taken out of the pool, or nil"
  def take_idle(key) do
    ensure_started()
    state = pop_idle(key)
    state && Holder.take(state)
  end

  @doc "Put back what take_idle took"
  def put_idle(key, adapter), do: (push_idle(key, Holder.give(adapter)); nil)

  def stop(key) do
    ensure_started()
    GenServer.call(__MODULE__, {:stop, key}, :infinity)
    # (one kept here is no longer anyone's)
    take_kept(key)
    nil
  end

  @doc "[free slots, queued callers, open connections not checked out]; one kept by the caller is free, as in Rails"
  def stat(key) do
    case running(key) do
      nil ->
        [0, 0, 0]

      {counters, size} ->
        here = kept_here(key)
        waiting = :ets.select_count(@table, [{{{:wait, key, :_}, :_}, [], [true]}])
        idle = :ets.select_count(@idle, [{{{key, :_}, :_}, [], [true]}])
        [size - :atomics.get(counters, @out) + here, waiting, idle + here]
    end
  end

  def started(key), do: running(key) != nil

  defp running(key), do: :persistent_term.get({__MODULE__, :pool, key}, nil)

  defp pool(key, size) do
    running(key) || (ensure_started(); GenServer.call(__MODULE__, {:start, key, size}, :infinity))
  end

  # --- the owner -------------------------------------------------------------
  defp ensure_started do
    # (not whereis: the name is there before the table)
    if :ets.whereis(@table) == :undefined do
      # (two processes may race here: one of them wins)
      case GenServer.start(__MODULE__, [], name: __MODULE__) do
        {:ok, _} -> :ok
        {:error, {:already_started, _}} -> GenServer.call(__MODULE__, :ready, :infinity)
      end
    end
  end

  @impl true
  def init(_) do
    :ets.new(@table, [:named_table, :public, :ordered_set, read_concurrency: true])
    :ets.new(@idle, [:named_table, :public, :ordered_set, write_concurrency: true])
    :ets.new(@held, [:named_table, :public, :set, write_concurrency: true])
    {:ok, nil}
  end

  @impl true
  def handle_call(:ready, _from, s), do: {:reply, :ok, s}

  def handle_call({:start, key, size}, _from, s) do
    pool = running(key) || {:atomics.new(3, []), size}
    if running(key) == nil, do: :persistent_term.put({__MODULE__, :pool, key}, pool)
    {:reply, pool, s}
  end

  def handle_call({:stop, key}, _from, s) do
    with {counters, _} <- running(key) do
      :atomics.put(counters, @stopped, 1)
      :persistent_term.erase({__MODULE__, :pool, key})
    end

    close_idle(key)
    {:reply, nil, s}
  end

  defp close_idle(key) do
    for {k, _} <- :ets.select(@idle, [{{{key, :_}, :_}, [], [:"$_"]}]), {_, {adapter, _}} <- :ets.take(@idle, k), do: Holder.erase_base(adapter)
  end

  @impl true
  def handle_info({:watch, pid}, s), do: (Process.monitor(pid); {:noreply, s})
  def handle_info({:DOWN, _, :process, pid, _}, s), do: (died(pid); {:noreply, s})
  def handle_info(_, s), do: {:noreply, s}
end
