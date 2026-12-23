defmodule Corundum.Native.Pool do
  @moduledoc """
  Connection pools for ActiveRecord, on Ecto's: `DBConnection.ConnectionPool`
  queues callers, hands a connection's state to one process at a time, and
  replaces it when that process dies while holding it.

  The state here is an ActiveRecord adapter object exported by
  `Corundum.Holder`, or nil until a process first uses that slot. The adapter
  is built and connected by the process that checks it out, not by the pool's,
  so a connection error is raised where the query is. A dropped adapter needs
  no explicit close: its NIF handles close the database when collected.

  Pools and the registry belong to one long-lived process, not to whichever
  process asked first.
  """
  use GenServer
  import Bitwise, only: [<<<: 2]

  alias Corundum.Holder
  alias DBConnection.{ConnectionError, ConnectionPool}

  @table :corundum_registry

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

    case take(pid, key) do
      nil -> wait(pid, key, {:wait, key, System.unique_integer([:monotonic])}, now + timeout_ms, 50)
      got -> got
    end
  end

  defp take(pid, key) do
    case ConnectionPool.checkout(pid, [self()], queue: false, timeout: :infinity) do
      {:ok, ref, _mod, _at, state} ->
        Process.put({:corundum_pool_ref, key}, ref)
        [state && Holder.take(state)]

      {:error, %ConnectionError{}} ->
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
          {:corundum_pool_free, ^key} -> take(pid, key)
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
      {:corundum_pool_free, ^key} -> (drop_notices(key); true)
    after
      0 -> false
    end
  end

  defp notify(key) do
    with {:wait, ^key, _} = slot <- :ets.next(@table, {:wait, key, -(1 <<< 62)}),
         [{_, pid}] <- :ets.take(@table, slot) do
      send(pid, {:corundum_pool_free, key})
    end

    nil
  end

  defp now_ms, do: System.monotonic_time(:millisecond)

  @doc "Give the connection back; its state leaves this process."
  def checkin(key, adapter) do
    if ref = Process.delete({:corundum_pool_ref, key}) do
      state = Holder.give(adapter)
      DBConnection.Holder.put_state(ref, state)
      DBConnection.Holder.checkin(ref)
      notify(key)
    end

    nil
  end

  @doc "Drop the checked-out connection: the pool starts over with an empty slot."
  def discard(key, adapter) do
    if ref = Process.delete({:corundum_pool_ref, key}) do
      if adapter, do: Holder.drop_held(adapter)
      Corundum.Native.SQLite.let_go_all()
      DBConnection.Holder.disconnect(ref, ConnectionError.exception(message: "removed from the pool", severity: :debug))
      notify(key)
    end

    nil
  end

  def stop(key), do: (ensure_started(); GenServer.call(__MODULE__, {:stop, key}, :infinity))

  @doc "[idle connections, queued callers]"
  def stat(key) do
    case running(key) do
      nil -> [0, 0]
      pid -> [m] = ConnectionPool.get_connection_metrics(pid); [m.ready_conn_count, :ets.select_count(@table, [{{{:wait, key, :_}, :_}, [], [true]}])]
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
    def disconnect(_err, {adapter, _}), do: (Corundum.Holder.erase_base(adapter); :ok)
    def disconnect(_err, _state), do: :ok
  end
end
