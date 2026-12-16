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

  @doc """
  Run `fun` with a sampling profiler on this process when CORUNDUM_PROFILE is
  set: every millisecond, what it's in. Prints the share of samples each
  function was running in (self) and was on the stack of (total).
  """
  def profile(fun) do
    if System.get_env("CORUNDUM_PROFILE") do
      pid = self()
      :erlang.system_flag(:backtrace_depth, 60)
      sampler = spawn(fn -> sample(pid, []) end)

      try do
        fun.()
      after
        send(sampler, {:stop, self()})
        receive do {:samples, l} -> report(l) end
      end
    else
      fun.()
    end
  end

  defp sample(pid, acc) do
    receive do
      {:stop, to} -> send(to, {:samples, acc})
    after
      1 ->
        case Process.info(pid, :current_stacktrace) do
          {_, st} -> sample(pid, [Enum.map(st, fn {m, f, a, _} -> {m, f, a} end) | acc])
          nil -> sample(pid, acc)
        end
    end
  end

  defp report(samples) do
    n = max(length(samples), 1)
    self = samples |> Enum.flat_map(&Enum.take(&1, 1)) |> Enum.frequencies()
    total = samples |> Enum.flat_map(&Enum.uniq/1) |> Enum.frequencies()

    for {title, t} <- [{"self", self}, {"total", total}] do
      IO.puts(:stderr, "[profile] #{n} samples, #{title}")

      for {{m, f, a}, c} <- t |> Enum.sort_by(&-elem(&1, 1)) |> Enum.take(40),
          do: IO.puts(:stderr, "  #{String.pad_leading(Float.to_string(Float.round(100 * c / n, 1)), 5)}%  #{m |> inspect() |> String.replace(~r/^Corundum\.Prog\.\w+\./, "")}.#{f}/#{a}")
    end
  end
end
