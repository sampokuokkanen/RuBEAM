defmodule RuBEAM.PoolTest do
  # RuBEAM.Native.Pool without adapters: a checkout that has none to give answers [nil],
  # and nil given back is the place alone
  use ExUnit.Case, async: true
  alias RuBEAM.Native.Pool

  defp key, do: ["test pool", System.unique_integer()]

  # a process that takes a connection and says so, and holds it until told
  defp holder(key, size, before \\ fn -> nil end) do
    me = self()

    pid =
      spawn(fn ->
        before.()
        send(me, {self(), Pool.checkout(key, size, 5000)})
        receive(do: (:give -> (Pool.checkin(key, nil); send(me, {self(), :given}))))
      end)

    assert_receive {^pid, [nil]}, 6000
    pid
  end

  defp out(key), do: :atomics.get(elem(:persistent_term.get({Pool, :pool, key}), 0), 1)

  test "no more are out than the pool's size, and all of them come back" do
    key = key()
    most = :atomics.new(2, [])

    1..60
    |> Enum.map(fn _ ->
      Task.async(fn ->
        for _ <- 1..50 do
          assert [nil] = Pool.checkout(key, 3, 5000)
          now = :atomics.add_get(most, 1, 1)
          if now > :atomics.get(most, 2), do: :atomics.put(most, 2, now)
          if :rand.uniform(5) == 1, do: :erlang.yield()
          :atomics.sub(most, 1, 1)
          Pool.checkin(key, nil)
        end
      end)
    end)
    |> Task.await_many(20_000)

    assert :atomics.get(most, 2) <= 3
    assert out(key) == 0
    assert Pool.stat(key) == [3, 0, 0]
  end

  test "a caller waits its time and no longer, and gets what is given back" do
    key = key()
    pid = holder(key, 1)
    assert Pool.checkout(key, 1, 80) == nil
    assert Pool.stat(key) == [0, 0, 0]
    Process.send_after(pid, :give, 30)
    assert Pool.checkout(key, 1, 2000) == [nil]
    Pool.checkin(key, nil)
  end

  test "those who wait are served in order" do
    key = key()
    pid = holder(key, 1)
    me = self()

    for i <- 1..5 do
      spawn(fn -> (Pool.checkout(key, 1, 5000); send(me, {:served, i}); Pool.checkin(key, nil)) end)
      Process.sleep(10)
    end

    send(pid, :give)
    assert for(_ <- 1..5, do: receive(do: ({:served, i} -> i))) == [1, 2, 3, 4, 5]
  end

  test "the place of a process that was killed is free at once" do
    key = key()
    pid = holder(key, 1)
    Process.exit(pid, :kill)
    t = System.monotonic_time(:millisecond)
    assert Pool.checkout(key, 1, 2000) == [nil]
    assert System.monotonic_time(:millisecond) - t < 45
    Pool.checkin(key, nil)
  end

  test "a place isn't given to one that was killed while it waited" do
    key = key()
    pid = holder(key, 1)
    me = self()
    dead = spawn(fn -> Pool.checkout(key, 1, 5000) end)
    Process.sleep(20)
    spawn(fn -> (r = Pool.checkout(key, 1, 5000); send(me, {:next, r}); Pool.checkin(key, nil)) end)
    Process.sleep(20)
    Process.exit(dead, :kill)
    Process.sleep(5)
    send(pid, :give)
    assert_receive {:next, [nil]}, 45
    Process.sleep(20)
    assert out(key) == 0
  end

  test "however many are killed, at any moment, no place is lost" do
    key = key()
    user = fn watched? ->
      if watched?, do: Pool.keep_here(true)

      for _ <- 1..100_000 do
        if Pool.checkout(key, 4, 10_000) do
          if :rand.uniform(4) == 1, do: :erlang.yield()
          Pool.checkin(key, nil)
        end
      end
    end

    for round <- 1..150 do
      pids = for i <- 1..12, do: spawn(fn -> user.(rem(i, 2) == 0) end)
      Process.sleep(rem(round, 4))
      for {pid, i} <- Enum.with_index(pids, 1) do
        ref = Process.monitor(pid)
        Process.exit(pid, :kill)
        # (as the server does for a request's process)
        receive do: ({:DOWN, ^ref, _, _, _} -> if(rem(i + 1, 2) == 0 or i > 6, do: Pool.died(pid)))
      end
    end

    # all four can be had at the same time, by one that waits if need be (`recount`)
    pids = for _ <- 1..4, do: holder(key, 4)
    assert out(key) == 4
    for pid <- pids, do: (send(pid, :give); assert_receive({^pid, :given}, 1000))
    assert out(key) == 0
  end

  test "a request's process is told of by the server; if nobody does, by those who wait" do
    key = key()
    pid = holder(key, 1, fn -> Pool.keep_here(true) end)
    Process.exit(pid, :kill)
    Process.sleep(20)
    assert out(key) == 1
    Pool.died(pid)
    assert out(key) == 0

    pid = holder(key, 1, fn -> Pool.keep_here(true) end)
    Process.exit(pid, :kill)
    assert Pool.checkout(key, 1, 2000) == [nil]
    Pool.checkin(key, nil)
    assert out(key) == 0
  end

  test "a place counted that nobody holds is found by those who wait" do
    key = key()
    [nil] = Pool.checkout(key, 1, 100)
    Pool.checkin(key, nil)
    :atomics.add(elem(:persistent_term.get({Pool, :pool, key}), 0), 1, 1)
    assert Pool.checkout(key, 1, 3000) == [nil]
    assert out(key) == 1
    Pool.checkin(key, nil)
    assert out(key) == 0
  end

  test "what comes back to a pool that was stopped doesn't count in the next" do
    key = key()
    pid = holder(key, 2)
    Pool.stop(key)
    assert Pool.stat(key) == [0, 0, 0]
    [nil] = Pool.checkout(key, 2, 100)
    send(pid, :give)
    assert_receive {^pid, :given}
    assert out(key) == 1
    Pool.checkin(key, nil)
    assert out(key) == 0
  end
end
