defmodule RuBEAM.Native.ThreadQueue do
  @moduledoc """
  Thread::Queue and SizedQueue (shims/thread.rb): a process that holds the
  items, so that threads share them, and `pop` waits for one.

  One made while the program boots lives as long as it does. Another ends a
  minute after the last process that used it (its maker counts): long enough for
  a thread it was given to to have used it.
  """
  alias RuBEAM.Native.Deadline
  alias RuBEAM.RubyError
  @linger 60_000

  @doc "max nil: no limit"
  def start(items, max) do
    RuBEAM.Native.SharedMap.share(items)
    maker = if :erlang.get(:rubeam_booting) != true, do: self()

    spawn(fn ->
      q = %{items: :queue.from_list(items), max: max, closed: false, poppers: [], pushers: [], users: %{}, kept: maker == nil}
      loop(if(maker, do: used_by(q, maker), else: q))
    end)
  end

  @doc "true, or :closed, :full (not taken at once, or in time)"
  def push(q, item, non_block?, timeout), do: wait_for(q, {:push, RuBEAM.Native.SharedMap.share(item)}, non_block?, timeout) |> name()

  @doc "[item], [] for a closed and empty one, or nil: none at once, or in time"
  def pop(q, non_block?, timeout) do
    case wait_for(q, :pop, non_block?, timeout) do
      {:item, x} -> [x]
      :closed -> []
      _ -> nil
    end
  end

  def close(q), do: ask(q, :close)
  def closed(q), do: ask(q, :closed)
  def clear(q), do: ask(q, :clear)
  def size(q), do: ask(q, :size)
  def waiting(q), do: ask(q, :waiting)
  def max(q, n), do: ask(q, {:max, n})

  defp name(true), do: true
  defp name(a), do: to_string(a)

  # (what it answers when there's nothing to give, or no room, is `:later`: the
  # real answer follows)
  defp wait_for(q, what, non_block?, timeout) do
    ref = Process.monitor(q)
    send(q, {:ask, self(), ref, {what, non_block?}})

    answer =
      receive do
        {^ref, :later} -> later(q, ref, timeout)
        {^ref, answer} -> answer
        {:DOWN, ^ref, _, _, _} -> gone!()
      end

    Process.demonitor(ref, [:flush])
    if answer == :full and not non_block?, do: Deadline.check!()
    answer
  end

  defp later(q, ref, timeout) do
    receive do
      {^ref, answer} -> answer
      {:DOWN, ^ref, _, _, _} -> gone!()
    after
      Deadline.clip(if(timeout, do: Kernel.max(round(timeout * 1000), 0), else: :infinity)) ->
        # (it may have been answered just now: that came before this does)
        send(q, {:cancel, self(), ref})

        receive do
          {^ref, answer} -> answer
          {:DOWN, ^ref, _, _, _} -> gone!()
        end
    end
  end

  defp ask(q, what) do
    ref = Process.monitor(q)
    send(q, {:ask, self(), ref, what})

    receive do
      {^ref, answer} -> Process.demonitor(ref, [:flush]); answer
      {:DOWN, ^ref, _, _, _} -> gone!()
    end
  end

  defp gone!, do: RubyError.raise!("ThreadError", "this queue has ended: every thread that used it did, over a minute ago")

  defp loop(q) do
    receive do
      {:ask, from, ref, what} ->
        {answer, q} = handle(what, {from, ref}, used_by(q, from))
        send(from, {ref, answer})
        loop(q)

      {:cancel, from, ref} ->
        w = &match?({{^from, ^ref}, _}, &1)
        # (not waiting: answered already, and it has that one)
        if Enum.any?(q.poppers ++ q.pushers, w), do: send(from, {ref, :full})
        loop(%{q | poppers: Enum.reject(q.poppers, w), pushers: Enum.reject(q.pushers, w)})

      {:DOWN, _, :process, pid, _} ->
        w = &match?({{^pid, _}, _}, &1)
        loop(%{q | users: Map.delete(q.users, pid), poppers: Enum.reject(q.poppers, w), pushers: Enum.reject(q.pushers, w)})
    after
      if(q.kept or q.users != %{}, do: :infinity, else: @linger) -> :ok
    end
  end

  defp used_by(%{kept: true} = q, _), do: q
  defp used_by(%{users: users} = q, pid) when is_map_key(users, pid), do: q
  defp used_by(q, pid), do: %{q | users: Map.put(q.users, pid, Process.monitor(pid))}

  defp handle({{:push, _}, _}, _, %{closed: true} = q), do: {:closed, q}

  defp handle({{:push, x}, non_block?}, who, q) do
    cond do
      # someone waits for it: the first who came
      q.poppers != [] ->
        [{popper, _} | poppers] = q.poppers
        answer(popper, {:item, x})
        {true, %{q | poppers: poppers}}

      q.max == nil or :queue.len(q.items) < q.max -> {true, %{q | items: :queue.in(x, q.items)}}
      non_block? -> {:full, q}
      true -> {:later, %{q | pushers: q.pushers ++ [{who, x}]}}
    end
  end

  defp handle({:pop, non_block?}, who, q) do
    case :queue.out(q.items) do
      {{:value, x}, items} -> {{:item, x}, room(%{q | items: items})}
      {:empty, _} when q.closed -> {:closed, q}
      {:empty, _} when non_block? -> {:none, q}
      {:empty, _} -> {:later, %{q | poppers: q.poppers ++ [{who, nil}]}}
    end
  end

  defp handle(:close, _, q) do
    for {w, _} <- q.poppers ++ q.pushers, do: answer(w, :closed)
    {true, %{q | closed: true, poppers: [], pushers: []}}
  end

  defp handle(:closed, _, q), do: {q.closed, q}
  defp handle(:clear, _, q), do: {true, room(%{q | items: :queue.new()})}
  defp handle(:size, _, q), do: {:queue.len(q.items), q}
  defp handle(:waiting, _, q), do: {length(q.poppers) + length(q.pushers), q}
  defp handle({:max, n}, _, q), do: {true, room(%{q | max: n})}

  # those who wait to push, while there's room
  defp room(%{pushers: [{w, x} | rest]} = q) do
    if q.max == nil or :queue.len(q.items) < q.max do
      answer(w, true)
      room(%{q | items: :queue.in(x, q.items), pushers: rest})
    else
      q
    end
  end

  defp room(q), do: q

  defp answer({from, ref}, a), do: send(from, {ref, a})
end
