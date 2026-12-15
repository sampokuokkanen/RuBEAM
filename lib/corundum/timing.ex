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
end
