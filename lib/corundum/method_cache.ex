defmodule Corundum.MethodCache do
  @moduledoc """
  Where dynamic dispatch found a method, shared by all processes.

  A compiled program's class table never changes, so only methods defined,
  removed or included at run time (Runtime.put_dyn, drop_dyn, dyn_include) can
  make an entry wrong: each of them moves the version on. A row holds the
  version it was looked up at, and one from another version counts as absent.

  Rows stay small, as ETS copies them out: a method made at run time (with what
  it captured) is kept as the class whose table has it, not as itself.
  """

  alias Corundum.Runtime

  # names can come from outside (`respond_to?(params[:x])`)
  @max 100_000

  @doc "moves on when a method is defined, removed or included at run time"
  def version, do: :counters.get(elem(state(), 1), 1)

  def changed, do: :counters.add(elem(state(), 1), 1, 1)

  @doc "the method `find` finds, for this program, kind of receiver, class and name"
  def method(program, key, name, find) do
    {t, c} = state()
    v = :counters.get(c, 1)
    k = {program.main, key}

    # (this process's copy first: a lookup in the process dictionary costs a
    # fraction of one in the shared table, which copies the row out)
    case Process.get(k) do
      {^v, found} -> found
      _ -> shared(t, k, v, program, name, find)
    end
  end

  defp keep(_t, k, v, found) do
    Process.put(k, {v, found})
    found
  end

  defp shared(t, k, v, program, name, find) do
    case :ets.lookup(t, k) do
      # (the process may keep the method itself: defining one moves the version on)
      [{_, ^v, {:dynamic_in, owner}}] ->
        case Runtime.dyn_table(program.main, owner) do
          %{^name => e} -> keep(t, k, v, {:dynamic, e})
          _ -> plain(find.())
        end

      [{_, ^v, found}] ->
        keep(t, k, v, found)

      _ ->
        case find.() do
          {:dynamic_in, owner, e} -> put(t, k, v, {:dynamic_in, owner}); {:dynamic, e}
          %_{} = m -> m
          found -> put(t, k, v, found)
        end
    end
  end

  @doc "any small value that follows from the class table alone"
  def static(program, key, fun) do
    {t, _} = state()
    k = {program.main, key}

    case :ets.lookup(t, k) do
      [{_, _, found}] -> found
      _ -> put(t, k, 0, fun.())
    end
  end

  def plain({:dynamic_in, _, e}), do: {:dynamic, e}
  def plain(m), do: m

  defp put(t, k, v, found) do
    if :ets.info(t, :size) < @max, do: :ets.insert(t, {k, v, found})
    found
  end

  defp state do
    case :persistent_term.get(__MODULE__, nil) do
      nil -> :global.trans({__MODULE__, self()}, fn -> :persistent_term.get(__MODULE__, nil) || start() end)
      s -> s
    end
  end

  defp start do
    me = self()

    spawn(fn ->
      send(me, {__MODULE__, :ets.new(__MODULE__, [:set, :public, read_concurrency: true])})
      Process.sleep(:infinity)
    end)

    t = receive do: ({__MODULE__, t} -> t)
    s = {t, :counters.new(1, [])}
    :persistent_term.put(__MODULE__, s)
    s
  end
end
