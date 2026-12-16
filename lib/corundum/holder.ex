defmodule Corundum.Holder do
  @moduledoc """
  Objects whose state lives outside the value: an internal tool for shims and
  patches, not a language feature. A class that includes `Corundum::Holder`
  (shims/corundum/holder.rb) keeps its instance variables in the process
  dictionary; the object itself is a small handle, so every copy of it sees the
  same state.

  It is for the few library objects that are identities, not values: a database
  connection, its transactions. The model is Ecto's: DBConnection gives a
  process a `pool_ref`, keeps the connection's state in a table behind it, and
  each operation reads the state there and writes it back. As there, the state
  belongs to one process at a time; `export/1` and `import/1` move it when a
  connection goes to or from its pool.

  Only programs with such a class have holder-aware instance variable code
  (`mode/1`); in the others nothing changes.
  """
  alias Corundum.Obj

  @doc "The ivars map of a new holder-backed object."
  def new(ivars \\ %{}) do
    id = make_ref()
    Process.put({:corundum_holder, id}, ivars)
    %{__holder__: id}
  end

  def state(%{__holder__: id}), do: state_of(id)
  def state(ivars), do: ivars

  @doc "An ivar the object's own map doesn't have: in its holder, or nil."
  def miss(%{__holder__: id}, key) do
    case state_of(id) do
      %{^key => v} -> v
      _ -> nil
    end
  end

  def miss(_, _), do: nil

  def get(ivars, key), do: Map.get(state(ivars), key)
  def key?(ivars, key), do: is_map_key(state(ivars), key)

  def put(%Obj{ivars: %{__holder__: id}} = o, key, v) do
    k = {:corundum_holder, id}
    Process.put(k, Map.put(state_of(id), key, v))
    o
  end

  def put(%Obj{ivars: iv} = o, key, v), do: %{o | ivars: Map.put(iv, key, v)}

  def drop(%Obj{ivars: %{__holder__: id}} = o, key) do
    k = {:corundum_holder, id}
    Process.put(k, Map.delete(state_of(id), key))
    o
  end

  def drop(%Obj{ivars: iv} = o, key), do: %{o | ivars: Map.delete(iv, key)}

  def merge(%{__holder__: id} = iv, new) do
    k = {:corundum_holder, id}
    Process.put(k, Map.merge(state_of(id), new))
    iv
  end

  def merge(iv, new), do: Map.merge(iv, new)

  def holder?(%Obj{ivars: %{__holder__: _}}), do: true
  def holder?(_), do: false

  def dup(%Obj{ivars: %{__holder__: _} = iv} = o), do: %{o | ivars: new(state(iv))}

  @doc "Forget an object's state (its handles read as empty)."
  def release(%Obj{ivars: %{__holder__: id}}), do: (Process.delete({:corundum_holder, id}); nil)
  def release(_), do: nil

  defp state_of(id) do
    case Process.get({:corundum_holder, id}) do
      nil -> :persistent_term.get({:corundum_holder, id}, %{})
      st -> st
    end
  end

  @doc """
  Make an object's state (and that of every holder reachable from it) readable
  in every process: for what's set up at boot and then only read, like a route
  set. A process that changes it changes its own copy.
  """
  def publish(v) do
    for {id, st} <- collect(v, %{}) do
      :persistent_term.put({:corundum_holder, id}, st)
      Process.delete({:corundum_holder, id})
    end

    v
  end

  # --- moving between processes -------------------------------------------
  @doc "The object with the state of every holder reachable from it."
  def export(v), do: {v, collect(v, %{})}

  @doc "Install an exported object's state in this process."
  def import({v, states}) do
    Enum.each(states, fn {id, st} -> Process.put({:corundum_holder, id}, st) end)
    v
  end

  @doc "Remove an exported object's state from this process."
  def forget({_, states}), do: Enum.each(states, fn {id, _} -> Process.delete({:corundum_holder, id}) end)

  defp collect(%Obj{ivars: %{__holder__: id} = iv}, seen) do
    if is_map_key(seen, id) do
      seen
    else
      st = state(iv)
      collect(st, Map.put(seen, id, st))
    end
  end

  defp collect(%_{} = s, seen), do: collect(Map.from_struct(s), seen)
  defp collect(%{} = m, seen), do: Enum.reduce(m, seen, fn {k, v}, seen -> collect(v, collect(k, seen)) end)
  defp collect([h | t], seen), do: collect(t, collect(h, seen))
  defp collect(t, seen) when is_tuple(t), do: t |> Tuple.to_list() |> Enum.reduce(seen, &collect/2)
  defp collect(_, seen), do: seen

  # --- code generation -----------------------------------------------------
  @doc "Is the program being compiled one with holder classes?"
  def mode, do: Process.get(:corundum_holders, false)
  def mode(on?), do: Process.put(:corundum_holders, on?)
end
