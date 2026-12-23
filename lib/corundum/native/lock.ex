defmodule Corundum.Native.Lock do
  @moduledoc """
  Locks between processes, by key, for what processes do share: the program's
  own code. Two requests that need a model's attribute methods at the same
  moment mustn't both define them. (Mutex and Monitor lock nothing: the values
  they guard aren't shared.)

  A process may take a lock it holds again. One that dies lets go of its locks.
  """
  use GenServer

  def with_lock(key, fun) do
    acquire(key)

    try do
      fun.()
    after
      release(key)
    end
  end

  def acquire(key) do
    case Process.get({__MODULE__, key}, 0) do
      0 -> call({:acquire, key})
      _ -> :ok
    end

    Process.put({__MODULE__, key}, Process.get({__MODULE__, key}, 0) + 1)
    nil
  end

  def release(key) do
    case Process.get({__MODULE__, key}, 0) do
      1 -> (Process.delete({__MODULE__, key}); GenServer.cast(__MODULE__, {:release, key, self()}))
      n when n > 1 -> Process.put({__MODULE__, key}, n - 1)
      _ -> :ok
    end

    nil
  end

  defp call(msg) do
    if Process.whereis(__MODULE__) == nil, do: GenServer.start(__MODULE__, [], name: __MODULE__)
    GenServer.call(__MODULE__, msg, :infinity)
  end

  # key => {holder, its monitor, those waiting}
  @impl true
  def init(_), do: {:ok, %{}}

  @impl true
  def handle_call({:acquire, key}, {pid, _} = from, s) do
    case s do
      %{^key => {holder, mon, waiting}} -> {:noreply, %{s | key => {holder, mon, :queue.in({pid, from}, waiting)}}}
      _ -> {:reply, :ok, Map.put(s, key, {pid, Process.monitor(pid), :queue.new()})}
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

  def handle_info(_, s), do: {:noreply, s}

  # (one that died waiting gets it and, by its monitor, lets go at once)
  defp next(s, key, waiting) do
    case :queue.out(waiting) do
      {{:value, {pid, from}}, rest} -> (GenServer.reply(from, :ok); Map.put(s, key, {pid, Process.monitor(pid), rest}))
      {:empty, _} -> Map.delete(s, key)
    end
  end
end
