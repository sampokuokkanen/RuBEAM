defmodule Corundum.Native.Cell do
  require Corundum.PD, as: PD
  @moduledoc """
  A mutable slot with identity, for the few library spots that depend on
  aliasing: every copy of an object holding the cell's id sees the same
  contents (Builder's output buffer and indent level). A cell lives in the
  process dictionary of the process that made it; a request process cleans up
  its cells when it exits.
  """

  def new(v) do
    id = System.unique_integer([:positive])
    PD.put({:corundum_cell, id}, v)
    id
  end

  def get(id), do: PD.get({:corundum_cell, id})
  def set(id, v), do: (PD.put({:corundum_cell, id}, v); v)

  @doc "String append; returns the new length"
  def append(id, s) when is_binary(s) do
    cur = PD.get({:corundum_cell, id}) || ""
    PD.put({:corundum_cell, id}, cur <> s)
    nil
  end

  def add(id, n) when is_integer(n), do: set(id, (get(id) || 0) + n)
end
