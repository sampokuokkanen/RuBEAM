defmodule Corundum.Native.Thread do
  require Corundum.PD, as: PD
  @moduledoc """
  `Thread` as a BEAM process. The block's variables are copies, so a thread
  hands its work back as its `value`, not by changing outer variables.

  A finished thread keeps its outcome until the process that started it has
  read it (or ends). The reader keeps it too, so `value` can be asked again.
  """
  alias Corundum.{Interpreter, RubyError}

  @doc """
  `caller_locations(start, length)`: the compiled Ruby frames on the stack,
  innermost first, as [path, line, label]. Frame 0 is the shim's own method.
  A method that ends in a tail call has left the stack (the BEAM keeps no frame
  for it), so a frame Ruby would show can be missing.
  """
  def caller_locations(start, len) do
    old = :erlang.system_flag(:backtrace_depth, 200)
    {:current_stacktrace, stack} = Process.info(self(), :current_stacktrace)
    :erlang.system_flag(:backtrace_depth, old)

    # (lazily: `caller_locations(2, 1)`, as ActiveSupport::EventReporter asks
    # for each event, works out the few frames it takes, not the whole stack)
    frames =
      Stream.flat_map(stack, fn {m, f, _a, info} ->
        with true <- ruby_frame?(m), line when is_integer(line) <- info[:line] || def_line(m, f) || top_line(m, f) do
          {file, l} = Corundum.Loader.decode_line(line)
          [[file || to_string(info[:file] || m.module_info(:compile)[:source] || ""), l, frame_label(f)]]
        else
          _ -> []
        end
      end)

    # (the shim's own method may have left the stack already, by its tail call;
    # one Ruby method can be two functions, rs_x__plain calling prs_x)
    frames =
      frames
      |> Stream.drop_while(fn [_, _, label] -> label in ["caller_locations", "caller"] end)
      |> Stream.dedup_by(fn [file, _, label] -> {file, label} end)
      |> Stream.drop(start || 1)

    if is_integer(len), do: Enum.take(frames, len), else: Enum.to_list(frames)
  end

  defp ruby_frame?(m), do: String.starts_with?(Atom.to_string(m), "Elixir.Corundum.Prog.")

  # a top-level statement with no line of its own (a tagged line past the
  # BEAM's line table): the one the program recorded as it began running it
  # (Compiler: `Process.put(:corundum_line, …)` before each), as only one
  # top-level chunk runs at a time
  defp top_line(m, f) do
    if not String.contains?(Atom.to_string(m), ".C_") and String.starts_with?(Atom.to_string(f), "run_") do
      case Process.get(:corundum_line) do
        l when is_integer(l) -> l
        _ -> 0
      end
    end
  end

  # a class module's frame: the line its method is defined on (the program's
  # env records them: Compiler.program)
  defp def_line(m, f) do
    with [main | _] <- String.split(Atom.to_string(m), ".C_"),
         env = Module.concat([main, "Env__"]),
         true <- function_exported?(env, :__env__, 0),
         [_, kind, name] <- Regex.run(~r/^-?(p?r[bs]|orb)_(.+?)(?:__plain)?(?:\/\d+-fun-\d+-)?$/, Atom.to_string(f)) do
      kind = if String.ends_with?(kind, "s"), do: :s, else: :i
      get_in(env.__env__(), [Access.key(:program), :def_lines, {m, kind, name}])
    else
      _ -> nil
    end
  end

  defp frame_label(f) do
    s = Atom.to_string(f)

    case Regex.run(~r/^-?(?:p?r[bs]|orb)_(.+?)(?:\/\d+-fun-\d+-)?$/, s) do
      [whole, name] ->
        name = String.replace_suffix(name, "__plain", "")
        if String.contains?(whole, "-fun-"), do: "block in " <> name, else: name
      _ -> if String.contains?(s, "main"), do: "<main>", else: s
    end
  end

  @doc "Etc.nprocessors: the CPUs the VM schedules on"
  def nprocessors, do: System.schedulers_online()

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
