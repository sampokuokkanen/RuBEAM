defmodule RuBEAM.Native.Lock do
  @moduledoc """
  Locks between processes, by key, for what processes do share: the program's
  own code. Two requests that need a model's attribute methods at the same
  moment mustn't both define them. (Mutex and Monitor lock nothing: the values
  they guard aren't shared.)

  A process may take a lock it holds again. One that dies lets go of its locks.

  A free lock is taken, and given back, in an ETS table, without a message to
  another process: `{key, holder, waited for?}`. Only one that isn't free goes to
  the server, which marks it as waited for. From then on the server alone gives it
  away, and watches the holder; until then nobody needs to know that a holder
  died, so the first to wait finds out.
  """
  use GenServer
  alias RuBEAM.Native.Deadline

  @table __MODULE__
  # those waiting for a condition, in the order they came: `{{condition, number}, process}`
  @waiters RuBEAM.Native.Lock.Waiters

  def with_lock(key, fun) do
    acquire(key)

    try do
      fun.()
    after
      release(key)
    end
  end

  @doc "A key no other lock has"
  def key, do: {:mutex, make_ref()}

  def owned?(key), do: Process.get({__MODULE__, key}, 0) > 0
  def locked?(key), do: owned?(key) or (:ets.whereis(@table) != :undefined and held?(key))

  def acquire(key), do: (true = acquire(key, :infinity); nil)

  @doc "Whether it got the lock within that many milliseconds."
  def acquire(key, timeout) do
    held = Process.get({__MODULE__, key}, 0)
    got = held > 0 or take(key, self()) or GenServer.call(__MODULE__, {:acquire, key, timeout}, :infinity) == :ok
    if got, do: Process.put({__MODULE__, key}, held + 1)
    got
  end

  def release(key) do
    case Process.get({__MODULE__, key}, 0) do
      1 ->
        Process.delete({__MODULE__, key})
        me = self()
        # (deleted only as it is while nobody waits: a waiter's mark makes it another object)
        :ets.delete_object(@table, {key, me, false})
        if match?([{_, ^me, true}], :ets.lookup(@table, key)), do: GenServer.cast(__MODULE__, {:release, key, me})

      n when n > 1 -> Process.put({__MODULE__, key}, n - 1)
      _ -> :ok
    end

    nil
  end

  @doc """
  Lets go of the lock until somebody signals the condition, or for so many seconds
  (nil: however long it takes). Whether it was signalled; the lock is held again.
  """
  def wait(condition, key, seconds) do
    held = Process.get({__MODULE__, key}, 0)
    me = {condition, :erlang.unique_integer([:monotonic, :positive])}
    # (before the lock is let go: a signal from the next to have it isn't missed)
    :ets.insert(@waiters, {me, self()})
    Process.put({__MODULE__, key}, 1)
    release(key)

    try do
      receive do
        {:rubeam_signal, ^me} -> true
      after
        Deadline.clip(ms(seconds)) ->
          # (not there: a signal is on its way)
          if :ets.take(@waiters, me) == [] do
            receive do
              {:rubeam_signal, ^me} -> true
            end
          else
            Deadline.check!()
            false
          end
      end
    after
      :ets.delete(@waiters, me)
      acquire(key)
      Process.put({__MODULE__, key}, held)
    end
  end

  @doc "Sleeps for so many seconds (nil: until it's killed)"
  def nap(seconds), do: (Deadline.sleep(ms(seconds)); nil)

  defp ms(nil), do: :infinity
  # (a receive waits for 2^32 ms at most, 49 days)
  defp ms(seconds), do: seconds |> Kernel.*(1000) |> round() |> max(0) |> min(0xFFFFFFFF)

  @doc "Wakes the first that waits for the condition"
  def signal(condition), do: (wake(condition); nil)

  def broadcast(condition), do: if(wake(condition), do: broadcast(condition))

  defp wake(condition) do
    with true <- :ets.whereis(@waiters) != :undefined, {^condition, _} = first <- :ets.next(@waiters, {condition, 0}) do
      case :ets.take(@waiters, first) do
        [{_, pid}] -> if Process.alive?(pid), do: (send(pid, {:rubeam_signal, first}); true), else: wake(condition)
        [] -> wake(condition)
      end
    else
      _ -> false
    end
  end

  defp take(key, pid) do
    :ets.insert_new(@table, {key, pid, false})
  rescue
    ArgumentError ->
      # (the first lock of all. Another process may have started the server just
      # now, and it has its name before its table: its answer means it has both)
      GenServer.start(__MODULE__, [], name: __MODULE__)
      :ok = GenServer.call(__MODULE__, :ready, :infinity)
      :ets.insert_new(@table, {key, pid, false})
  end

  # Of the locks waited for: key => {the holder, its monitor, those waiting}
  @impl true
  def init(_) do
    :ets.new(@waiters, [:named_table, :public, :ordered_set])
    :ets.new(@table, [:named_table, :public, write_concurrency: true])
    {:ok, %{}}
  end

  @impl true
  def handle_call(:ready, _, s), do: {:reply, :ok, s}

  def handle_call({:acquire, key, timeout}, {pid, _} = from, s) do
    cond do
      # (given back since it was asked for)
      not is_map_key(s, key) and take(key, pid) -> {:reply, :ok, s}
      timeout == 0 and held?(key) -> {:reply, :timeout, s}
      true ->
        case watched(s, key) do
          nil ->
            handle_call({:acquire, key, timeout}, from, s)

          {holder, mon, waiting} ->
            if timeout != :infinity, do: Process.send_after(self(), {:timeout, key, from}, timeout)
            {:noreply, Map.put(s, key, {holder, mon, :queue.in({pid, from}, waiting)})}
        end
    end
  end

  # (not by one that died with it)
  defp held?(key) do
    case :ets.lookup(@table, key) do
      [{_, pid, _}] -> Process.alive?(pid)
      [] -> false
    end
  end

  # the holder, from now on unable to give the lock back by itself; nil: it just did
  defp watched(s, key) do
    case s do
      %{^key => held} -> held
      _ ->
        if :ets.update_element(@table, key, {3, true}) do
          [{_, holder, _}] = :ets.lookup(@table, key)
          {holder, Process.monitor(holder), :queue.new()}
        end
    end
  end

  @impl true
  def handle_cast({:release, key, pid}, s) do
    case s do
      %{^key => {^pid, mon, waiting}} -> (Process.demonitor(mon, [:flush]); {:noreply, next(s, key, waiting)})
      _ -> {:noreply, s}
    end
  end

  @impl true
  def handle_info({:DOWN, mon, :process, _, _}, s) do
    {:noreply, Enum.reduce(s, s, fn {key, held}, s -> if elem(held, 1) == mon, do: next(s, key, elem(held, 2)), else: s end)}
  end

  # (one that has had the lock meanwhile isn't in the queue)
  def handle_info({:timeout, key, {pid, _} = from}, s) do
    with %{^key => {holder, mon, waiting}} <- s, true <- :queue.member({pid, from}, waiting) do
      GenServer.reply(from, :timeout)
      {:noreply, %{s | key => {holder, mon, :queue.delete({pid, from}, waiting)}}}
    else
      _ -> {:noreply, s}
    end
  end

  def handle_info(_, s), do: {:noreply, s}

  # (one that died waiting gets it and, by its monitor, lets go at once)
  defp next(s, key, waiting) do
    case :queue.out(waiting) do
      {{:value, {pid, from}}, rest} ->
        :ets.insert(@table, {key, pid, true})
        GenServer.reply(from, :ok)
        Map.put(s, key, {pid, Process.monitor(pid), rest})

      {:empty, _} ->
        :ets.delete(@table, key)
        Map.delete(s, key)
    end
  end
end
