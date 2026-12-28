defmodule RuBEAM.Native.Tcp do
  @moduledoc """
  TCP connections for shims/socket.rb, on `:gen_tcp`.

  The VM closes a socket when the process that opened it ends, and each request
  is a process of its own: a pooled connection would last one request. So a
  socket belongs to a small process that does nothing but own it, and any
  process may read and write.

  What was read and not asked for yet is the connection's, not its reader's: it's
  in an ETS table of the owner's, `{:buffer, binary}`. The handle the shim keeps is
  `{:tcp, owner, table, socket}`; the table is gone once it's closed.

  A connection Ruby drops without closing stays open until the program ends or
  is told to close it: nothing here notices what Ruby would collect.
  """
  alias RuBEAM.Native.Deadline
  alias RuBEAM.RubyError

  @options [:binary, active: false, packet: :raw, exit_on_close: false, show_econnreset: true]

  # -> a handle, or the error's name ({:sym, "econnrefused"}). Seconds, or nil: no limit
  def connect(host, port, local_host, local_port, timeout) do
    until = deadline(timeout)

    case targets(host) do
      [] ->
        {:sym, "nxdomain"}

      targets ->
        Enum.reduce_while(targets, nil, fn {family, address}, _ ->
          local = if(local_host, do: [ip: local_address(local_host, family)], else: []) ++ if(local_port, do: [port: local_port], else: [])

          limit = left(until)

          case own(fn -> :gen_tcp.connect(address, port, [family | local] ++ @options, limit) end) do
            {:sym, "timeout"} = e -> (Deadline.check!(); {:halt, e})
            {:sym, _} = e -> {:cont, e}
            handle -> {:halt, handle}
          end
        end)
    end
  end

  def connect_unix(path), do: own(fn -> :gen_tcp.connect({:local, path}, 0, @options, :infinity) end)

  def listen(host, port, backlog) do
    case targets(if host in [nil, ""], do: "0.0.0.0", else: host) do
      [] -> {:sym, "nxdomain"}
      [{family, address} | _] -> own(fn -> :gen_tcp.listen(port, [family, ip: address, reuseaddr: true, backlog: backlog] ++ @options) end)
    end
  end

  def accept({:tcp, _, _, socket} = h, timeout) do
    # (`own` runs it in another process, which has no deadlines)
    limit = ms(timeout)

    case own(fn -> :gen_tcp.accept(socket, limit) end) do
      {:sym, "timeout"} -> (Deadline.check!(); nil)
      {:sym, _} = e -> if closed(h), do: closed!(), else: e
      handle -> handle
    end
  end

  # What's there, up to `max` bytes: nil at the end, :wait_readable when nothing
  # came within the time
  def read_some(h, max, timeout) do
    case buffer(h) do
      "" ->
        case receive_more(h, ms(timeout)) do
          {:ok, data} -> split(h, data, max)
          :eof -> nil
          :timeout -> (Deadline.check!(); {:sym, "wait_readable"})
        end

      data ->
        split(h, data, max)
    end
  end

  # `max` bytes, or what there is before the end ("" and none left: nil)
  # (timeout, of each wait for data: IO#timeout, in seconds or nil)
  def read(h, nil, timeout), do: read_all(h, buffer(h), timeout)

  def read(h, max, timeout) do
    data = read_until(h, buffer(h), &(byte_size(&1) >= max), timeout)
    if data == "" and max > 0, do: nil, else: split(h, data, max)
  end

  # a line with its separator, or nil at the end
  def gets(h, separator, limit, timeout), do: gets(h, buffer(h), 0, separator, limit, timeout)

  defp gets(h, data, from, separator, limit, timeout) do
    case :binary.match(data, separator, scope: {from, byte_size(data) - from}) do
      {at, n} when limit == nil or at + n <= limit ->
        split(h, data, at + n)

      _ when limit != nil and byte_size(data) >= limit ->
        split(h, data, limit)

      _ ->
        case receive_or_raise(h, data, timeout) do
          # (the separator may have come in two parts)
          {:ok, more} -> gets(h, data <> more, max(byte_size(data) - byte_size(separator) + 1, 0), separator, limit, timeout)
          _ when data == "" -> nil
          _ -> split(h, data, byte_size(data))
        end
    end
  end

  def readable(h, timeout) do
    buffer(h) != "" or
      case receive_more(h, ms(timeout)) do
        {:ok, data} -> keep(h, data)
        :eof -> true
        :timeout -> (Deadline.check!(); false)
      end
  end

  # (put back in front of what's to be read)
  def unread(h, data), do: (keep(h, data <> buffer(h)); nil)

  def write({:tcp, _, _, socket} = h, data) do
    buffer(h)

    case :gen_tcp.send(socket, data) do
      :ok -> byte_size(data)
      {:error, :econnreset} -> RubyError.raise!("Errno::ECONNRESET", "Connection reset by peer")
      {:error, reason} when reason in [:closed, :epipe, :enotconn] -> if closed(h), do: closed!(), else: RubyError.raise!("Errno::EPIPE", "Broken pipe")
      {:error, reason} -> RubyError.raise!("IOError", "write: #{reason}")
    end
  end

  def shutdown({:tcp, _, _, socket} = h, {:sym, how}) do
    buffer(h)
    :gen_tcp.shutdown(socket, %{"read" => :read, "write" => :write, "both" => :read_write}[how])
    nil
  end

  def close({:tcp, owner, _, _}) do
    ref = Process.monitor(owner)
    send(owner, :close)
    receive do: ({:DOWN, ^ref, _, _, _} -> nil)
  end

  def closed({:tcp, _, table, _}), do: :ets.info(table, :id) == :undefined

  def option({:tcp, _, _, socket}, {:sym, name}, on), do: (:inet.setopts(socket, [{String.to_existing_atom(name), on}]); nil)

  # ["AF_INET", port, address]
  def name({:tcp, _, _, socket} = h, {:sym, which}) do
    buffer(h)

    case if(which == "peer", do: :inet.peername(socket), else: :inet.sockname(socket)) do
      {:ok, {:local, path}} -> ["AF_UNIX", path]
      {:ok, {ip, port}} -> [if(tuple_size(ip) == 4, do: "AF_INET", else: "AF_INET6"), port, List.to_string(:inet.ntoa(ip))]
      {:error, _} -> RubyError.raise!("Errno::ENOTCONN", "Socket is not connected - getpeername(2)")
    end
  end

  # the process that owns what `open` opens
  defp own(open) do
    me = self()
    ref = make_ref()

    {pid, mon} =
      spawn_monitor(fn ->
        case open.() do
          {:ok, socket} ->
            table = :ets.new(__MODULE__, [:public])
            :ets.insert(table, {:buffer, ""})
            send(me, {ref, {:tcp, self(), table, socket}})
            receive do: (:close -> :gen_tcp.close(socket))

          {:error, reason} ->
            send(me, {ref, {:sym, Atom.to_string(reason)}})
        end
      end)

    receive do
      {^ref, handle} ->
        Process.demonitor(mon, [:flush])
        handle

      {:DOWN, ^mon, _, ^pid, reason} ->
        RubyError.raise!("IOError", "socket: #{inspect(reason)}")
    end
  end

  defp targets(host) do
    h = String.to_charlist(host)
    # (IPv4 first: a host whose IPv6 addresses lead nowhere would cost their time)
    for family <- [:inet, :inet6], {:ok, addresses} <- [:inet.getaddrs(h, family)], a <- Enum.uniq(addresses), not mapped?(a), do: {family, a}
  end

  # (an IPv4 address asked for as IPv6)
  defp mapped?({0, 0, 0, 0, 0, 0xFFFF, _, _}), do: true
  defp mapped?(_), do: false

  defp local_address(host, family) do
    case :inet.getaddr(String.to_charlist(host), family) do
      {:ok, ip} -> ip
      _ -> RubyError.raise!("Errno::EADDRNOTAVAIL", "Can't assign requested address - bind(2) for #{inspect(host)}")
    end
  end

  defp buffer({:tcp, _, table, _}) do
    :ets.lookup_element(table, :buffer, 2)
  rescue
    ArgumentError -> closed!()
  end

  defp keep({:tcp, _, table, _}, data), do: :ets.insert(table, {:buffer, data})

  defp split(h, data, max) when byte_size(data) <= max do
    keep(h, "")
    data
  end

  defp split(h, data, max) do
    <<head::binary-size(^max), rest::binary>> = data
    # (copies: a few bytes left mustn't hold on to all that came with them)
    keep(h, :binary.copy(rest))
    head
  end

  defp read_all(h, data, timeout), do: (data = read_until(h, data, fn _ -> false end, timeout); split(h, data, byte_size(data)))

  defp read_until(h, data, enough?, timeout) do
    if enough?.(data) do
      data
    else
      case receive_or_raise(h, data, timeout) do
        {:ok, more} -> read_until(h, data <> more, enough?, timeout)
        _ -> data
      end
    end
  end

  defp receive_or_raise(h, data, timeout) do
    with :timeout <- receive_more(h, ms(timeout)) do
      # (what came stays to be read)
      keep(h, data)
      Deadline.check!()
      RubyError.raise!("IO::TimeoutError", "Blocking operation timed out!")
    end
  end

  defp receive_more({:tcp, _, _, socket} = h, timeout) do
    case :gen_tcp.recv(socket, 0, timeout) do
      {:ok, data} -> {:ok, data}
      {:error, :timeout} -> :timeout
      {:error, :econnreset} -> RubyError.raise!("Errno::ECONNRESET", "Connection reset by peer")
      {:error, _} -> if closed(h), do: closed!(), else: :eof
    end
  end

  defp closed!, do: RubyError.raise!("IOError", "closed stream")

  defp ms(nil), do: Deadline.clip(:infinity)
  defp ms(seconds), do: Deadline.clip(max(round(seconds * 1000), 0))

  defp deadline(nil), do: nil
  defp deadline(seconds), do: System.monotonic_time(:millisecond) + ms(seconds)

  defp left(nil), do: Deadline.clip(:infinity)
  defp left(until), do: Deadline.clip(max(until - System.monotonic_time(:millisecond), 0))
end
