defmodule RuBEAM.Native.Memo do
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

  @doc "for the key of an answer that follows from which methods there are: moves on when one is defined at run time"
  def methods_version, do: RuBEAM.MethodCache.version()

  @doc "stores `value` for `key` when both are plain values; returns value"
  def put(ns, key, value) do
    t = table()

    if plain?(key) and plain?(value) and :ets.info(t, :size) < @max,
      do: :ets.insert(t, {{ns, key}, value})

    value
  end

  # Answers that hold until something changes (`version` is another value then), at most `max` of a version: a program, or
  # a client, can make up keys. One more, or the first answer of a new version, drops those before it (a scan of the table).

  @doc "a text that holds on to no larger one it was cut from, to be kept"
  def own(x) when is_binary(x), do: :binary.copy(x)
  def own(x), do: x

  @doc "the value put_few/5 stored, or :__missing__"
  def get_few(name, version, key), do: get({name, version}, key)

  def put_few(name, version, key, value, max) do
    t = table()

    if plain?(version) and plain?(key) and plain?(value) do
      n = :ets.update_counter(t, {:few, name, version}, 1, {{:few, name, version}, 0})

      if n == 1 do
        :ets.select_delete(t, [{{{{name, :"$1"}, :_}, :_}, [{:"=/=", :"$1", {:const, version}}], [true]}])
        :ets.select_delete(t, [{{{:few, name, :"$1"}, :_}, [{:"=/=", :"$1", {:const, version}}], [true]}])
      end

      # (full of what one client made up, maybe: what's asked for now gets its place)
      if n > max do
        :ets.select_delete(t, [{{{{name, version}, :_}, :_}, [], [true]}])
        :ets.insert(t, {{:few, name, version}, 1})
      end

      if :ets.info(t, :size) < @max, do: :ets.insert(t, {{{name, version}, key}, value})
    end

    value
  end

  # Answers read without copying them, for the few that are big and asked for by
  # every request (a lookup context's details, with 35 formats: 1.4 us -> 0.3).
  # Persistent terms: each new one copies the index of them all, so past the
  # first @max_shared an answer goes to the table with the others.
  @max_shared 500

  @doc "get/2 of what put_shared/3 stored"
  def get_shared(ns, key) do
    case :persistent_term.get({__MODULE__, ns, key}, @missing) do
      @missing -> get(ns, key)
      v -> v
    end
  end

  @doc "put/3 for an answer that's read often, big, and one of few"
  def put_shared(ns, key, value) do
    if plain?(key) and plain?(value) do
      # (counted first: of many requests at once, none goes past the limit)
      if :atomics.add_get(shared(), 1, 1) <= @max_shared,
        do: RuBEAM.Once.put({__MODULE__, ns, key}, value),
        else: put(ns, key, value)
    end

    value
  end

  defp shared do
    case :persistent_term.get({__MODULE__, :shared}, nil) do
      nil -> RuBEAM.Once.put({__MODULE__, :shared}, :atomics.new(1, []))
      a -> a
    end
  end

  @doc false
  def plain?(%RuBEAM.Obj{ivars: %{__holder__: _}}), do: false
  def plain?(%RuBEAM.Obj{ivars: iv}), do: plain?(iv)
  def plain?({:shared_map, _}), do: false
  # (structs too: a RuBEAM.Proc holds a function)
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
