defmodule RuBEAM.AdmissionTest do
  # (the environment and how busy the VM is belong to the whole of it)
  use ExUnit.Case, async: false
  alias RuBEAM.Native.Admission

  defp admission(v) do
    System.put_env("RUBEAM_REQUESTS_AT_ONCE", v)
    Admission.new()
  after
    System.delete_env("RUBEAM_REQUESTS_AT_ONCE")
  end

  # (never room for more than the limit, however idle the VM is)
  defp strict(limit), do: put_elem(admission("#{limit}"), 3, 0)

  test "past the limit a request waits until one is done, and each one done lets one in" do
    a = strict(2)
    me = self()
    tickets = [Admission.enter(a), Admission.enter(a), Admission.enter(put_elem(a, 3, 1_000_000))]
    :atomics.sub(elem(a, 0), 1, 1)

    for i <- 1..3 do
      spawn_link(fn ->
        Admission.enter(a)
        send(me, {:in, i})
        receive do: (:stop -> :ok)
      end)

      Process.sleep(8)
    end

    refute_received {:in, _}
    order =
      for t <- tickets do
        Admission.leave(a, t)
        assert_receive {:in, i}, 50
        Process.sleep(12)
        refute_received {:in, _}
        i
      end

    assert Enum.sort(order) == [1, 2, 3]
    assert :ets.info(elem(a, 1), :size) == 0
    assert :atomics.get(elem(a, 0), 1) == 2
  end

  test "nobody waits longer than a tenth of a second" do
    a = strict(1)
    Admission.enter(a)
    {us, _} = :timer.tc(fn -> Admission.enter(a) end)
    assert us in 95_000..400_000
    assert :ets.info(elem(a, 1), :size) == 0
  end

  test "requests past the limit start at once while the cores have room" do
    a = put_elem(admission("1"), 3, 1_000_000)
    {us, _} = :timer.tc(fn -> for _ <- 1..50, do: Admission.enter(a) end)
    assert us < 90_000
  end

  test "one that went away while waiting leaves no place taken" do
    a = strict(1)
    t = Admission.enter(a)
    gone = spawn(fn -> Admission.enter(a) end)
    Process.sleep(12)
    Process.exit(gone, :kill)
    Admission.leave(a, t)
    assert :atomics.get(elem(a, 0), 1) == 0
    {us, _} = :timer.tc(fn -> Admission.enter(a) end)
    assert us < 50_000
  end

  test "many at once, all come and go, and nothing is left" do
    a = strict(4)

    1..400
    |> Enum.map(fn _ ->
      Task.async(fn ->
        t = Admission.enter(a)
        Process.sleep(0)
        Admission.leave(a, t)
        # (its connection's process may do so too, when it has run long)
        Admission.leave(a, t)
      end)
    end)
    |> Task.await_many(30_000)

    assert :atomics.get(elem(a, 0), 1) == 0
    assert :ets.info(elem(a, 1), :size) == 0
  end

  # (in a process of its own, as a request is: its reductions are all it did)
  defp page(a, slot, work) do
    Task.await(Task.async(fn ->
      if work > 0, do: Enum.each(1..work, &:erlang.phash2/1)
      Admission.done(a, slot)
    end))
  end

  test "a page known to be quick doesn't wait, and one that isn't, or isn't known, does" do
    a = strict(1)
    Admission.enter(a)
    page(a, 1, 0)
    page(a, 2, 200_000)

    assert Admission.enter(a, 1) == nil
    assert :atomics.get(elem(a, 0), 1) == 1
    assert Admission.leave(a, nil) == :ok

    for slot <- [2, 3] do
      {us, ticket} = :timer.tc(fn -> Admission.enter(a, slot) end)
      assert us > 90_000
      Admission.leave(a, ticket)
    end
  end

  test "a page that did much once stands in line for a while" do
    a = strict(1)
    Admission.enter(a)
    page(a, 1, 200_000)
    page(a, 1, 0)
    refute Admission.enter(a, 1) == nil
    for _ <- 1..60, do: page(a, 1, 0)
    assert Admission.enter(a, 1) == nil
  end

  test "RUBEAM_REQUESTS_AT_ONCE: 0 is no limit, and what isn't a number is refused" do
    assert admission("0") == nil
    assert Admission.enter(nil) == nil
    assert Admission.leave(nil, nil) == :ok
    assert elem(admission("7"), 2) == 7
    assert_raise RuBEAM.RubyError, ~r/RUBEAM_REQUESTS_AT_ONCE/, fn -> admission("many") end
  end
end
