defmodule RuBEAM.Native.Tcp do
  @moduledoc """
  TCP connections for shims/socket.rb, on `:gen_tcp`.

  The VM closes a socket when the process that opened it ends, and each request
  is a process of its own: a pooled connection would last one request. So a
  socket belongs to a small process that does nothing but own it, and any
  process may read and write.

  What was read and not asked for yet is the connection's, not its reader's: it's
  in an ETS table of the owner's, `{:buffer, binary}`, next to `{:socket, socket}`: gen_tcp's,
  ssl's once TLS is spoken on it (RuBEAM.Native.Tls), or :handshake meanwhile. The handle the shim
  keeps is `{:tcp, owner, table}`; the table is gone once it's closed. An SSLSocket's is
  `{:tls, owner, table, id}`: nothing goes through that one but what its own handshake encrypts.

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

  def accept(h, timeout) do
    socket = usable(h)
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
  def read_some(h, max, timeout), do: alone(h, timeout, fn -> some(h, max, timeout) end, fn -> {:sym, "wait_readable"} end)

  defp some(h, max, timeout) do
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
  def read(h, max, timeout), do: alone(h, timeout, fn -> whole(h, max, timeout) end, &late!/0)

  defp whole(h, nil, timeout), do: read_all(h, buffer(h), timeout)

  defp whole(h, max, timeout) do
    data = read_until(h, buffer(h), &(byte_size(&1) >= max), timeout)
    if data == "" and max > 0, do: nil, else: split(h, data, max)
  end

  # a line with its separator, or nil at the end
  def gets(h, separator, limit, timeout),
    do: alone(h, timeout, fn -> gets(h, buffer(h), 0, separator, limit, timeout) end, &late!/0)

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
    # (its handshake over, one way or the other: connect_nonblock says which)
    if socket(h) == :handshake,
      do: RuBEAM.Native.Tls.over(h, timeout),
      else: alone(h, timeout, fn -> comes?(h, timeout) end, fn -> false end)
  end

  defp comes?(h, timeout) do
    cond do
      buffer(h) != "" ->
        true

      true ->
        case receive_more(h, ms(timeout)) do
          {:ok, data} -> keep(h, data)
          :eof -> true
          :timeout -> (Deadline.check!(); false)
        end
    end
  end

  # (put back in front of what's to be read)
  def unread(h, data), do: (keep(h, data <> buffer(h)); nil)

  def write(h, data) do
    socket = usable(h)

    case if(tls?(socket), do: :ssl.send(socket, data), else: :gen_tcp.send(socket, data)) do
      :ok -> byte_size(data)
      {:error, :econnreset} -> RubyError.raise!("Errno::ECONNRESET", "Connection reset by peer")
      {:error, reason} when reason in [:closed, :epipe, :enotconn] -> if closed(h), do: closed!(), else: RubyError.raise!("Errno::EPIPE", "Broken pipe")
      {:error, {:tls_alert, _} = alert} -> RuBEAM.Native.Tls.raise!("SSL_write", alert)
      {:error, reason} -> RubyError.raise!("IOError", "write: #{reason}")
    end
  end

  def shutdown(h, {:sym, how}) do
    socket = usable(h)
    how = %{"read" => :read, "write" => :write, "both" => :read_write}[how]
    if tls?(socket), do: :ssl.shutdown(socket, how), else: :gen_tcp.shutdown(socket, how)
    nil
  end

  def close(h) do
    if not closed(h) do
      owner = elem(h, 1)
      ref = Process.monitor(owner)
      send(owner, {:close, ref, self()})
      closing(h, owner, ref, 0)
    end
  end

  # (in a handshake it hears nothing until that's over: one that another thread started just now, too)
  defp closing(h, owner, ref, wait) do
    receive do
      {:closed, ^ref} -> (Process.demonitor(ref, [:flush]); nil)
      {:DOWN, ^ref, _, _, _} -> nil
    after
      wait ->
        if handshake?(h), do: Process.exit(owner, :kill)
        closing(h, owner, ref, 100)
    end
  end

  defp handshake?(h) do
    :ets.lookup_element(elem(h, 2), :socket, 2, nil) == :handshake
  rescue
    ArgumentError -> false
  end

  def timeout(h), do: if(not closed(h), do: :ets.lookup_element(elem(h, 2), :timeout, 2, nil))
  def set_timeout(h, seconds), do: if(closed(h), do: closed!(), else: (:ets.insert(elem(h, 2), {:timeout, seconds}); seconds))

  def closed(h), do: :ets.info(elem(h, 2), :id) == :undefined

  def option(h, {:sym, name}, on) do
    socket = usable({:tcp, elem(h, 1), elem(h, 2)})
    options = [{String.to_existing_atom(name), on}]
    if tls?(socket), do: :ssl.setopts(socket, options), else: :inet.setopts(socket, options)
    nil
  end

  # ["AF_INET", port, address]
  def name(h, {:sym, which}) do
    socket = usable(h)
    from = if(tls?(socket), do: :ssl, else: :inet)

    case if(which == "peer", do: from.peername(socket), else: from.sockname(socket)) do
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
            :ets.insert(table, [{:buffer, ""}, {:socket, socket}])
            send(me, {ref, {:tcp, self(), table}})
            owner(table, socket)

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

  defp owner(table, socket) do
    receive do
      {:close, ref, from} ->
        if tls?(socket) do
          # (it tells the other side, and waits for its answer: nobody else has to)
          :ets.delete(table)
          send(from, {:closed, ref})
          :ssl.close(socket)
        else
          :gen_tcp.close(socket)
        end

      # (as ssl wants it from the socket's owner: RuBEAM.Native.Tls)
      {:handshake, shake} ->
        # (an error in here would be logged with ssl's options: the key is among them)
        case (try do shake.(socket) catch _, _ -> {:error, :failed} end) do
          {:ok, tls} ->
            :ets.insert(table, {:socket, tls})
            owner(table, tls)

          {:error, reason} ->
            :ets.insert(table, [{:failed, reason}, {:socket, socket}])
            owner(table, socket)
        end

      # (heard once the handshake is over)
      {:over?, ref} ->
        send(ref, {ref, :over})
        owner(table, socket)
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

  def buffer(h) do
    started!(h)
    element(elem(h, 2), :buffer)
  end

  @doc "How much of what came is still here"
  def pending(h), do: if(tls?(socket(h)), do: byte_size(buffer(h)), else: 0)

  def socket(h), do: element(elem(h, 2), :socket)

  defp started!({:tls, _, table, id}) do
    if :ets.lookup_element(table, :claimed, 2, nil) != id or not tls?(element(table, :socket)),
      do: RubyError.raise!("OpenSSL::SSL::SSLError", "SSL session is not started yet")
  rescue
    ArgumentError -> closed!()
  end

  defp started!(_), do: nil

  # One reader at a time, of TLS: of two processes in ssl's recv, one is never answered
  defp alone(h, timeout, read, late) do
    if tls?(socket(h)) do
      key = {__MODULE__, elem(h, 2)}

      if RuBEAM.Native.Lock.acquire(key, ms(timeout)) do
        try do
          read.()
        after
          RuBEAM.Native.Lock.release(key)
        end
      else
        Deadline.check!()
        late.()
      end
    else
      read.()
    end
  end

  defp late!, do: RubyError.raise!("IO::TimeoutError", "Blocking operation timed out!")
  # (one that can be used now)
  defp usable(h) do
    with socket when socket != :handshake <- socket(h) do
      started!(h)
      socket
    else
      _ -> RubyError.raise!("IOError", "the TLS handshake on this socket isn't over yet")
    end
  end

  def tls?(socket), do: is_tuple(socket) and elem(socket, 0) == :sslsocket

  defp element(table, key) do
    :ets.lookup_element(table, key, 2)
  rescue
    ArgumentError -> closed!()
  end

  defp keep(h, data), do: :ets.insert(elem(h, 2), {:buffer, data})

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

  defp receive_more(h, timeout) do
    socket = usable(h)

    case if(tls?(socket), do: :ssl.recv(socket, 0, timeout), else: :gen_tcp.recv(socket, 0, timeout)) do
      {:ok, data} -> {:ok, data}
      {:error, :timeout} -> :timeout
      {:error, :econnreset} -> RubyError.raise!("Errno::ECONNRESET", "Connection reset by peer")
      {:error, {:tls_alert, _} = alert} -> RuBEAM.Native.Tls.raise!("SSL_read", alert)
      {:error, _} -> if closed(h), do: closed!(), else: :eof
    end
  end

  defp closed!, do: RubyError.raise!("IOError", "closed stream")

  def ms(nil), do: Deadline.clip(:infinity)
  def ms(seconds), do: Deadline.clip(max(round(seconds * 1000), 0))

  defp deadline(nil), do: nil
  defp deadline(seconds), do: System.monotonic_time(:millisecond) + ms(seconds)

  defp left(nil), do: Deadline.clip(:infinity)
  defp left(until), do: Deadline.clip(max(until - System.monotonic_time(:millisecond), 0))
end
