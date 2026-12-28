defmodule RuBEAM.Native.Pool do
  @moduledoc """
  Connection pools for ActiveRecord, on Ecto's: `DBConnection.ConnectionPool`
  queues callers, hands a connection's state to one process at a time, and
  replaces it when that process dies while holding it.

  A slot's state is the ActiveRecord adapter (exported by `RuBEAM.Holder`)
  its process has checked out, or nil; idle adapters wait in a stack of their
  own, the last given back on top. A checkout that finds none builds one: it
  is built and connected by the process that checks it out, not by the pool's,
  so a connection error is raised where the query is. A dropped adapter needs
  no explicit close: its NIF handles close the database when collected.

  Pools and the registry belong to one long-lived process, not to whichever
  process asked first.
  """
  use GenServer
  import Bitwise, only: [<<<: 2]

  alias RuBEAM.{Holder, PD}
  require PD
  alias DBConnection.{ConnectionError, ConnectionPool}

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
  # DBConnection's own queue turns callers away by how congested it is (CoDel),
  # not after a time each caller is promised, which is what checkout_timeout is.
  # So nobody queues there: a caller that finds no free connection waits here, in
  # order of arrival, until one comes back or its time is up.
  @doc "Check a connection out: [adapter | nil] (nil: the slot has none yet), or nil on timeout."
  def checkout(key, size, timeout_ms) do
    pid = pool(key, size)
    now = now_ms()

    case take_kept(pid, key) || take(pid, key) do
      nil -> wait(pid, key, {:wait, key, System.unique_integer([:monotonic])}, now + timeout_ms, 50)
      got -> got
    end
  end

  # A slot gives the right to a connection; the connection itself is the one
  # given back last (idle, below). DBConnection hands out the slot idle longest,
  # so with the adapters kept in the slots a steady load went round all of them
  # and opened every one: 128 SQLite connections on 8 cores, 25 MB, for a load
  # that used a few at a time. While checked out, the adapter is in its slot too,
  # so a process that dies holding it still has it closed (Slot.disconnect).
  defp take(pid, key) do
    case ConnectionPool.checkout(pid, [self()], queue: false, timeout: :infinity) do
      {:ok, ref, _mod, _at, _nil} ->
        Process.put({:rubeam_pool_ref, key}, ref)
        state = pop_idle(key)
        out = out(key)
        :atomics.add(out, 1, 1)
        DBConnection.Holder.put_state(ref, {:out, out, state})
        [state && Holder.take(state)]

      {:error, %ConnectionError{}} ->
        nil
    end
  end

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

  @doc "This process ends soon and calls give_back/0 when it does: it may keep connections."
  def keep_here, do: PD.put(@kept, %{})

  @doc "Give back what this process kept."
  def give_back do
    case PD.delete(@kept) do
      kept when is_map(kept) -> for {key, {_pid, adapter}} <- kept, do: checkin(key, expired(adapter))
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
    with %{^key => {pid, {:leased, adapter}}} = kept <- PD.get(@kept) do
      if running(key) == pid do
        PD.put(@kept, Map.delete(kept, key))
        adapter
      end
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
         true <- :atomics.get(out(key), 1) <= most,
         pid when pid != nil <- running(key) do
      PD.put(@kept, Map.put(kept, key, {pid, adapter}))
      true
    else
      _ -> false
    end
  end

  defp take_kept(pid, key) do
    with %{^key => {was, adapter}} = kept <- PD.get(@kept) do
      PD.put(@kept, Map.delete(kept, key))

      if was == pid do
        [expired(adapter)]
      else
        # (its pool was stopped: disconnect!, establish_connection)
        Process.delete({:rubeam_pool_ref, key})
        Holder.drop_held(expired(adapter))
        nil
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

  # how many connections of a pool are out: taken off again where one comes back,
  # or when its process dies (Slot.disconnect)
  defp out(key), do: :persistent_term.get({__MODULE__, :out, key})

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

  # pause: a look every now and then too, for a connection whose process died
  # (nobody reports that one free). Not sooner: each look is a call to the pool,
  # and hundreds waiting kept it from giving out what was free
  defp wait(pid, key, slot, deadline, pause) do
    :ets.insert(@table, {slot, self()})

    got =
      take(pid, key) ||
        receive do
          {:rubeam_pool_free, ^key} -> take(pid, key)
        after
          max(min(pause, deadline - now_ms()), 0) -> take(pid, key)
        end

    :ets.delete(@table, slot)

    cond do
      got != nil ->
        drop_notices(key)
        got

      now_ms() >= deadline ->
        # a notice that came just now is the next one's
        if drop_notices(key), do: notify(key)
        nil

      true ->
        wait(pid, key, slot, deadline, pause)
    end
  end

  defp drop_notices(key) do
    receive do
      {:rubeam_pool_free, ^key} -> (drop_notices(key); true)
    after
      0 -> false
    end
  end

  defp notify(key) do
    with {:wait, ^key, _} = slot <- :ets.next(@table, {:wait, key, -(1 <<< 62)}),
         [{_, pid}] <- :ets.take(@table, slot) do
      send(pid, {:rubeam_pool_free, key})
    end

    nil
  end

  defp now_ms, do: System.monotonic_time(:millisecond)

  @doc """
  Give the connection back; its state leaves this process. (nil: only its place in
  the pool, for a new one.) With `most`, it may stay here for now: see keep/3.
  """
  def checkin(key, adapter, most \\ 0) do
    if not keep(key, adapter, most) do
      if ref = Process.delete({:rubeam_pool_ref, key}) do
        if adapter, do: push_idle(key, Holder.give(adapter))
        :atomics.sub(out(key), 1, 1)
        DBConnection.Holder.put_state(ref, nil)
        DBConnection.Holder.checkin(ref)
        notify(key)
      end
    end

    nil
  end

  @doc "Drop the checked-out connection: the pool starts over with an empty slot."
  def discard(key, adapter) do
    if ref = Process.delete({:rubeam_pool_ref, key}) do
      if adapter, do: Holder.drop_held(adapter)
      RuBEAM.Native.SQLite.let_go_all()
      DBConnection.Holder.disconnect(ref, ConnectionError.exception(message: "removed from the pool", severity: :debug))
      notify(key)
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
    # (one kept here is no longer anyone's)
    take_kept(nil, key)
    GenServer.call(__MODULE__, {:stop, key}, :infinity)
  end

  @doc "[free slots, queued callers, open connections not checked out]; one kept by the caller is free, as in Rails"
  def stat(key) do
    case running(key) do
      nil ->
        [0, 0, 0]

      pid ->
        [m] = ConnectionPool.get_connection_metrics(pid)
        here = kept_here(key)
        [m.ready_conn_count + here, :ets.select_count(@table, [{{{:wait, key, :_}, :_}, [], [true]}]), :ets.select_count(@idle, [{{{key, :_}, :_}, [], [true]}]) + here]
    end
  end

  def started(key), do: running(key) != nil

  defp running(key) do
    ensure_started()

    case :ets.lookup(@table, {:pool, key}) do
      [{_, pid}] -> pid
      [] -> nil
    end
  end

  defp pool(key, size),
    do: running(key) || GenServer.call(__MODULE__, {:start, key, size}, :infinity)

  # --- the owner -------------------------------------------------------------
  defp ensure_started do
    # (not whereis: the name is there before the table)
    if :ets.whereis(@table) == :undefined do
      {:ok, _} = Application.ensure_all_started(:db_connection)
      # (a connection dropped on purpose isn't worth a line)
      Logger.put_module_level(DBConnection.Connection, :warning)

      # (two processes may race here: one of them wins)
      case GenServer.start(__MODULE__, [], name: __MODULE__) do
        {:ok, _} -> :ok
        {:error, {:already_started, _}} -> GenServer.call(__MODULE__, :ready, :infinity)
      end
    end
  end

  @impl true
  def init(_) do
    Process.flag(:trap_exit, true)
    :ets.new(@table, [:named_table, :public, :ordered_set, read_concurrency: true])
    :ets.new(@idle, [:named_table, :public, :ordered_set, write_concurrency: true])
    {:ok, nil}
  end

  # (the slots open by themselves: a first caller finds one)
  defp opened(_pid, 0), do: :ok

  defp opened(pid, n) do
    case ConnectionPool.get_connection_metrics(pid) do
      [%{ready_conn_count: 0}] -> (Process.sleep(1); opened(pid, n - 1))
      _ -> :ok
    end
  end

  @impl true
  def handle_call(:ready, _from, s), do: {:reply, :ok, s}

  def handle_call({:start, key, size}, _from, s) do
    case :ets.lookup(@table, {:pool, key}) do
      [{_, pid}] ->
        {:reply, pid, s}

      [] ->
        opts = [pool_size: size, backoff_min: 1, backoff_max: 100]
        :persistent_term.put({__MODULE__, :out, key}, :atomics.new(1, []))
        {:ok, pid} = DBConnection.start_link(__MODULE__.Slot, opts)
        opened(pid, 100)
        :ets.insert(@table, {{:pool, key}, pid})
        {:reply, pid, s}
    end
  end

  def handle_call({:stop, key}, _from, s) do
    case :ets.take(@table, {:pool, key}) do
      [{_, pid}] -> GenServer.stop(pid, :shutdown)
      [] -> :ok
    end

    # (the idle ones close with it, as those in its slots did)
    for {adapter, _} <- :ets.select(@idle, [{{{key, :_}, :"$1"}, [], [:"$1"]}]), do: Holder.erase_base(adapter)
    :ets.match_delete(@idle, {{key, :_}, :_})

    {:reply, nil, s}
  end

  # a pool that died: the next checkout starts a new one
  @impl true
  def handle_info({:EXIT, pid, _}, s), do: (:ets.match_delete(@table, {{:pool, :_}, pid}); {:noreply, s})
  def handle_info(_, s), do: {:noreply, s}

  defmodule Slot do
    @moduledoc false
    def connect(_opts), do: {:ok, nil}
    def checkout(state), do: {:ok, state}
    def ping(state), do: {:ok, state}
    # (its process died, or gave it up)
    def disconnect(err, {:out, out, state}), do: (:atomics.sub(out, 1, 1); disconnect(err, state))
    def disconnect(_err, {adapter, _}), do: (RuBEAM.Holder.erase_base(adapter); :ok)
    def disconnect(_err, _state), do: :ok
  end
end
