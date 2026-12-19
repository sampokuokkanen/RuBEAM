defmodule Corundum.Native.Memo do
  @moduledoc """
  Results of pure work, shared by every process, keyed by value: a key is a
  term, so two keys are the same when they are equal as values (an Arel tree
  built twice is one key). For patches that skip work whose answer follows
  from its input alone (`QueryIntent#compile_arel!`: SQL from an Arel tree).

  Nothing with identity is stored, as a key or a value: a holder, a shared
  map, a function, a pid or a reference stands for state the term doesn't
  show, so `put` leaves those out (the work is done again each time). The
  table stops growing at #{100_000} entries, as keys can come from outside
  (SQL written with literal values).

  An ETS table: a hit copies out the value only (`lookup_element`), never the key.
  """

  @max 100_000
  @missing {:sym, "__missing__"}

  @doc "the value stored for `key` in table `ns`, or :__missing__"
  def get(ns, key) do
    try do
      :ets.lookup_element(table(), {ns, key}, 2)
    rescue
      ArgumentError -> @missing
    end
  end

  @doc "stores `value` for `key` when both are plain values; returns value"
  def put(ns, key, value) do
    t = table()

    if plain?(key) and plain?(value) and :ets.info(t, :size) < @max,
      do: :ets.insert(t, {{ns, key}, value})

    value
  end

  @doc false
  def plain?(%Corundum.Obj{ivars: %{__holder__: _}}), do: false
  def plain?(%Corundum.Obj{ivars: iv}), do: plain?(iv)
  def plain?({:shared_map, _}), do: false
  # (structs too: a Corundum.Proc holds a function)
  def plain?(m) when is_map(m), do: Enum.all?(:maps.to_list(m), fn {k, v} -> plain?(k) and plain?(v) end)
  def plain?([h | t]), do: plain?(h) and plain?(t)
  def plain?(t) when is_tuple(t), do: Enum.all?(Tuple.to_list(t), &plain?/1)
  def plain?(x) when is_function(x) or is_pid(x) or is_reference(x) or is_port(x), do: false
  def plain?(_), do: true

  defp table do
    case :persistent_term.get(__MODULE__, nil) do
      nil -> start()
      t -> t
    end
  end

  # (owned by a process of its own: a request's process ends with its request)
  defp start do
    :global.trans({__MODULE__, self()}, fn ->
      :persistent_term.get(__MODULE__, nil) ||
        (
          me = self()

          spawn(fn ->
            send(me, {__MODULE__, :ets.new(__MODULE__, [:set, :public, read_concurrency: true])})
            Process.sleep(:infinity)
          end)

          t = receive do: ({__MODULE__, t} -> t)
          :persistent_term.put(__MODULE__, t)
          t
        )
    end)
  end
end
