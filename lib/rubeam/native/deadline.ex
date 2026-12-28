defmodule RuBEAM.Native.Deadline do
  @moduledoc """
  Timeout.timeout (shims/timeout.rb). CRuby raises in the middle of whatever the
  block does; a process on the BEAM can't be made to raise. So the block's end is
  kept here, in its process, and what waits (sleep, sockets, queues, threads,
  commands) waits no longer than that, then raises. A block that computes past
  its time raises when it's done.
  """
  alias RuBEAM.RubyError
  require RuBEAM.PD, as: PD
  @key :rubeam_deadlines

  @doc "The block starting now has that many seconds; what `stop` and `passed` take"
  def start(seconds) do
    at = now() + ceil(seconds * 1000)
    outer = PD.get(@key)
    PD.put(@key, [at | outer || []])
    [at, outer]
  end

  def stop([_, outer]), do: (PD.put(@key, outer); nil)
  def passed([at, _]), do: now() >= at

  @doc "`timeout` (ms or :infinity), or what's left for the block it's in if that is less"
  def clip(timeout) do
    case PD.get(@key) do
      nil -> timeout
      ends -> min(timeout, max(Enum.min(ends) - now(), 0))
    end
  end

  @doc "after a wait that ended without what it waited for: raises if the block's time is over"
  def check! do
    case PD.get(@key) do
      nil -> :ok
      ends -> if now() >= Enum.min(ends), do: RubyError.raise!("Timeout::ExitException", "execution expired"), else: :ok
    end
  end

  def sleep(ms) do
    receive(after: (clip(ms) -> :ok))
    check!()
  end

  defp now, do: System.monotonic_time(:millisecond)
end
