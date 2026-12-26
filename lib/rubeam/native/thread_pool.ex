defmodule RuBEAM.Native.ThreadPool do
  @moduledoc """
  Concurrent::ThreadPoolExecutor (shims/concurrent/executor/thread_pool_executor.rb):
  a process that owns the queue and starts one for each task, `max` at a time.
  Any process posts to it. A task works on copies of what its block names, as a
  Thread's does (RuBEAM.Native.Thread).

  It lives until the program ends: nothing here says when a value is dropped.
  """
  alias RuBEAM.{Interpreter, RubyError}

  @doc "max_queue 0: no limit; synchronous: no queue at all"
  def start(max, max_queue, synchronous?) do
    spawn(fn ->
      # (a task that dies must not take the pool with it, but is heard of)
      Process.flag(:trap_exit, true)
      loop(%{max: max, max_queue: max_queue, sync: synchronous?, queue: :queue.new(), tasks: MapSet.new(), state: :running, waiting: [], scheduled: 0, completed: 0, largest: 0})
    end)
  end

  @doc "Whether the task was taken (false: no room, or shut down)"
  def post(pool, args, blk), do: ask(pool, {:post, RuBEAM.Native.SharedMap.share({blk, args})})
  def shutdown(pool), do: ask(pool, :shutdown)
  def kill(pool), do: ask(pool, :kill)
  @doc ~s("running", "shuttingdown" or "shutdown")
  def state(pool), do: pool |> ask(:state) |> to_string()
  def count(pool, what), do: ask(pool, {:count, what})

  @doc "Whether the last task ended within that long (nil: however long)"
  def wait(pool, seconds) do
    ref = Process.monitor(pool)
    send(pool, {:wait, self(), ref})

    done =
      receive do
        {^ref, :done} -> true
        {:DOWN, ^ref, _, _, _} -> true
      after
        if(seconds, do: max(trunc(seconds * 1000), 0), else: :infinity) -> false
      end

    Process.demonitor(ref, [:flush])
    # (an answer that came after the timeout)
    receive(do: ({^ref, :done} -> true), after: (0 -> done))
  end

  defp ask(pool, what) do
    ref = Process.monitor(pool)
    send(pool, {:ask, self(), ref, what})

    receive do
      {^ref, answer} -> Process.demonitor(ref, [:flush]); answer
      {:DOWN, ^ref, _, _, why} -> RubyError.raise!("ThreadError", "the thread pool has ended (#{inspect(why)})")
    end
  end

  defp loop(p) do
    receive do
      {:ask, from, ref, what} ->
        {answer, p} = handle(what, p)
        send(from, {ref, answer})
        p |> settle() |> loop()

      {:wait, from, ref} ->
        loop(settle(%{p | waiting: [{from, ref} | p.waiting]}))

      {:EXIT, pid, _} ->
        if MapSet.member?(p.tasks, pid),
          do: %{p | tasks: MapSet.delete(p.tasks, pid), completed: p.completed + 1} |> next() |> settle() |> loop(),
          else: loop(p)
    end
  end

  defp handle({:post, task}, %{state: :running} = p) do
    cond do
      MapSet.size(p.tasks) < p.max -> {true, run(task, %{p | scheduled: p.scheduled + 1})}
      p.sync or (p.max_queue > 0 and :queue.len(p.queue) >= p.max_queue) -> {false, p}
      true -> {true, %{p | queue: :queue.in(task, p.queue), scheduled: p.scheduled + 1}}
    end
  end

  defp handle({:post, _}, p), do: {false, p}
  # (what's queued still runs)
  defp handle(:shutdown, p), do: {true, if(p.state == :running, do: %{p | state: :shuttingdown}, else: p)}

  defp handle(:kill, p) do
    for pid <- p.tasks, do: Process.exit(pid, :kill)
    {true, %{p | state: :shuttingdown, queue: :queue.new(), tasks: MapSet.new()}}
  end

  defp handle(:state, p), do: {if(p.state == :shuttingdown and ended?(p), do: :shutdown, else: p.state), p}
  defp handle({:count, "queue_length"}, p), do: {:queue.len(p.queue), p}
  defp handle({:count, "active_count"}, p), do: {MapSet.size(p.tasks), p}
  defp handle({:count, "largest_length"}, p), do: {p.largest, p}
  defp handle({:count, "scheduled_task_count"}, p), do: {p.scheduled, p}
  defp handle({:count, "completed_task_count"}, p), do: {p.completed, p}

  defp next(p) do
    case :queue.out(p.queue) do
      {{:value, task}, queue} -> run(task, %{p | queue: queue})
      {:empty, _} -> p
    end
  end

  defp run({blk, args}, p) do
    # (what a task raises ends there, as the gem has it: it logs it for debugging)
    pid =
      :erlang.spawn_opt(
        fn ->
          try do
            Interpreter.call_block(blk, args, nil)
          rescue
            _ -> nil
          catch
            _, _ -> nil
          end
        end,
        [:link, min_heap_size: 100_000]
      )

    tasks = MapSet.put(p.tasks, pid)
    %{p | tasks: tasks, largest: max(p.largest, MapSet.size(tasks))}
  end

  defp ended?(p), do: MapSet.size(p.tasks) == 0 and :queue.is_empty(p.queue)

  # those waiting for the end are told of it
  defp settle(%{state: :shuttingdown, waiting: [_ | _]} = p) do
    if ended?(p), do: (for({from, ref} <- p.waiting, do: send(from, {ref, :done})); %{p | waiting: []}), else: p
  end

  defp settle(p), do: p
end
