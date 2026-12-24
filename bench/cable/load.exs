# elixir load.exs PORT CONNECTIONS PID: opens WebSockets to bench/cable/app.rb, all on
# one stream, and prints what the server does with them. The clients share its cores.
[port, n, pid] = Enum.map(System.argv(), &String.to_integer/1)

defmodule Client do
  @id ~s({"channel":"ChatChannel","room":1})
  def start(port, main) do
    {:ok, s} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false, nodelay: true, buffer: 65536], 30_000)
    :ok = :gen_tcp.send(s, "GET /cable?user=u HTTP/1.1\r\nHost: a\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nOrigin: http://ok.test\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Protocol: actioncable-v1-json\r\n\r\n")
    rest = head(s, "")
    say(s, %{command: "subscribe", identifier: @id})
    loop(s, rest, main, 0)
  end

  def say(s, map) do
    d = JSON.encode!(map)
    # (a mask of zeros leaves the bytes as they are)
    len = if byte_size(d) < 126, do: <<1::1, byte_size(d)::7>>, else: <<1::1, 126::7, byte_size(d)::16>>
    :ok = :gen_tcp.send(s, [<<0x81>>, len, <<0::32>>, d])
  end

  defp head(s, acc) do
    case String.split(acc, "\r\n\r\n", parts: 2) do
      ["HTTP/1.1 101" <> _, rest] -> rest
      [_] -> ({:ok, d} = :gen_tcp.recv(s, 0, 60_000); head(s, acc <> d))
    end
  end

  # `left`: round trips still to make
  defp loop(s, buf, main, left) do
    {buf, left} = frames(buf, s, main, left)
    :inet.setopts(s, active: :once)
    receive do
      {:tcp, _, d} -> loop(s, buf <> d, main, left)
      {:trips, k} -> (whisper(s); loop(s, buf, main, k))
      {:tcp_closed, _} -> send(main, :lost)
    end
  end

  defp whisper(s), do: say(s, %{command: "message", identifier: @id, data: ~s({"action":"whisper","text":"hi"})})

  defp frames(<<_, 0::1, l::7, d::binary-size(l), rest::binary>>, s, main, left) when l < 126, do: frames(rest, s, main, heard(d, s, main, left))
  defp frames(<<_, 0::1, 126::7, l::16, d::binary-size(l), rest::binary>>, s, main, left), do: frames(rest, s, main, heard(d, s, main, left))
  defp frames(b, _, _, left), do: {b, left}

  defp heard(d, s, main, left) do
    cond do
      left > 0 and String.contains?(d, "\"only\"") ->
        if left == 1, do: send(main, :trips_done), else: whisper(s)
        left - 1
      String.contains?(d, "\"said\"") -> (send(main, :got); left)
      String.contains?(d, "confirm_subscription") -> (send(main, :on); left)
      true -> left
    end
  end
end

wait = fn wait, what, k -> if k > 0, do: (receive do
  ^what -> wait.(wait, what, k - 1)
  :lost -> (IO.puts("  a connection was lost"); System.halt(1))
after 60_000 -> (IO.puts("  #{k} of #{what} never came"); System.halt(1)) end) end
now = fn -> System.monotonic_time(:microsecond) end
mb = fn -> {o, 0} = System.cmd("ps", ["-Ao", "pid=,ppid=,rss="]); rows = for(l <- String.split(o, "\n", trim: true), do: l |> String.split() |> Enum.map(&String.to_integer/1))
  sum = fn sum, p -> Enum.reduce(rows, 0, fn [i, pp, m], a -> a + if(i == p, do: m, else: 0) + if(pp == p, do: sum.(sum, i), else: 0) end) end
  sum.(sum, pid) / 1024 end
get = fn path -> {:ok, s} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false]); :gen_tcp.send(s, "GET #{path} HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n"); {:ok, _} = :gen_tcp.recv(s, 0, 60_000); :gen_tcp.close(s) end
get.("/")
main = self()
ready = mb.()
# (CRuby loads most of Rails for the first connection, Corundum at boot: what a
# connection takes is counted from when one is open)
one = spawn_link(fn -> Client.start(port, main) end)
wait.(wait, :on, 1)
Process.sleep(1500)
before = mb.()
t0 = now.()
pids = [one | Enum.chunk_every(2..n, 50) |> Enum.flat_map(fn c -> ps = for(_ <- c, do: spawn_link(fn -> Client.start(port, main) end)); wait.(wait, :on, length(c)); ps end)]
IO.puts("  #{n} connections: opened and subscribed #{round(n * 1.0e6 / (now.() - t0))}/s")
Process.sleep(5000)
all = mb.()
IO.puts("  memory: #{round(ready)} MB when ready, #{round(before)} with one connection, #{round(all)} with #{n} (#{Float.round((all - before) * 1024 / (n - 1), 1)} KB each)")
cpu = fn -> {o, 0} = System.cmd("ps", ["-Ao", "pid=,ppid=,time="])
  for l <- String.split(o, "\n", trim: true), [i, pp, t] = String.split(l), i == "#{pid}" or pp == "#{pid}", reduce: 0.0 do
    a -> a + (t |> String.split(":") |> Enum.reduce(0.0, fn x, s -> s * 60 + elem(Float.parse(x), 0) end))
  end end
c0 = cpu.(); Process.sleep(6000)
IO.puts("  idle: #{Float.round((cpu.() - c0) / 6 * 100, 1)}% of a core (a heartbeat every 3 s each)")
one = for _ <- 1..15 do t = now.(); get.("/say?1&hi"); wait.(wait, :got, n); d = now.() - t; Process.sleep(100); d end |> Enum.sort()
IO.puts("  one broadcast reaches all #{n} in #{Float.round(Enum.at(one, 7) / 1000, 1)} ms (median of 15)")
many = max(20, div(200_000, n))
best = for _ <- 1..3 do t = now.(); get.("/say?1&hi&#{many}"); wait.(wait, :got, n * many); n * many * 1.0e6 / (now.() - t) end |> Enum.max()
IO.puts("  #{many} broadcasts in a row: #{round(best)} messages/s delivered")
some = Enum.take(pids, 50); k = 300
best = for _ <- 1..3 do t = now.(); for(p <- some, do: send(p, {:trips, k})); wait.(wait, :trips_done, 50); 50 * k * 1.0e6 / (now.() - t) end |> Enum.max()
IO.puts("  50 clients calling an action and waiting for its answer: #{round(best)}/s")
Process.sleep(4000)
IO.puts("  memory after all that: #{round(mb.())} MB")
System.halt(0)
