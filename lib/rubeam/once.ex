defmodule RuBEAM.Once do
  @moduledoc """
  A persistent term written once.

  The VM writes persistent terms one at a time, and replacing one makes it scan
  every process. When many requests arrive at a cache that is still empty, each
  saw nothing there, waited for its turn and wrote the answer again: 256 at once
  wrote 11 keys 1,785 times, and the scans kept 2-3 cores busy for seconds after.
  """

  @doc "Write it unless it's there. Returns what's there."
  def put(key, v) do
    :persistent_term.put_new(key, v)
    v
  rescue
    # (another process was first, with another value)
    ArgumentError -> :persistent_term.get(key, v)
  end
end
