defmodule Corundum.LockTest do
  # (not async: one test stops the server the others use)
  use ExUnit.Case, async: false
  alias Corundum.Native.Lock

  # a process that holds `key` until told to let go, or killed
  defp holder(key) do
    me = self()
    pid = spawn(fn -> Lock.acquire(key); send(me, :held); receive do: (:go -> Lock.release(key)); send(me, :gone); Process.sleep(:infinity) end)
    assert_receive :held
    pid
  end

  test "a free lock is taken at once, again by its holder, and is free after as many releases" do
    key = make_ref()
    assert Lock.acquire(key, 0)
    assert Lock.acquire(key, 0)
    Lock.release(key)
    refute Task.await(Task.async(fn -> Lock.acquire(key, 0) end))
    Lock.release(key)
    assert Task.await(Task.async(fn -> Lock.acquire(key, 0) end))
  end

  test "one waits for the holder, or for as long as it may" do
    key = make_ref()
    pid = holder(key)
    refute Lock.acquire(key, 20)
    waiter = Task.async(fn -> Lock.acquire(key, 5000) end)
    Process.sleep(20)
    send(pid, :go)
    assert Task.await(waiter)
  end

  test "a holder that dies lets go: before anyone waits, and while one does" do
    key = make_ref()
    pid = holder(key)
    Process.exit(pid, :kill)
    Process.sleep(10)
    assert Task.await(Task.async(fn -> Lock.acquire(key, 0) end))

    key = make_ref()
    pid = holder(key)
    waiter = Task.async(fn -> Lock.acquire(key, 5000) end)
    Process.sleep(20)
    Process.exit(pid, :kill)
    assert Task.await(waiter)
  end

  test "one at a time, whoever comes" do
    key = make_ref()
    counter = :counters.new(2, [])

    1..60
    |> Enum.map(fn _ ->
      Task.async(fn ->
        for _ <- 1..300 do
          Lock.with_lock(key, fn ->
            :counters.add(counter, 1, 1)
            if :counters.get(counter, 1) != 1, do: :counters.add(counter, 2, 1)
            if :rand.uniform(20) == 1, do: :erlang.yield()
            :counters.sub(counter, 1, 1)
          end)
        end
      end)
    end)
    |> Task.await_many(30_000)

    assert :counters.get(counter, 2) == 0
    assert Lock.acquire(key, 0)
  end

  test "the first lock of all, wanted by many at once" do
    for _ <- 1..50 do
      if pid = Process.whereis(Lock), do: GenServer.stop(pid)
      key = make_ref()
      assert 1..30 |> Enum.map(fn _ -> Task.async(fn -> Lock.with_lock(key, fn -> :got end) end) end) |> Task.await_many() |> Enum.uniq() == [:got]
    end
  end
end
