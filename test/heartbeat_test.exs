defmodule RuBEAM.HeartbeatTest do
  # (the process has a name, the whole VM's)
  use ExUnit.Case, async: false
  alias RuBEAM.Native.Heartbeat

  setup do
    pid = Heartbeat.start()

    # (gone before the next test starts one of the same name)
    on_exit(fn ->
      ref = Process.monitor(pid)
      Process.exit(pid, :kill)
      receive do: ({:DOWN, ^ref, _, _, _} -> :ok)
    end)

    {:ok, l} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(l)

    pair = fn opts ->
      {:ok, client} = :gen_tcp.connect({127, 0, 0, 1}, port, [:binary, active: false] ++ opts)
      {:ok, server} = :gen_tcp.accept(l)
      {client, server}
    end

    {:ok, pid: pid, pair: pair}
  end

  defp ping(client, wait) do
    with {:ok, <<0x81, n>>} <- :gen_tcp.recv(client, 2, wait), {:ok, text} <- :gen_tcp.recv(client, n, wait), do: text
  end

  test "pings each socket every so often, until it's removed or closed", %{pid: pid, pair: pair} do
    {a, sa} = pair.([])
    {b, sb} = pair.([])
    t0 = System.monotonic_time(:millisecond)
    Heartbeat.add(sa, 200)
    Heartbeat.add(sb, 500)
    for _ <- 1..3, do: assert(ping(a, 1000) =~ ~r/\A\{"type":"ping","message":\d{10}\}\z/)
    # (the first is up to a third early)
    assert System.monotonic_time(:millisecond) - t0 in 530..900
    assert ping(b, 1000) =~ "ping"

    Heartbeat.remove(sa)
    # (one may have been on its way)
    ping(a, 50)
    assert ping(a, 500) == {:error, :timeout}

    :gen_tcp.close(sb)
    Process.sleep(700)
    assert Process.alive?(pid)
  end

  test "a client that doesn't read holds nobody up", %{pair: pair} do
    {_stuck, s} = pair.(recbuf: 1024, buffer: 1024)
    :inet.setopts(s, sndbuf: 1024, high_watermark: 1024, low_watermark: 512)
    spawn(fn -> :gen_tcp.send(s, :binary.copy("x", 5_000_000)) end)
    {b, sb} = pair.([])
    Process.sleep(100)
    Heartbeat.add(s, 100)
    Heartbeat.add(sb, 100)
    for _ <- 1..3, do: assert(ping(b, 500) =~ "ping")
  end

  test "nobody to do it: false" do
    Heartbeat.stop(Process.whereis(Heartbeat))
    refute Heartbeat.add(self(), 100)
  end
end
