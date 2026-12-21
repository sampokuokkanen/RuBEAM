defmodule Corundum.Native.ExecutionState do
  @moduledoc """
  ActiveSupport::IsolatedExecutionState: per-thread state, and a thread is a
  process here, so each key is its own entry in the process dictionary. (The
  Ruby version kept one Hash there: every `[]=` built a new Hash and stored it
  back, through the mutating call protocol. Rails reads and writes it about 30
  times a query.) A new thread starts without any, as in Ruby.
  """
  require Corundum.PD, as: PD

  @doc "the value, or nil"
  def get(k), do: PD.get({__MODULE__, k})

  # (Ruby makes the thread's Hash at the first write, and `key?` before then
  # answers nil, not false: the marker says it was made)
  def put(k, v), do: (PD.put({__MODULE__, k}, v); PD.put(__MODULE__, true); v)

  def key?(k) do
    cond do
      PD.get({__MODULE__, k}, :__none) != :__none -> true
      PD.get(__MODULE__) -> false
      true -> nil
    end
  end

  @doc "the value it had, or nil"
  def delete(k) do
    case :erlang.erase({__MODULE__, k}) do
      :undefined -> nil
      v -> v
    end
  end

  # (the Hash stays, empty)
  def clear do
    for {{__MODULE__, _} = k, _} <- :erlang.get(), do: :erlang.erase(k)
    if PD.get(__MODULE__), do: {:hash, []}
  end
end
