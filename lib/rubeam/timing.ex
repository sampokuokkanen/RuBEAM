defmodule RuBEAM.Timing do
  @moduledoc "Phase timings on stderr when RUBEAM_TIME is set."

  def phase(name, fun) do
    if System.get_env("RUBEAM_TIME") do
      {us, v} = :timer.tc(fun)
      IO.puts(:stderr, "[time] #{name}: #{Float.round(us / 1_000_000, 2)}s")
      v
    else
      fun.()
    end
  end

  @doc """
  With RUBEAM_TIME: adds up how long the parts of something take that is done many times (compiling source text
  as the program runs), and says so at every hundredth
  """
  def part(name, fun) do
    if System.get_env("RUBEAM_TIME") do
      {us, v} = :timer.tc(fun)
      Process.put({__MODULE__, :parts}, Map.update(Process.get({__MODULE__, :parts}, %{}), name, us, &(&1 + us)))
      v
    else
      fun.()
    end
  end

  def parts(what) do
    if System.get_env("RUBEAM_TIME") do
      n = Process.get({__MODULE__, :count}, 0) + 1
      Process.put({__MODULE__, :count}, n)

      if rem(n, 100) == 0 do
        parts = for {k, us} <- Enum.sort_by(Process.get({__MODULE__, :parts}, %{}), &-elem(&1, 1)), do: "#{k} #{Float.round(us / 1_000_000, 2)}s"
        IO.puts(:stderr, "[time] #{n} #{what}: #{Enum.join(parts, ", ")}")
      end
    end
  end

  @doc "A line on stderr when RUBEAM_TIME is set"
  def note(fun), do: if(System.get_env("RUBEAM_TIME"), do: IO.puts(:stderr, "[time] " <> fun.()))

  @doc "The VM's memory by kind, on stderr, when RUBEAM_TIME is set."
  def memory(at) do
    if System.get_env("RUBEAM_TIME") do
      m = :erlang.memory()
      pt = :persistent_term.info()
      mb = fn b -> "#{div(b, 1_048_576)} MB" end

      IO.puts(:stderr, "[memory] #{at}: total #{mb.(m[:total])}, code #{mb.(m[:code])}, processes #{mb.(m[:processes])}, binaries #{mb.(m[:binary])}, " <>
        "ets #{mb.(m[:ets])}, persistent_term #{mb.(pt.memory)} (#{pt.count}), atoms #{mb.(m[:atom])} (#{:erlang.system_info(:atom_count)} of #{:erlang.system_info(:atom_limit)})")

      count = fn c, l -> "#{:erlang.system_info(c)} of #{:erlang.system_info(l)}" end

      IO.puts(:stderr, "[memory]   modules #{length(:code.all_loaded())}, processes #{count.(:process_count, :process_limit)}, " <>
        "ports #{count.(:port_count, :port_limit)}, ets tables #{length(:ets.all())}")

      for p <- Process.list() |> Enum.sort_by(&-elem(Process.info(&1, :memory) || {0, 0}, 1)) |> Enum.take(3),
          [memory: b, registered_name: n, initial_call: c] <- [Process.info(p, [:memory, :registered_name, :initial_call])],
          do: IO.puts(:stderr, "[memory]   #{inspect(p)} #{inspect(n)} #{inspect(c)} #{mb.(b)}")
    end
  end

  @doc """
  Run `fun` with a sampling profiler on this process when RUBEAM_PROFILE is
  set: every millisecond, what it's in. Prints the share of samples each
  function was running in (self) and was on the stack of (total).
  `RUBEAM_PROFILE=name` keeps only the samples taken under a method whose
  name contains `name` (so not the program's boot).
  """
  def profile(fun) do
    if System.get_env("RUBEAM_REDUCTIONS") do
      reductions(fun)
    else
      profile0(fun)
    end
  end

  # RUBEAM_REDUCTIONS=n: the reductions of the threads (BEAM processes) the
  # program starts, per thread over the last n. Work counted, not timed: what a
  # change saves, on a machine too busy to time it
  defp reductions(fun) do
    :ets.new(:rubeam_reductions, [:public, :named_table, :ordered_set])
    :persistent_term.put(:rubeam_reductions, true)

    try do
      fun.()
    after
      n = String.to_integer(System.get_env("RUBEAM_REDUCTIONS"))
      rs = :ets.tab2list(:rubeam_reductions) |> Enum.map(&elem(&1, 1)) |> Enum.take(-n)
      if rs != [], do: IO.puts(:stderr, "[reductions] #{div(Enum.sum(rs), length(rs))} per thread over the last #{length(rs)}, min #{Enum.min(rs)}")
    end
  end

  @doc "(in a finished thread) its reductions, under RUBEAM_REDUCTIONS"
  def count_reductions do
    if :persistent_term.get(:rubeam_reductions, false) do
      {:reductions, r} = Process.info(self(), :reductions)
      :ets.insert(:rubeam_reductions, {System.unique_integer([:monotonic]), r})
    end
  end

  defp profile0(fun) do
    if System.get_env("RUBEAM_PROFILE") do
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
        only = System.get_env("RUBEAM_PROFILE")

        # (under a given method: in whichever process runs it)
        found =
          for p <- if(only in ["1", "true"], do: [pid], else: Process.list() -- [self()]),
              {_, st} <- [Process.info(p, :current_stacktrace)],
              st = Enum.map(st, fn {m, f, a, _} -> {m, f, a} end),
              under?(st, only),
              # (a thread waiting for another: the time is the other's)
              not match?([{RuBEAM.Native.Thread, :outcome, _} | _], st),
              do: {p, st}

        if found != [] and Process.get(:traced) == nil do
          # Setting a trace pattern on every module takes seconds, and a short
          # run would be over before counting began: the processes found wait
          # until it's set, so the count starts at the first sample
          ps = for {p, _} <- found, suspend(p), do: p
          t0 = System.monotonic_time(:millisecond)

          try do
            cond do
              System.get_env("RUBEAM_PROFILE_SITES") -> count_sites()
              System.get_env("RUBEAM_PROFILE_CALLERS") -> count_callers()
              System.get_env("RUBEAM_PROFILE_MEMORY") -> count_memory()
              System.get_env("RUBEAM_PROFILE_CALLS") -> count_calls()
              true -> trace(pid)
            end
          after
            for p <- ps, do: :erlang.resume_process(p)
          end

          IO.puts(:stderr, "[profile] counting from the first sample (#{System.monotonic_time(:millisecond) - t0} ms to set up, the run paused meanwhile)")
        end

        sample(pid, Enum.map(found, &elem(&1, 1)) ++ acc)
    end
  end

  # (a process may have ended since it was sampled)
  defp suspend(p) do
    :erlang.suspend_process(p)
  catch
    _, _ -> false
  end

  # RUBEAM_PROFILE_CALLS=1: every call from the first sample of interest on,
  # counted and timed by the VM (slow, but it misses nothing)
  defp count_calls do
    Process.put(:traced, :calls)
    for m <- counted(), do: :erlang.trace_pattern({m, :_, :_}, true, [:call_time])
    :erlang.trace(:all, true, [:call])
  end

  # RUBEAM_PROFILE_MEMORY=1: the words each function allocated on its
  # process's heap (what it calls in modules not counted here is its own:
  # Enum, maps, lists). Exact, whatever else the machine does.
  defp count_memory do
    Process.put(:traced, :memory)
    # (not Process: the sampler's own calls, to look at every process)
    for m <- counted() -- [Process], do: :erlang.trace_pattern({m, :_, :_}, true, [:call_memory])
    :erlang.trace(:all, true, [:call])
  end

  # RUBEAM_PROFILE_CALLERS=1: calls into the runtime, counted by the
  # function that made them (exact; the time each one takes isn't measured)
  defp count_callers do
    tracer = spawn(fn -> callers(%{}) end)
    Process.put(:traced, {:callers, tracer})
    ms = [{:_, [], [{:message, {:caller}}]}]

    for m <- counted(), System.get_env("RUBEAM_PROFILE_RUBY") != nil or not String.starts_with?(Atom.to_string(m), ["Elixir.RuBEAM.Prog", "Elixir.Eval"]),
        do: :erlang.trace_pattern({m, :_, :_}, ms, [:local])

    :erlang.trace(:all, true, [:call, {:tracer, tracer}])
  end

  # RUBEAM_PROFILE_SITES=<n>: each dispatch the runtime does for compiled
  # code, by the Ruby method that made it, the method's name and the
  # receiver's class; the n busiest sites printed
  # {module, function, arity, receiver's position, name's position}
  @site_entries [{RuBEAM.Runtime, :obj_value_mcall, 10, 1, 4}, {RuBEAM.Runtime, :call, 6, 2, 3}, {RuBEAM.Runtime, :call, 7, 2, 4},
                 {RuBEAM.Runtime, :call_plain, 7, 2, 4}, {RuBEAM.Runtime, :core_call, 5, 1, 2}, {RuBEAM.Runtime, :core_call, 6, 1, 3},
                 {RuBEAM.Runtime, :mcall, 7, 2, 3}, {RuBEAM.Runtime, :mcall_core, 7, 2, 3}, {RuBEAM.Runtime, :mutating, 6, 2, 3},
                 {RuBEAM.Runtime, :obj_call, 7, 1, 3}, {RuBEAM.Runtime, :obj_value_call, 7, 1, 3}, {RuBEAM.Runtime, :obj_core_call, 7, 1, 3},
                 {RuBEAM.Runtime, :static_rest, 6, 2, 3}, {RuBEAM.Runtime, :static_rest, 7, 2, 4},
                 {RuBEAM.Runtime, :static_rest_plain, 7, 2, 4}, {RuBEAM.Runtime, :send_inout, 5, 2, 3}]

  defp count_sites do
    tracer = spawn(fn -> sites(%{}) end)
    Process.put(:traced, {:sites, tracer})

    # (by the calling function and the method's name: compiled code's lines,
    # tagged with their file, are mostly past what the VM's line table holds)
    for {m, f, a, pos, npos} <- @site_entries do
      head = for i <- 1..a, do: (cond do i == pos -> :"$1"; i == npos -> :"$2"; true -> :_ end)
      :erlang.trace_pattern({m, f, a}, [{head, [], [{:message, {{{:caller}, :"$1", :"$2"}}}]}], [:local])
    end

    :erlang.trace_pattern({RuBEAM.Native.Thread, :start, 2}, true, [:local])
    :erlang.trace(:all, true, [:call, {:tracer, tracer}])
  end

  defp sites(acc) do
    receive do
      {:trace, _, :call, {RuBEAM.Native.Thread, :start, _}} ->
        sites(Map.update(acc, :runs, 1, &(&1 + 1)))

      {:trace, _, :call, {_, f, _}, {{cm, cf, ca}, recv, name}} when is_atom(cm) ->
        if String.starts_with?(Atom.to_string(cm), "Elixir.RuBEAM.Prog.") do
          name = with [n | _] when f == :send_inout <- name, do: n
          key = {{{cm, cf, ca}, inspect(name)}, f, RuBEAM.Values.class_of(recv)}
          sites(Map.update(acc, key, 1, &(&1 + 1)))
        else
          sites(acc)
        end

      {:report, to} ->
        send(to, {:sites, acc})

      _ ->
        sites(acc)
    end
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
    for(m <- :erlang.loaded(), String.starts_with?(Atom.to_string(m), ["Elixir.RuBEAM", "Elixir.Eval"]) and m != __MODULE__, do: m) ++
      [:persistent_term, :ets, Process]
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
    if d = System.get_env("RUBEAM_PROFILE_DUMP"), do: File.write!(d, :erlang.term_to_binary(rows))

    # by layer: the program's own code, code eval'd at run time, the runtime's modules
    layer = fn {{m, _, _}, _, _} ->
      case Atom.to_string(m) do
        "Elixir.RuBEAM.Prog." <> _ -> "compiled Ruby"
        "Elixir.Eval" <> _ -> "eval'd Ruby"
        "Elixir.RuBEAM." <> rest -> "RuBEAM." <> hd(String.split(rest, "."))
        other -> other
      end
    end

    for {l, rs} <- rows |> Enum.group_by(layer) |> Enum.sort_by(fn {_, rs} -> -Enum.sum(Enum.map(rs, &elem(&1, 2))) end),
        do: IO.puts(:stderr, "[calls] layer #{l}: #{rs |> Enum.map(&elem(&1, 1)) |> Enum.sum()} calls, #{div(rs |> Enum.map(&elem(&1, 2)) |> Enum.sum(), 1000)} ms")

    # RUBEAM_PROFILE_OVERHEAD_NS=<ns>: what tracing adds to each call,
    # taken off each function's time. Calibrate it so the total matches the
    # untraced time: (traced us - untraced us) / calls, for the same work (about
    # 76 ns on an M-series laptop under OTP 29). Cheap functions then show what
    # they cost, not what tracing them costs.
    rows =
      case System.get_env("RUBEAM_PROFILE_OVERHEAD_NS") do
        nil -> rows
        ns -> for {k, n, us} <- rows, do: {k, n, max(round(us - n * String.to_integer(ns) / 1000), 0)}
      end

    total = rows |> Enum.map(&elem(&1, 2)) |> Enum.sum()

    for {title, i} <- [{"time", 2}, {"count", 1}] do
      IO.puts(:stderr, "[calls] by #{title}: calls, us, share of #{div(total, 1000)} ms")

      for {{m, f, a}, n, us} <- rows |> Enum.sort_by(&-elem(&1, i)) |> Enum.take(70),
          do: IO.puts(:stderr, "  #{n}  #{us}  #{Float.round(100 * us / max(total, 1), 1)}%  #{m |> inspect() |> String.replace(~r/^RuBEAM\.Prog\.\w+\./, "")}.#{f}/#{a}")
    end
  end

  defp report_traced(:memory) do
    :erlang.trace(:all, false, [:call])

    rows =
      for m <- counted(), {f, a} <- Enum.uniq(m.module_info(:functions) ++ m.module_info(:exports)),
          {:call_memory, [_ | _] = l} <- [:erlang.trace_info({m, f, a}, :call_memory)],
          do: {{m, f, a}, Enum.sum(for {_, n, _} <- l, do: n), Enum.sum(for {_, _, w} <- l, do: w)}

    if d = System.get_env("RUBEAM_PROFILE_DUMP"), do: File.write!(d, :erlang.term_to_binary(rows))
    runs = max(rows |> Enum.filter(&match?({{RuBEAM.Native.Thread, :start, 2}, _, _}, &1)) |> Enum.map(&elem(&1, 1)) |> Enum.sum(), 1)
    total = rows |> Enum.map(&elem(&1, 2)) |> Enum.sum()
    IO.puts(:stderr, "[memory] #{div(total, runs)} words a run (#{div(total * 8, runs * 1024)} KB), #{runs} runs; by function: words a run, calls a run, words a call")

    for {{m, f, a}, n, w} <- rows |> Enum.sort_by(&(-elem(&1, 2))) |> Enum.take(90),
        do: IO.puts(:stderr, "  #{div(w, runs)}  #{Float.round(n / runs, 1)}  #{Float.round(w / max(n, 1), 1)}  #{m |> inspect() |> String.replace(~r/^RuBEAM\.Prog\.\w+\./, "")}.#{f}/#{a}")
  end

  defp report_traced(nil), do: :ok

  defp report_traced({:sites, tracer}) do
    :erlang.trace(:all, false, [:call])
    send(tracer, {:report, self()})
    acc = receive do: ({:sites, acc} -> acc)
    runs = max(Map.get(acc, :runs, 0), 1)
    sites = acc |> Map.delete(:runs) |> Enum.group_by(fn {{site, _, _}, _} -> site end)
    total = acc |> Map.delete(:runs) |> Map.values() |> Enum.sum()
    IO.puts(:stderr, "[sites] #{div(total, runs)} dispatches from compiled code per run (#{runs} runs), #{map_size(sites)} sites")

    rows =
      for {site, l} <- sites do
        n = l |> Enum.map(&elem(&1, 1)) |> Enum.sum()
        classes = l |> Enum.group_by(fn {{_, _, c}, _} -> c end, &elem(&1, 1)) |> Enum.map(fn {c, ns} -> {c, Enum.sum(ns)} end)
        callees = l |> Enum.map(fn {{_, f, _}, _} -> f end) |> Enum.uniq()
        {site, n, classes, callees}
      end

    mono = rows |> Enum.filter(fn {_, _, cs, _} -> length(cs) == 1 end) |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    IO.puts(:stderr, "[sites] one receiver class at the site: #{div(mono, runs)} per run")
    if d = System.get_env("RUBEAM_PROFILE_DUMP"), do: File.write!(d, :erlang.term_to_binary({runs, rows}))

    for {{mfa, name}, n, cs, fs} <- rows |> Enum.sort_by(&(-elem(&1, 1))) |> Enum.take(String.to_integer(System.get_env("RUBEAM_PROFILE_SITES"))) do
      cls = cs |> Enum.sort_by(&(-elem(&1, 1))) |> Enum.map(fn {c, k} -> "#{c} #{Float.round(k / runs, 1)}" end) |> Enum.join(", ")
      {m, f, _} = mfa
      IO.puts(:stderr, "  #{Float.round(n / runs, 1)}  #{m |> inspect() |> String.replace(~r/^RuBEAM\.Prog\.\w+\./, "")}.#{f}  .#{name}  [#{Enum.join(fs, " ")}] #{cls}")
    end
  end

  defp report_traced({:callers, tracer}) do
    :erlang.trace(:all, false, [:call])
    send(tracer, {:report, self()})
    acc = receive do: ({:callers, acc} -> acc)
    if d = System.get_env("RUBEAM_PROFILE_DUMP"), do: File.write!(d, :erlang.term_to_binary(acc))
    n = String.to_integer(System.get_env("RUBEAM_PROFILE_CALLERS"))
    short = fn
      {m, f, a} -> "#{m |> inspect() |> String.replace(~r/^RuBEAM\.Prog\.\w+\./, "")}.#{f}/#{a}"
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

  defp under?(_, only) when only in ["1", "true"], do: true
  defp under?(st, only), do: Enum.any?(st, fn {_, f, _} -> String.contains?(Atom.to_string(f), only) end)

  defp ruby?({m, _, _}), do: String.starts_with?(Atom.to_string(m), ["Elixir.RuBEAM.Prog.", "Elixir.Eval"])

  defp report(samples) do
    only = System.get_env("RUBEAM_PROFILE")

    samples = Enum.filter(samples, &under?(&1, only))

    n = max(length(samples), 1)
    self = samples |> Enum.flat_map(&Enum.take(&1, 1)) |> Enum.frequencies()
    total = samples |> Enum.flat_map(&Enum.uniq/1) |> Enum.frequencies()

    # the runtime's own time, under the Ruby method it was working for
    ruby = samples |> Enum.map(fn st -> Enum.find(st, hd(st), &ruby?/1) end) |> Enum.frequencies()

    for {title, t} <- [{"self", self}, {"by Ruby method", ruby}, {"total", total}] do
      IO.puts(:stderr, "[profile] #{n} samples, #{title}")

      for {{m, f, a}, c} <- t |> Enum.sort_by(&-elem(&1, 1)) |> Enum.take(if title == "total", do: 160, else: 50),
          do: IO.puts(:stderr, "  #{String.pad_leading(Float.to_string(Float.round(100 * c / n, 1)), 5)}%  #{m |> inspect() |> String.replace(~r/^RuBEAM\.Prog\.\w+\./, "")}.#{f}/#{a}")
    end
  end
end
