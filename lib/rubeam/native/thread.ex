defmodule RuBEAM.Native.Thread do
  require RuBEAM.PD, as: PD
  @moduledoc """
  `Thread` as a BEAM process. The block's variables are copies, so a thread
  hands its work back as its `value`, not by changing outer variables.

  A finished thread keeps its outcome until the process that started it has
  read it (or ends). The reader keeps it too, so `value` can be asked again.
  """
  alias RuBEAM.{Interpreter, RubyError}

  @doc """
  `caller_locations(start, length)`: the compiled Ruby frames on the stack,
  innermost first, as [path, line, label]. Frame 0 is the shim's own method.
  A method that ends in a tail call has left the stack (the BEAM keeps no frame
  for it), so a frame Ruby would show can be missing.
  """
  def caller_locations(start, len) do
    # (a few frames, as EventReporter asks for one per event, come from a
    # shallow stack first: the BEAM builds each frame it returns, file and line
    # included. The frames taken from a stream don't depend on how much of the
    # stack follows them, so when enough came back they're the ones a deep
    # read would give.)
    if is_integer(len) and is_integer(start) and start + len <= 8 do
      found = locations(stack(32), start, len)
      if length(found) == len, do: found, else: locations(stack(200), start, len)
    else
      locations(stack(200), start, len)
    end
  end

  defp stack(depth) do
    old = :erlang.system_flag(:backtrace_depth, depth)
    {:current_stacktrace, stack} = Process.info(self(), :current_stacktrace)
    :erlang.system_flag(:backtrace_depth, old)
    stack
  end

  # (the shim's own method may have left the stack already, by its tail call,
  # so leading caller_locations/caller frames are skipped; one Ruby method can
  # be two functions, rs_x__plain calling prs_x, so a frame of the same file
  # and label as the one before is one frame. Walked by hand, and only as far
  # as the frames asked for: EventReporter asks for one, for each event.)
  defp locations(stack, start, len), do: walk(stack, start || 1, len, true, nil, [])

  defp walk(_, _, 0, _, _, acc), do: Enum.reverse(acc)
  defp walk([], _, _, _, _, acc), do: Enum.reverse(acc)

  defp walk([{m, f, _a, info} | rest], drop, len, leading, last, acc) do
    case frame(m, f, info) do
      nil ->
        walk(rest, drop, len, leading, last, acc)

      {file, l, label} ->
        key = {file, label}

        cond do
          leading and label in ["caller_locations", "caller"] -> walk(rest, drop, len, true, last, acc)
          key == last -> walk(rest, drop, len, false, last, acc)
          drop > 0 -> walk(rest, drop - 1, len, false, key, acc)
          true -> walk(rest, 0, if(len, do: len - 1), false, key, [[file_name(file, m), l, label] | acc])
        end
    end
  end

  # (the file as the frame has it, a binary or the BEAM's charlist: made a
  # string only for the frames returned)
  defp frame(m, f, info) do
    with true <- ruby_frame?(m), line when is_integer(line) <- info[:line] || def_line(m, f) || top_line(m, f) do
      {file, l} = RuBEAM.Loader.decode_line(line)
      {file || info[:file], l, frame_label(f)}
    else
      _ -> nil
    end
  end

  defp file_name(file, _m) when is_binary(file), do: file
  defp file_name(nil, m), do: to_string(m.module_info(:compile)[:source] || "")
  defp file_name(file, _m), do: to_string(file)

  defp ruby_frame?(m), do: String.starts_with?(Atom.to_string(m), "Elixir.RuBEAM.Prog.")

  # a top-level statement with no line of its own (a tagged line past the
  # BEAM's line table): the one the program recorded as it began running it
  # (Compiler: `Process.put(:rubeam_line, …)` before each), as only one
  # top-level chunk runs at a time
  defp top_line(m, f) do
    if not String.contains?(Atom.to_string(m), ".C_") and String.starts_with?(Atom.to_string(f), "run_") do
      case Process.get(:rubeam_line) do
        l when is_integer(l) -> l
        _ -> 0
      end
    end
  end

  # a class module's frame: the line its method is defined on (the program's
  # env records them, compressed: Compiler.program. Each frame's is kept for every
  # process once it's been looked up: EventReporter asks where each event came from,
  # and unpacking them for three frames took 19 µs of it)
  @lines __MODULE__.Lines

  defp def_line(m, f) do
    case kept_line({m, f}) do
      [{_, line}] ->
        line

      [] ->
        line = find_def_line(m, f)
        :ets.insert(@lines, {{m, f}, line})
        line
    end
  end

  @doc "a program is loaded: another may have had its modules' names, with its methods on other lines"
  def forget_lines do
    if :ets.whereis(@lines) != :undefined, do: :ets.delete_all_objects(@lines)
  end

  defp kept_line(key) do
    :ets.lookup(@lines, key)
  rescue
    ArgumentError -> (RuBEAM.Native.SharedMap.start_table(@lines); [])
  end

  defp find_def_line(m, f) do
    with [main | _] <- String.split(Atom.to_string(m), ".C_"),
         env = Module.concat([main, "Env__"]),
         true <- function_exported?(env, :__env__, 0),
         {kind, name, _block} <- ruby_fun(f) do
      RuBEAM.Runtime.def_lines(env.__env__().program, m)[{kind, name}]
    else
      _ -> nil
    end
  end

  defp frame_label(f) do
    case ruby_fun(f) do
      {_, name, true} -> "block in " <> name
      {_, name, false} -> name
      nil -> if String.contains?(Atom.to_string(f), "main"), do: "<main>", else: Atom.to_string(f)
    end
  end

  # A compiled method's function name, `rb_x`, `prs_x__plain`, or a block in
  # one, `-prb_x/3-fun-0-`: {:i | :s, "x", block?}, else nil. (Parsed by hand:
  # a `~r` regex is compiled again at each use on OTP 28, ~2 µs, and this runs
  # for each frame of every event EventReporter reports.)
  defp ruby_fun(f) do
    s = Atom.to_string(f)
    s = with "-" <> r <- s, do: r

    {kind, rest} =
      case s do
        "prb_" <> r -> {:i, r}
        "rb_" <> r -> {:i, r}
        "orb_" <> r -> {:i, r}
        "prs_" <> r -> {:s, r}
        "rs_" <> r -> {:s, r}
        # (a keyword method's direct entry: Compiler.kw_def)
        "krb_" <> r -> {:i, r}
        "korb_" <> r -> {:i, r}
        "krs_" <> r -> {:s, r}
        _ -> {nil, nil}
      end

    if kind do
      {name, block} = split_fun_suffix(rest)
      if name == "", do: nil, else: {kind, String.replace_suffix(name, "__plain", ""), block}
    end
  end

  # "x/3-fun-0-" -> {"x", true}
  defp split_fun_suffix(s) do
    with true <- String.ends_with?(s, "-") and String.contains?(s, "-fun-"),
         [_ | _] = slashes <- :binary.matches(s, "/"),
         {at, 1} = List.last(slashes),
         suffix = binary_part(s, at + 1, byte_size(s) - at - 1),
         [arity, "fun", n, ""] <- String.split(suffix, "-"),
         true <- digits?(arity) and digits?(n) do
      {binary_part(s, 0, at), true}
    else
      _ -> {s, false}
    end
  end

  defp digits?(""), do: false
  defp digits?(s), do: all_digits?(s)

  defp all_digits?(<<c, r::binary>>) when c in ?0..?9, do: all_digits?(r)
  defp all_digits?(<<>>), do: true
  defp all_digits?(_), do: false

  @doc "Etc.nprocessors: the CPUs the VM schedules on"
  def nprocessors, do: System.schedulers_online()

  @doc "RbConfig's host_os, as Ruby builds name it: darwin27, linux"
  def host_os do
    case :os.type() do
      {:unix, :darwin} -> "darwin#{elem(:os.version(), 0)}"
      {_, os} -> to_string(os)
    end
  end

  @doc "`Fiber[k]`, `Fiber[k] = v`: the storage is one map, which a new thread starts with a copy of"
  def fiber_get(k), do: Map.get(PD.get(:rubeam_fiber, %{}), k)

  def fiber_put(k, v) do
    store = PD.get(:rubeam_fiber, %{})
    PD.put(:rubeam_fiber, if(v == nil, do: Map.delete(store, k), else: Map.put(store, k, v)))
    v
  end

  def start(blk, args) do
    storage = PD.get(:rubeam_fiber)
    RuBEAM.Native.SharedMap.share({blk, args, storage})
    owner = self()

    work = fn ->
      if storage, do: PD.put(:rubeam_fiber, storage)
      RuBEAM.Native.Pool.keep_here()
      ref = Process.monitor(owner)

      outcome =
        try do
          {:ok, RuBEAM.Native.SharedMap.share(Interpreter.call_block(blk, args, nil))}
        rescue
          e in RubyError -> {:raise, e.value}
          e -> {:raise, %RuBEAM.Obj{class: "StandardError", ivars: %{__message: Exception.message(e)}}}
        catch
          :throw, {:rubeam_thread_exit} -> {:ok, nil}
          :throw, _ -> {:raise, %RuBEAM.Obj{class: "LocalJumpError", ivars: %{__message: "break from proc-closure"}}}
        end

      RuBEAM.Native.Pool.give_back()
      with {:raise, e} <- outcome, do: report(e)
      PD.put(:rubeam_thread_done, true)
      RuBEAM.Timing.count_reductions()
      answer(outcome, owner, ref)
    end

    :erlang.spawn_opt(work, min_heap_size: 100_000)
  end

  # As CRuby does, so that a thread nobody joins doesn't fail unseen
  defp report(e) do
    on? =
      receive do
        {:rubeam_thread_report, v} -> v
      after
        0 -> report_default()
      end

    if on? do
      IO.puts(:stderr, "#<Thread run> terminated with exception (report_on_exception is true):\n#{RubyError.message(%{value: e})}")
    end
  end

  @doc "`thread.report_on_exception = v`: told to it, and read if it fails"
  def report_on(pid, v), do: (send(pid, {:rubeam_thread_report, v not in [nil, false]}); v)
  def report_default, do: Application.get_env(:rubeam, :thread_report, true)
  def report_default(v), do: (Application.put_env(:rubeam, :thread_report, v not in [nil, false]); v)

  defp answer(outcome, owner, ref) do
    receive do
      {:rubeam_thread_join, from, tag} ->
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

  defp ask(pid, key) do
    ref = Process.monitor(pid)
    send(pid, {:rubeam_thread_join, self(), ref})
    PD.put(key, ref)
    ref
  end

  defp outcome(pid, timeout_ms) do
    case PD.get({:rubeam_thread_outcome, pid}) do
      nil ->
        # (asked once: a thread ends when it has answered the one who started it, so
        # a join after one that timed out waits for the answer to the first)
        asked = {:rubeam_thread_asked, pid}
        ref = PD.get(asked) || ask(pid, asked)

        got =
          receive do
            {^ref, o} -> o
            {:DOWN, ^ref, _, _, _} -> {:ok, nil}
          after
            RuBEAM.Native.Deadline.clip(timeout_ms || :infinity) -> nil
          end

        if got do
          Process.demonitor(ref, [:flush])
          PD.delete(asked)
          PD.put({:rubeam_thread_outcome, pid}, got)
        else
          RuBEAM.Native.Deadline.check!()
        end

        got

      o ->
        o
    end
  end

  def alive(pid) do
    PD.get({:rubeam_thread_outcome, pid}) == nil and
      case Process.info(pid, :dictionary) do
        {:dictionary, d} -> not List.keymember?(d, :rubeam_thread_done, 0)
        nil -> false
      end
  end

  @doc "true when it ended with an exception"
  def failed(pid), do: not alive(pid) and match?({:raise, _}, outcome(pid, nil))

  def kill(pid) do
    if pid == self(), do: throw({:rubeam_thread_exit})

    # (a join that timed out left its request)
    asked = PD.get({:rubeam_thread_asked, pid})

    cond do
      alive(pid) ->
        Process.exit(pid, :kill)
        PD.put({:rubeam_thread_outcome, pid}, {:ok, nil})

        if asked do
          PD.delete({:rubeam_thread_asked, pid})
          forget(asked)
        end

      # it finished after that join gave up: its answer is here, or on its way
      asked != nil ->
        outcome(pid, nil)

      true ->
        :ok
    end

    nil
  end

  def current, do: self()

  # (its last message may still come until it's known to be down)
  defp forget(ref) do
    receive do
      {:DOWN, ^ref, _, _, _} -> :ok
    end

    receive do
      {^ref, _} -> :ok
    after
      0 -> :ok
    end
  end
end
