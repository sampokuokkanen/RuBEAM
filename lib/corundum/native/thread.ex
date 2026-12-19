defmodule Corundum.Native.Thread do
  require Corundum.PD, as: PD
  @moduledoc """
  `Thread` as a BEAM process. The block's variables are copies, so a thread
  hands its work back as its `value`, not by changing outer variables.

  A finished thread keeps its outcome until the process that started it has
  read it (or ends). The reader keeps it too, so `value` can be asked again.
  """
  alias Corundum.{Interpreter, RubyError}

  def start(blk, args) do
    Corundum.Native.SharedMap.share({blk, args})
    owner = self()

    work = fn ->
      ref = Process.monitor(owner)

      outcome =
        try do
          {:ok, Corundum.Native.SharedMap.share(Interpreter.call_block(blk, args, nil))}
        rescue
          e in RubyError -> {:raise, e.value}
          e -> {:raise, %Corundum.Obj{class: "StandardError", ivars: %{"@message": Exception.message(e)}}}
        catch
          :throw, {:corundum_thread_exit} -> {:ok, nil}
          :throw, _ -> {:raise, %Corundum.Obj{class: "LocalJumpError", ivars: %{"@message": "break from proc-closure"}}}
        end

      PD.put(:corundum_thread_done, true)
      Corundum.Timing.count_reductions()
      answer(outcome, owner, ref)
    end

    :erlang.spawn_opt(work, min_heap_size: 100_000)
  end

  defp answer(outcome, owner, ref) do
    receive do
      {:corundum_thread_join, from, tag} ->
        send(from, {tag, outcome})
        if from != owner, do: answer(outcome, owner, ref)

      {:DOWN, ^ref, _, _, _} ->
        :ok
    end
  end

  @doc "[value] of a finished thread, nil when it isn't within `timeout_ms` (nil: wait); raises what the thread raised"
  def join(pid, timeout_ms) do
    case outcome(pid, timeout_ms) do
      {:ok, v} -> [v]
      {:raise, e} -> raise RubyError, value: e
      nil -> nil
    end
  end

  defp outcome(pid, timeout_ms) do
    case PD.get({:corundum_thread_outcome, pid}) do
      nil ->
        ref = Process.monitor(pid)
        send(pid, {:corundum_thread_join, self(), ref})

        got =
          receive do
            {^ref, o} -> o
            {:DOWN, ^ref, _, _, _} -> {:ok, nil}
          after
            timeout_ms || :infinity -> nil
          end

        Process.demonitor(ref, [:flush])
        # (an answer that came after the timeout)
        got = got || receive(do: ({^ref, o} -> o), after: (0 -> nil))
        if got, do: PD.put({:corundum_thread_outcome, pid}, got)
        got

      o ->
        o
    end
  end

  def alive(pid) do
    PD.get({:corundum_thread_outcome, pid}) == nil and
      case Process.info(pid, :dictionary) do
        {:dictionary, d} -> not List.keymember?(d, :corundum_thread_done, 0)
        nil -> false
      end
  end

  @doc "true when it ended with an exception"
  def failed(pid), do: not alive(pid) and match?({:raise, _}, outcome(pid, nil))

  def kill(pid) do
    if pid == self(), do: throw({:corundum_thread_exit})
    if alive(pid), do: (Process.exit(pid, :kill); PD.put({:corundum_thread_outcome, pid}, {:ok, nil}))
    nil
  end

  def current, do: self()
end
