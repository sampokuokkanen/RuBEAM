defmodule Corundum.Timing do
  @moduledoc "Phase timings on stderr when CORUNDUM_TIME is set."

  def phase(name, fun) do
    if System.get_env("CORUNDUM_TIME") do
      {us, v} = :timer.tc(fun)
      IO.puts(:stderr, "[time] #{name}: #{Float.round(us / 1_000_000, 2)}s")
      v
    else
      fun.()
    end
  end

  @doc "The VM's memory by kind, on stderr, when CORUNDUM_TIME is set."
  def memory(at) do
    if System.get_env("CORUNDUM_TIME") do
      m = :erlang.memory()
      pt = :persistent_term.info()
      mb = fn b -> "#{div(b, 1_048_576)} MB" end

      IO.puts(:stderr, "[memory] #{at}: total #{mb.(m[:total])}, code #{mb.(m[:code])}, processes #{mb.(m[:processes])}, binaries #{mb.(m[:binary])}, " <>
        "ets #{mb.(m[:ets])}, persistent_term #{mb.(pt.memory)} (#{pt.count}), atoms #{mb.(m[:atom])}")

      for p <- Process.list() |> Enum.sort_by(&-elem(Process.info(&1, :memory) || {0, 0}, 1)) |> Enum.take(3),
          [memory: b, registered_name: n, initial_call: c] <- [Process.info(p, [:memory, :registered_name, :initial_call])],
          do: IO.puts(:stderr, "[memory]   #{inspect(p)} #{inspect(n)} #{inspect(c)} #{mb.(b)}")
    end
  end

  @doc """
  Run `fun` with a sampling profiler on this process when CORUNDUM_PROFILE is
  set: every millisecond, what it's in. Prints the share of samples each
  function was running in (self) and was on the stack of (total).
  `CORUNDUM_PROFILE=name` keeps only the samples taken under a method whose
  name contains `name` (so not the program's boot).
  """
  def profile(fun) do
    if System.get_env("CORUNDUM_REDUCTIONS") do
      reductions(fun)
    else
      profile0(fun)
    end
  end

  # CORUNDUM_REDUCTIONS=n: the reductions of the threads (BEAM processes) the
  # program starts, per thread over the last n. Work counted, not timed: what a
  # change saves, on a machine too busy to time it
  defp reductions(fun) do
    :ets.new(:corundum_reductions, [:public, :named_table, :ordered_set])
    :persistent_term.put(:corundum_reductions, true)

    try do
      fun.()
    after
      n = String.to_integer(System.get_env("CORUNDUM_REDUCTIONS"))
      rs = :ets.tab2list(:corundum_reductions) |> Enum.map(&elem(&1, 1)) |> Enum.take(-n)
      if rs != [], do: IO.puts(:stderr, "[reductions] #{div(Enum.sum(rs), length(rs))} per thread over the last #{length(rs)}, min #{Enum.min(rs)}")
    end
  end

  @doc "(in a finished thread) its reductions, under CORUNDUM_REDUCTIONS"
  def count_reductions do
    if :persistent_term.get(:corundum_reductions, false) do
      {:reductions, r} = Process.info(self(), :reductions)
      :ets.insert(:corundum_reductions, {System.unique_integer([:monotonic]), r})
    end
  end

  defp profile0(fun) do
    if System.get_env("CORUNDUM_PROFILE") do
      pid = self()
      :erlang.system_flag(:backtrace_depth, 500)
      sampler = spawn(fn -> sample(pid, []) end)

      try do
        fun.()
      after
        send(sampler, {:stop, self()})
        receive do {:samples, l, traced} -> report(l); report_traced(traced) end
      end
    else
      fun.()
    end
  end

  defp sample(pid, acc) do
    receive do
      {:stop, to} -> send(to, {:samples, acc, Process.get(:traced)})
    after
      1 ->
        only = System.get_env("CORUNDUM_PROFILE")

        # (under a given method: in whichever process runs it)
        found =
          for p <- if(only in ["1", "true"], do: [pid], else: Process.list() -- [self()]),
              {_, st} <- [Process.info(p, :current_stacktrace)],
              st = Enum.map(st, fn {m, f, a, _} -> {m, f, a} end),
              under?(st, only),
              # (a thread waiting for another: the time is the other's)
              not match?([{Corundum.Native.Thread, :outcome, _} | _], st),
              do: st

        if found != [] and Process.get(:traced) == nil do
          cond do
            System.get_env("CORUNDUM_PROFILE_CALLERS") -> count_callers()
            System.get_env("CORUNDUM_PROFILE_CALLS") -> count_calls()
            true -> trace(pid)
          end
        end

        sample(pid, found ++ acc)
    end
  end

  # CORUNDUM_PROFILE_CALLS=1: every call from the first sample of interest on,
  # counted and timed by the VM (slow, but it misses nothing)
  defp count_calls do
    Process.put(:traced, :calls)
    for m <- counted(), do: :erlang.trace_pattern({m, :_, :_}, true, [:call_time])
    :erlang.trace(:all, true, [:call])
  end

  # CORUNDUM_PROFILE_CALLERS=1: calls into the runtime, counted by the
  # function that made them (exact; the time each one takes isn't measured)
  defp count_callers do
    tracer = spawn(fn -> callers(%{}) end)
    Process.put(:traced, {:callers, tracer})
    ms = [{:_, [], [{:message, {:caller}}]}]

    for m <- counted(), System.get_env("CORUNDUM_PROFILE_RUBY") != nil or not String.starts_with?(Atom.to_string(m), ["Elixir.Corundum.Prog", "Elixir.Eval"]),
        do: :erlang.trace_pattern({m, :_, :_}, ms, [:local])

    :erlang.trace(:all, true, [:call, {:tracer, tracer}])
  end

  defp callers(acc) do
    receive do
      {:trace, _, :call, {m, f, a}, caller} ->
        callers(Map.update(acc, {caller, {m, f, length(a)}}, 1, &(&1 + 1)))

      {:report, to} ->
        send(to, {:callers, acc})
    end
  end

  # (:erlang.loaded, not :code.all_loaded: a program's class modules are loaded
  # without the code server, which lists only the modules it loaded)
  defp counted do
    for(m <- :erlang.loaded(), String.starts_with?(Atom.to_string(m), ["Elixir.Corundum", "Elixir.Eval"]) and m != __MODULE__, do: m) ++
      [:persistent_term, :ets, Process, DBConnection.Holder]
  end

  defp report_traced(:calls) do
    :erlang.trace(:all, false, [:call])

    rows =
      for m <- counted(), {f, a} <- Enum.uniq(m.module_info(:functions) ++ m.module_info(:exports)) do
        case :erlang.trace_info({m, f, a}, :call_time) do
          {:call_time, [_ | _] = l} -> {{m, f, a}, l |> Enum.map(&elem(&1, 1)) |> Enum.sum(), Enum.sum(for {_, _, sec, us} <- l, do: sec * 1_000_000 + us)}
          _ -> {{m, f, a}, 0, 0}
        end
      end

    rows = Enum.filter(rows, &(elem(&1, 1) > 0))
    total = rows |> Enum.map(&elem(&1, 2)) |> Enum.sum()
    if d = System.get_env("CORUNDUM_PROFILE_DUMP"), do: File.write!(d, :erlang.term_to_binary(rows))

    # by layer: the program's own code, code eval'd at run time, the runtime's modules
    layer = fn {{m, _, _}, _, _} ->
      case Atom.to_string(m) do
        "Elixir.Corundum.Prog." <> _ -> "compiled Ruby"
        "Elixir.Eval" <> _ -> "eval'd Ruby"
        "Elixir.Corundum." <> rest -> "Corundum." <> hd(String.split(rest, "."))
        other -> other
      end
    end

    for {l, rs} <- rows |> Enum.group_by(layer) |> Enum.sort_by(fn {_, rs} -> -Enum.sum(Enum.map(rs, &elem(&1, 2))) end),
        do: IO.puts(:stderr, "[calls] layer #{l}: #{rs |> Enum.map(&elem(&1, 1)) |> Enum.sum()} calls, #{div(rs |> Enum.map(&elem(&1, 2)) |> Enum.sum(), 1000)} ms")

    for {title, i} <- [{"time", 2}, {"count", 1}] do
      IO.puts(:stderr, "[calls] by #{title}: calls, us, share of #{div(total, 1000)} ms")

      for {{m, f, a}, n, us} <- rows |> Enum.sort_by(&-elem(&1, i)) |> Enum.take(70),
          do: IO.puts(:stderr, "  #{n}  #{us}  #{Float.round(100 * us / max(total, 1), 1)}%  #{m |> inspect() |> String.replace(~r/^Corundum\.Prog\.\w+\./, "")}.#{f}/#{a}")
    end
  end

  # from the first sample of interest on: garbage collections, and writes to
  # persistent_term (changing a key there makes the VM scan every process)
  defp trace(pid) do
    me = self()

    tracer =
      spawn(fn ->
        traced(%{t0: System.monotonic_time(:microsecond), gc: 0, n: 0, start: 0, puts: %{}})
      end)

    :erlang.trace_pattern({:persistent_term, :put, 2}, true, [:global])
    :erlang.trace(pid, true, [:garbage_collection, :call, :monotonic_timestamp, {:tracer, tracer}])
    Process.put(:traced, {tracer, me})
  end

  defp traced(s) do
    receive do
      {:trace_ts, _, k, _, t} when k in [:gc_minor_start, :gc_major_start] -> traced(%{s | start: t})
      {:trace_ts, _, k, _, t} when k in [:gc_minor_end, :gc_major_end] -> traced(%{s | gc: s.gc + t - s.start, n: s.n + 1})
      {:trace_ts, _, :call, {_, _, [key, _]}, _} -> traced(%{s | puts: Map.update(s.puts, key, 1, &(&1 + 1))})
      {:report, to} -> send(to, {:traced, Map.put(s, :t1, System.monotonic_time(:microsecond))})
      _ -> traced(s)
    end
  end

  defp report_traced(nil), do: :ok

  defp report_traced({:callers, tracer}) do
    :erlang.trace(:all, false, [:call])
    send(tracer, {:report, self()})
    acc = receive do: ({:callers, acc} -> acc)
    if d = System.get_env("CORUNDUM_PROFILE_DUMP"), do: File.write!(d, :erlang.term_to_binary(acc))
    n = String.to_integer(System.get_env("CORUNDUM_PROFILE_CALLERS"))
    short = fn
      {m, f, a} -> "#{m |> inspect() |> String.replace(~r/^Corundum\.Prog\.\w+\./, "")}.#{f}/#{a}"
      x -> inspect(x)
    end

    by = fn key -> acc |> Enum.group_by(fn {k, _} -> key.(k) end, &elem(&1, 1)) |> Enum.map(fn {k, l} -> {k, Enum.sum(l)} end) |> Enum.sort_by(&(-elem(&1, 1))) end
    total = acc |> Map.values() |> Enum.sum()
    IO.puts(:stderr, "[callers] #{div(total, n)} runtime calls per run (#{n} runs)")
    IO.puts(:stderr, "[callers] by callee, per run")
    for {k, c} <- Enum.take(by.(&elem(&1, 1)), 40), do: IO.puts(:stderr, "  #{Float.round(c / n, 1)}  #{short.(k)}")
    IO.puts(:stderr, "[callers] by caller, per run")
    for {k, c} <- Enum.take(by.(&elem(&1, 0)), 60), do: IO.puts(:stderr, "  #{Float.round(c / n, 1)}  #{short.(k)}")
    IO.puts(:stderr, "[callers] by pair, per run")
    for {{a, b}, c} <- acc |> Enum.sort_by(&(-elem(&1, 1))) |> Enum.take(400), do: IO.puts(:stderr, "  #{Float.round(c / n, 1)}  #{short.(a)} -> #{short.(b)}")
  end

  defp report_traced({tracer, _}) do
    send(tracer, {:report, self()})
    s = receive do: ({:traced, s} -> s)
    IO.puts(:stderr, "[profile] garbage collection: #{s.n} times, #{round(System.convert_time_unit(s.gc, :native, :millisecond))} of #{div(s.t1 - s.t0, 1000)} ms")
    IO.puts(:stderr, "[profile] persistent_term writes: #{s.puts |> Map.values() |> Enum.sum()}")
    for {k, n} <- s.puts |> Enum.sort_by(&-elem(&1, 1)) |> Enum.take(12), do: IO.puts(:stderr, "  #{n}  #{inspect(k, limit: 12, printable_limit: 60)}")
  end

  defp under?(_, only) when only in ["1", "true"], do: true
  defp under?(st, only), do: Enum.any?(st, fn {_, f, _} -> String.contains?(Atom.to_string(f), only) end)

  defp ruby?({m, _, _}), do: String.starts_with?(Atom.to_string(m), ["Elixir.Corundum.Prog.", "Elixir.Eval"])

  defp report(samples) do
    only = System.get_env("CORUNDUM_PROFILE")

    samples = Enum.filter(samples, &under?(&1, only))

    n = max(length(samples), 1)
    self = samples |> Enum.flat_map(&Enum.take(&1, 1)) |> Enum.frequencies()
    total = samples |> Enum.flat_map(&Enum.uniq/1) |> Enum.frequencies()

    # the runtime's own time, under the Ruby method it was working for
    ruby = samples |> Enum.map(fn st -> Enum.find(st, hd(st), &ruby?/1) end) |> Enum.frequencies()

    for {title, t} <- [{"self", self}, {"by Ruby method", ruby}, {"total", total}] do
      IO.puts(:stderr, "[profile] #{n} samples, #{title}")

      for {{m, f, a}, c} <- t |> Enum.sort_by(&-elem(&1, 1)) |> Enum.take(if title == "total", do: 160, else: 50),
          do: IO.puts(:stderr, "  #{String.pad_leading(Float.to_string(Float.round(100 * c / n, 1)), 5)}%  #{m |> inspect() |> String.replace(~r/^Corundum\.Prog\.\w+\./, "")}.#{f}/#{a}")
    end
  end
end
