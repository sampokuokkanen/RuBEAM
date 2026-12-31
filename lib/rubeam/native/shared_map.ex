defmodule RuBEAM.Native.SharedMap do
  require RuBEAM.PD, as: PD
  @moduledoc """
  The table behind `Concurrent::Map` (shims/concurrent/map.rb): an identity, as
  in Ruby, so a cache filled through one reference is full through all of them.

  A new map is its process's own, and goes away with it (one made during a
  request). When it becomes reachable from a constant, a class's instance
  variable, another shared map or another process, `share/1` moves it to where
  every process reads it: an entry per key in persistent_term (read without
  copying; adding a key is cheap, replacing or deleting one is not, which suits
  caches), and the keys in an ETS table, for going through them in order.
  """
  alias RuBEAM.Obj

  @missing {:sym, "__missing__"}

  def new do
    :persistent_term.get(__MODULE__, nil) || start()
    id = make_ref()
    PD.put({__MODULE__, id}, %{})
    PD.put({__MODULE__, :local}, (PD.get({__MODULE__, :local}) || 0) + 1)
    {:shared_map, id}
  end

  @doc "the value, or :__missing__"
  def get({:shared_map, id}, k) do
    case PD.get({__MODULE__, id}) do
      nil ->
        case :persistent_term.get({__MODULE__, id, k}, nil) do
          {_, v} -> v
          nil -> @missing
        end

      %{^k => {_, v}} -> v
      _ -> @missing
    end
  end

  def put({:shared_map, id}, k, v) do
    case PD.get({__MODULE__, id}) do
      nil ->
        RuBEAM.Kept.keep(share(v))
        RuBEAM.Kept.keep(share(k))
        key = {__MODULE__, id, k}

        case :persistent_term.get(key, nil) do
          {_, ^v} ->
            :ok

          {n, old} ->
            :persistent_term.put(key, {n, v})
            RuBEAM.Kept.replaced(old)

          nil ->
            n = order()

            case RuBEAM.Once.put(key, {n, v}) do
              {^n, _} -> :ets.insert(table(), {{id, n}, k})
              {_, ^v} -> :ok
              # (another process was first, with another value: the last one stays)
              {n, _} -> :persistent_term.put(key, {n, v})
            end
        end

      %{^k => {n, _}} = m ->
        PD.put({__MODULE__, id}, %{m | k => {n, v}})

      m ->
        PD.put({__MODULE__, id}, Map.put(m, k, {order(), v}))
    end

    v
  end

  @doc "put unless there is one; the value that's there (another process may have been first)"
  def put_new(m, k, v), do: m |> put_first(k, v) |> elem(1)

  @doc "put unless there is one: the one that's there, or nil when there was none"
  def put_if_absent(m, k, v) do
    case put_first(m, k, v) do
      {true, _} -> nil
      {false, there} -> there
    end
  end

  # {whether it's this one, the value that's there}
  defp put_first({:shared_map, id} = m, k, v) do
    case get(m, k) do
      @missing ->
        cond do
          PD.get({__MODULE__, id}) != nil ->
            {true, put(m, k, v)}

          # (a record of a process that isn't first stays its own to change: RuBEAM.Kept)
          RuBEAM.Kept.moves?([k, v]) ->
            RuBEAM.Native.Lock.with_lock({__MODULE__, id, k}, fn ->
              case get(m, k) do
                @missing -> add(id, k, v)
                there -> {false, there}
              end
            end)

          true ->
            add(id, k, v)
        end

      there ->
        {false, there}
    end
  end

  defp add(id, k, v) do
    RuBEAM.Kept.keep(share(v))
    RuBEAM.Kept.keep(share(k))
    n = order()
    {there, v} = RuBEAM.Once.put({__MODULE__, id, k}, {n, v})
    if there == n, do: :ets.insert(table(), {{id, n}, k})
    {there == n, v}
  end

  @doc "remove a key; its value, or nil"
  def delete({:shared_map, id} = sm, k) do
    case get(sm, k) do
      @missing ->
        nil

      v ->
        case PD.get({__MODULE__, id}) do
          nil ->
            case :persistent_term.get({__MODULE__, id, k}, nil) do
              {n, _} ->
                :persistent_term.erase({__MODULE__, id, k})
                :ets.delete(table(), {id, n})
                RuBEAM.Kept.replaced([k, v])

              nil ->
                :ok
            end

          m ->
            PD.put({__MODULE__, id}, Map.delete(m, k))
        end

        v
    end
  end

  def clear(sm), do: (Enum.each(keys(sm), &delete(sm, &1)); nil)

  def keys({:shared_map, id}) do
    case PD.get({__MODULE__, id}) do
      nil -> :ets.select(table(), [{{{id, :_}, :"$1"}, [], [:"$1"]}])
      m -> m |> Enum.sort_by(fn {_, {n, _}} -> n end) |> Enum.map(&elem(&1, 0))
    end
  end

  def size({:shared_map, id}) do
    case PD.get({__MODULE__, id}) do
      nil -> :ets.select_count(table(), [{{{id, :_}, :_}, [], [true]}])
      m -> map_size(m)
    end
  end

  def to_h(sm), do: {:hash, for(k <- keys(sm), (v = get(sm, k)) != @missing, do: {k, v})}

  @doc "Make every map reachable from v one that all processes see. Returns v."
  # (only this process's own maps are moved: with none, there's nothing to look
  # for, and the walk, which goes into every holder's state, is skipped. A
  # connection's checkin shares what the request changed: 232 calls)
  def share(v) do
    case PD.get({__MODULE__, :local}) do
      nil -> :ok
      0 -> :ok
      _ -> walk(v, %{})
    end

    v
  end

  defp walk({:shared_map, id}, seen) do
    case PD.delete({__MODULE__, id}) do
      nil ->
        seen

      m ->
        PD.put({__MODULE__, :local}, PD.get({__MODULE__, :local}) - 1)
        # (it's shared from here on: an entry that refers back to it ends there)
        Enum.reduce(m, seen, fn {k, {n, v}}, seen ->
          seen = walk(v, walk(k, seen))
          :persistent_term.put({__MODULE__, id, RuBEAM.Kept.keep(k)}, {n, RuBEAM.Kept.keep(v)})
          :ets.insert(table(), {{id, n}, k})
          seen
        end)
    end
  end

  defp walk(%Obj{ivars: %{__holder__: {:shared, _}}}, seen), do: seen

  defp walk(%Obj{ivars: %{__holder__: id} = iv}, seen) do
    if is_map_key(seen, id), do: seen, else: walk(RuBEAM.Holder.known_state(iv), Map.put(seen, id, true))
  end

  defp walk(m, seen) when is_map(m), do: :maps.fold(fn k, v, seen -> walk(v, walk(k, seen)) end, seen, m)
  defp walk([h | t], seen), do: walk(t, walk(h, seen))
  defp walk(t, seen) when is_tuple(t), do: walk_tuple(t, tuple_size(t), seen)

  defp walk(f, seen) when is_function(f) do
    case :erlang.fun_info(f, :env) do
      {:env, env} when is_list(env) -> walk(env, seen)
      _ -> seen
    end
  end

  defp walk(_, seen), do: seen

  defp walk_tuple(_, 0, seen), do: seen
  defp walk_tuple(t, n, seen), do: walk_tuple(t, n - 1, walk(elem(t, n - 1), seen))

  defp order, do: :erlang.unique_integer([:monotonic])
  defp table, do: :persistent_term.get(__MODULE__)

  @doc "A named table for every process, which outlives the one that asks for it"
  def start_table(name) do
    :global.trans({name, self()}, fn ->
      if :ets.whereis(name) == :undefined do
        me = self()

        spawn(fn ->
          :ets.new(name, [:named_table, :ordered_set, :public, read_concurrency: true, write_concurrency: true])
          send(me, {name, :ready})
          Process.sleep(:infinity)
        end)

        receive do: ({^name, :ready} -> :ok)
      end
    end)
  end

  defp start do
    :global.trans({__MODULE__, self()}, fn ->
      :persistent_term.get(__MODULE__, nil) ||
        (
          me = self()

          spawn(fn ->
            send(me, {__MODULE__, :ets.new(__MODULE__, [:ordered_set, :public, read_concurrency: true])})
            Process.sleep(:infinity)
          end)

          t = receive do: ({__MODULE__, t} -> t)
          :persistent_term.put(__MODULE__, t)
          t
        )
    end)
  end
end
