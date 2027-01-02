defmodule RuBEAM.Native.Cell do
  require RuBEAM.PD, as: PD
  @moduledoc """
  A mutable slot with identity, for the few library spots that depend on
  aliasing: every copy of an object holding the cell's id sees the same
  contents (Builder's output buffer and indent level). A cell lives in the
  process dictionary of the process that made it; a request process cleans up
  its cells when it exits.
  """

  def new(v) do
    id = System.unique_integer([:positive])
    PD.put({:rubeam_cell, id}, v)
    id
  end

  def get(id), do: PD.get({:rubeam_cell, id})
  def set(id, v), do: (PD.put({:rubeam_cell, id}, v); v)

  @doc "a cell that holds a map, by keys that are the same term: put, and [value] or nil"
  def put_in(id, k, v), do: (PD.put({:rubeam_cell, id}, Map.put(held(id), k, v)); v)
  def get_in(id, k), do: (case held(id) do %{^k => v} -> [v]; _ -> nil end)

  defp held(id) do
    get(id) || RuBEAM.RubyError.raise!("ThreadError", "what one thread started (ActiveSupport::ExecutionWrapper.run!) was ended by another. " <>
      "Its state stays with the thread that made it: call complete! there, or use wrap")
  end

  def map, do: new(%{})

  @doc "String append; returns the new length"
  def append(id, s) when is_binary(s) do
    cur = PD.get({:rubeam_cell, id}) || ""
    PD.put({:rubeam_cell, id}, cur <> s)
    nil
  end

  def add(id, n) when is_integer(n), do: set(id, (get(id) || 0) + n)
end
