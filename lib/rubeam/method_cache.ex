defmodule RuBEAM.MethodCache do
  require RuBEAM.PD, as: PD
  @moduledoc """
  Where dynamic dispatch found a method, shared by all processes.

  A compiled program's class table never changes, so only methods defined,
  removed or included at run time (Runtime.put_dyn, drop_dyn, dyn_include) can
  make an entry wrong: each of them moves the version on. A row holds the
  version it was looked up at, and one from another version counts as absent.

  Rows stay small, as ETS copies them out: a method made at run time (with what
  it captured) is kept as the class whose table has it, not as itself.

  Each request runs in a new process, whose own copy (the process dictionary)
  starts empty, so it would look up every method in the table and keep it
  again. The table is also published as one persistent term, read without
  copying: after a lookup adds a row, the table's owner publishes it again
  (at most every half second, and only while rows are being added, which is
  while the program warms up; a put makes the VM scan every process). A
  lookup reads that first, and the process's own copy only for what it lacks.
  """

  alias RuBEAM.Runtime

  # names can come from outside (`respond_to?(params[:x])`)
  @max 100_000
  # misses kept for names that are no atom (keep?)
  @max_odd 5_000
  # {counters, version, %{program => %{key => found}}, %{class's module => {class, %{name => found}, %{name => found}}}}: the
  # last is instance/6's, public methods and any. (An atom as its key, and
  # a program's rows by the bare key: every lookup hashes both, and with the
  # module and the program in them that was half of its 112 ns)
  @snap :rubeam_method_snapshot
  @every 500

  @doc "moves on when a method is defined, removed or included at run time"
  def version, do: :counters.get(elem(state(), 1), 1)

  def changed, do: :counters.add(elem(state(), 1), 1, 1)

  @doc "the method `find` finds, for this program, kind of receiver, class and name"
  def method(%{main: main} = program, key, name, find) do
    # (the published snapshot first: it's read without copying, and in a
    # request's new process the process's own copy nearly always misses, a
    # second hash of the key for nothing. It holds the counters too, so a hit
    # reads one persistent term, not two)
    case :persistent_term.get(@snap, nil) do
      {c, v, %{^main => %{^key => found}}, _} ->
        if :counters.get(c, 1) == v, do: resolve(found, program, name, find), else: unpublished({main, key}, program, name, find)

      _ ->
        unpublished({main, key}, program, name, find)
    end
  end

  @doc """
  method/4 for an object of a compiled class: published by the class's module, then by
  name, so a hit hashes an atom and a string, not a tuple with two strings (95 -> 45 ns)
  """
  def instance(%{main: main} = program, m, class, name, private?, find) do
    with {c, v, _, %{^m => {^class, public, any}}} <- :persistent_term.get(@snap, nil),
         %{^name => found} <- if(private?, do: any, else: public),
         true <- :counters.get(c, 1) == v do
      resolve(found, program, name, find)
    else
      _ -> unpublished({main, {:instance, class, name, private?, m}}, program, name, find)
    end
  end

  defp unpublished(k, program, name, find) do
    {t, c} = state()
    v = :counters.get(c, 1)

    case PD.get(k) do
      {^v, found} -> found
      _ -> shared(t, k, v, program, name, find)
    end
  end

  defp resolve({:dynamic_in, owner}, program, name, find) do
    case Runtime.dyn_table(program.main, owner) do
      %{^name => e} -> {:dynamic, e}
      _ -> plain(find.())
    end
  end

  defp resolve(found, _, _, _), do: found

  defp keep(_t, k, v, found) do
    PD.put(k, {v, found})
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
          found -> if keep?(name, found), do: put(t, k, v, found), else: found
        end
    end
  end

  @doc """
  Whether to keep what a lookup of `name` found. A miss for a name that is no
  atom anywhere may be someone's made-up name (`respond_to?(params[:x])`), and
  each new one would add a row and republish the table, until it's full. The
  program's own names that aren't atoms (`superclass=`, `title_was`: Rails asks
  for these each request, and recomputing them cost /posts 3%) are far fewer
  than @max_odd: those are kept until that many, and no more.
  """
  def keep?(name, found) when found in [nil, false, :none, :own, :missing], do: odd(name)
  def keep?(name, {false, _}), do: odd(name)
  def keep?(name, {:const, _, nil}), do: odd(name)
  def keep?(_, _), do: true

  defp odd(name) do
    RuBEAM.Values.existing_atom(name) != nil or
      (c = elem(state(), 1); :counters.get(c, 3) < @max_odd and :counters.add(c, 3, 1) == :ok)
  end

  @doc "any small value that follows from the class table alone"
  def static(%{main: main}, key, fun) do
    # (published with the rest, whatever the version: read without copying)
    case :persistent_term.get(@snap, nil) do
      {_, _, %{^main => %{^key => found}}, _} ->
        found

      _ ->
        k = {main, key}
        {t, _} = state()

        case :ets.lookup(t, k) do
          [{_, _, found}] -> found
          _ -> put(t, k, 0, fun.())
        end
    end
  end

  @doc """
  Where `find` finds the constant `name` from a class (`self.class::LIMIT`, `const_get`), until another constant is
  defined: that has a version of its own, as an application defines them all through its boot.
  """
  def constant(program, key, name, find) do
    {t, c} = state()
    now = :counters.get(c, 4)

    case method(program, key, name, fn -> {:const, now, find.()} end) do
      {:const, ^now, found} ->
        found

      _ ->
        found = {:const, now, find.()}
        k = {program.main, key}
        if keep?(name, found), do: keep(t, k, :counters.get(c, 1), put(t, k, :counters.get(c, 1), found))
        elem(found, 2)
    end
  end

  @doc "a constant that wasn't there is now"
  def constant_added, do: :counters.add(elem(state(), 1), 4, 1)

  def plain({:dynamic_in, _, e}), do: {:dynamic, e}
  def plain(m), do: m

  defp put(t, k, v, found) do
    if :ets.info(t, :size) < @max do
      :ets.insert(t, {k, v, found})
      :counters.put(elem(state(), 1), 2, 1)
    end

    found
  end

  # the table's owner: publishes the rows of the current version when some were
  # added since it last did
  defp publisher(t, c) do
    receive do
    after
      @every ->
        if :counters.get(c, 2) == 1 do
          :counters.put(c, 2, 0)
          v = :counters.get(c, 1)
          # (and static's rows, at version 0, which no definition makes wrong)
          rows = :ets.select(t, [{{:"$1", v, :"$2"}, [], [{{:"$1", :"$2"}}]}, {{:"$1", 0, :"$2"}, [], [{{:"$1", :"$2"}}]}])
          {objects, rows} = Enum.split_with(rows, &match?({{_, {:instance, _, _, _, _}}, _}, &1))
          rows = rows |> Enum.group_by(fn {{main, _}, _} -> main end, fn {{_, key}, found} -> {key, found} end) |> Map.new(fn {main, l} -> {main, Map.new(l)} end)
          :persistent_term.put(@snap, {c, v, rows, by_module(objects)})
        end

        publisher(t, c)
    end
  end

  # (a module that two class names share is published for the first: the other's rows
  # are found in the table)
  defp by_module(rows) do
    Enum.reduce(rows, %{}, fn {{_, {:instance, class, name, private?, m}}, found}, acc ->
      case acc[m] || {class, %{}, %{}} do
        {^class, public, any} -> Map.put(acc, m, if(private?, do: {class, public, Map.put(any, name, found)}, else: {class, Map.put(public, name, found), any}))
        _ -> acc
      end
    end)
  end

  defp state do
    case :persistent_term.get(__MODULE__, nil) do
      nil -> :global.trans({__MODULE__, self()}, fn -> :persistent_term.get(__MODULE__, nil) || start() end)
      s -> s
    end
  end

  # (counter 1: the version; 2: rows added since the last publish; 3: misses
  # kept for names that are no atom; 4: the constants' version)
  defp start do
    me = self()
    c = :counters.new(4, [])
    # (version 0 is of static/3's rows alone, which every version takes over)
    :counters.put(c, 1, 1)

    spawn(fn ->
      t = :ets.new(__MODULE__, [:set, :public, read_concurrency: true])
      send(me, {__MODULE__, t})
      publisher(t, c)
    end)

    t = receive do: ({__MODULE__, t} -> t)
    s = {t, c}
    :persistent_term.put(__MODULE__, s)
    s
  end
end
