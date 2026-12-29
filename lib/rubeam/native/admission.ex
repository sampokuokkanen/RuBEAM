defmodule RuBEAM.Native.Admission do
  @moduledoc """
  How many requests the server works on at once.

  Every request running holds its heap, its database connection and its share
  of the caches, so with the cores busy already, one more started only makes
  the others take longer: 256 requests that compute held 900 MB, and a page of
  ten queries answered a third fewer requests/s with 256 connections than with 32.
  Up to `limit` requests start at once. Past that a request starts when the
  cores have room, which they do while others wait (for a query, a sleep,
  another server); else it waits for one to finish, the first in line first (about: another
  that looks at that very moment may take the place, and the first waits for the next).

  A request counts for its first @long ms only. One that takes longer gives its place back
  and carries on, and the VM takes turns between them all: with places kept, 64
  requests computing for 200 ms each left a quick page 300 requests/s, of 5,200.
  And no request waits longer than @patience.

  Pages known to be quick don't take part: they hold little and are done soon, and standing in
  line cost /posts, at 0.4 ms, more than it gave. What a page's requests did last is kept in
  reductions, which are the same on a busy machine (`done/2`), by the caller's slot for its path. A
  page not seen yet counts as slow.

  A place is taken by the connection's process (`enter/1`, which gives a ticket) and given back
  once (`leave/2`): by the request's own process, which no client can end, or
  by the connection's when @long is over. One that leaves only
  wakes the first in line, which then counts itself: a client that went away
  while waiting takes no place with it.
  """

  @per_core 4
  # ms: how often the first in line looks for itself, and the others, who are woken
  # as a rule, and how long one waits at most
  @look 5
  @look_behind 25
  @patience 100
  @long 20
  # reductions: /posts takes 16,000-19,000, and a page of ten queries 22,000-26,000: with 256
  # connections that one answers 5% fewer requests/s going ahead, and 10% more standing in
  # line. What stands in line is slowed by less than 3%. A change that makes such a page
  # do less may take it under this: measure it with 256 connections
  @quick 21_000
  @slots 4096

  def slots, do: @slots

  def long, do: @long

  @doc "nil: no limit (RUBEAM_REQUESTS_AT_ONCE=0)"
  def new do
    cores = System.schedulers_online()

    case System.get_env("RUBEAM_REQUESTS_AT_ONCE") do
      v when v in [nil, ""] -> new(@per_core * cores, cores)
      "0" -> nil
      v ->
        case Integer.parse(v) do
          {n, ""} when n > 0 -> new(n, cores)
          _ -> RuBEAM.RubyError.raise!("ArgumentError", "RUBEAM_REQUESTS_AT_ONCE must be a number of requests, or 0 for no limit, not #{inspect(v)}")
        end
    end
  end

  defp new(limit, cores) do
    line = :ets.new(:rubeam_requests_waiting, [:ordered_set, :public, write_concurrency: :auto])
    {:atomics.new(1, signed: true), line, limit, 2 * cores, :atomics.new(@slots, signed: false)}
  end

  @doc "`enter/1` for a request to the page of this slot: a quick one goes ahead"
  def enter(nil, _), do: nil
  def enter({_, _, _, _, work} = a, slot), do: if(:atomics.get(work, slot) in 1..@quick, do: nil, else: enter(a))

  @doc """
  Called by a request's process at its end: keeps the work it did. The most of the last
  few requests, as one page may be quick for some (and written only when it says something
  new: all cores share it)
  """
  def done(nil, _), do: :ok

  def done({_, _, _, _, work}, slot) do
    {:reductions, now} = :erlang.process_info(self(), :reductions)
    was = :atomics.get(work, slot)
    if now > was or now < was - div(was, 4), do: :atomics.put(work, slot, max(now, was - div(was, 8)))
    :ok
  end

  @doc "returns when there's room for a request; `leave/2` with what it returned when that's done"
  def enter(nil), do: nil

  def enter({count, _, limit, _, _} = a) do
    if :atomics.add_get(count, 1, 1) > limit and not room?(a) do
      :atomics.sub(count, 1, 1)
      wait(a)
    end

    :atomics.new(1, signed: false)
  end

  def leave(nil, _), do: :ok
  def leave(_, nil), do: :ok

  def leave({count, line, _, _, _}, ticket) do
    if :atomics.exchange(ticket, 1, 1) == 0 do
      :atomics.sub(count, 1, 1)
      wake(line)
    end

    :ok
  end

  # (few are ready to run: those past the limit are waiting for something)
  defp room?({_, _, _, busy, _}), do: :erlang.statistics(:total_active_tasks) < busy

  defp wait(a) do
    ref = make_ref()
    # (the time, not a counter: all cores would take turns at that)
    key = {:erlang.monotonic_time(), self(), ref}
    :ets.insert(elem(a, 1), {key})
    wait(a, key, ref, System.monotonic_time(:millisecond) + @patience)
  end

  defp wait({count, line, limit, _, _} = a, key, ref, till) do
    # (each looking every 5 ms, 216 in line looked 40,000 times a second)
    look = if :ets.first(line) == key, do: @look, else: @look_behind

    woken =
      receive do
        ^ref -> true
      after
        look -> false
      end

    cond do
      # (a place given back is for the first in line)
      (:atomics.add_get(count, 1, 1) <= limit and (woken or :ets.first(line) == key)) or room?(a) or System.monotonic_time(:millisecond) >= till ->
        # (out of the line already, and not told: it's about to be)
        if not woken and :ets.take(line, key) == [], do: receive(do: (^ref -> :ok))
        # (past the limit, there was room: there may be for the next one too)
        if :atomics.get(count, 1) > limit, do: wake(line)

      true ->
        :atomics.sub(count, 1, 1)
        # (one not woken is in line still, or has been taken out this moment and is about to be told)
        if woken, do: :ets.insert(line, {key})
        wait(a, key, ref, till)
    end
  end

  # the first in line; one woken is out of it until it looks and finds no room
  defp wake(line) do
    case :ets.first(line) do
      :"$end_of_table" -> :ok
      {_, pid, ref} = key -> if(:ets.take(line, key) == [], do: wake(line), else: send(pid, ref))
    end
  end
end
