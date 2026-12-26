defmodule RuBEAM.Native.Server do
  require RuBEAM.PD, as: PD
  @moduledoc """
  The server behind `require "rubeam/server"` (shims/rubeam/server.rb):
  Bandit, which Phoenix uses too, with the Ruby app as its Plug. A process per
  connection, and one per request (see respond_apart). Ruby values are immutable,
  so they share nothing: each request runs the app on its own copy of it.

  The Ruby side is a handler proc: it gets a request hash (method, path,
  query, headers, body, ...), builds the Rack env, calls the app and returns
  `[status, [[name, value], ...], body]` with the body already joined.
  """

  @behaviour Plug
  alias RuBEAM.{Interpreter, RubyError}
  alias RuBEAM.Native.Cable

  @max_body 64 * 1024 * 1024

  @doc """
  Serve until stopped; with `max_requests`, stop after that many responses
  (used by tests). Returns nil.
  """
  def serve(host, port, handler, opts \\ {:hash, []}) do
    opts = Map.new(elem(RuBEAM.Values.hn(opts), 1), fn {{:sym, k}, v} -> {k, v}; {k, v} -> {k, v} end)
    {:ok, _} = Application.ensure_all_started(:bandit)
    RuBEAM.Native.SharedMap.share(handler)

    bandit = [
      # (only a server that counts its requests hears of each one)
      plug: {__MODULE__, {if(opts["max_requests"], do: self()), handler, {request_heap(), heap_sizes()}}},
      ip: parse_ip(host),
      port: port,
      startup_log: false,
      # (Rack::Deflater's to do, as under Puma)
      http_options: [compress: false],
      # (a connection quiet for this long gives back the memory it isn't using. An
      # idle WebSocket's process is 14 KB so, and up to 90 between an event and
      # then: at 1000 ms that was a third of the time)
      thousand_island_options: [transport_options: [backlog: 1024], genserver_options: [hibernate_after: 100]]
    ]

    # (the app has booted: its program and what the boot eval'd are in the
    # cache once written; CLI.compile_apart)
    if System.get_env("RUBEAM_PREPARE") not in [nil, ""] do
      if main = :persistent_term.get(:rubeam_cached_main, nil), do: RuBEAM.Cache.store_evals(main)
      System.halt(0)
    end

    cable = Cable.start()

    server =
      case start(bandit) do
        {:ok, pid} -> pid
        {:error, why} -> RubyError.raise!("Errno::EADDRINUSE", "#{listen_error(why)} - bind(2) for #{host}:#{port}")
      end

    {:ok, {_, actual}} = ThousandIsland.listener_info(server)
    if opts["quiet"] != true, do: IO.puts(:stderr, "RuBEAM listening on http://#{host}:#{actual}")

    RuBEAM.Timing.memory("serving")
    # the app has booted: core classes close (Runtime.boot_done)
    RuBEAM.Runtime.boot_done()
    # (now: a server is mostly stopped by a signal, which nothing runs after)
    if main = :persistent_term.get(:rubeam_cached_main, nil), do: (RuBEAM.Cache.store_evals(main); RuBEAM.Cache.store_served(main))

    # (what the boot left that it no longer needs: the main process only waits
    # from here on, and would keep it)
    :erlang.garbage_collect()
    RuBEAM.Timing.memory("waiting")
    wait(opts["max_requests"], 0)

    Supervisor.stop(server)
    Cable.stop(cable)
    RuBEAM.Runtime.boot_undone()
    nil
  end

  # (linked, it would take this process down with it when the port is taken)
  defp start(opts) do
    was = Process.flag(:trap_exit, true)

    try do
      Bandit.start_link(opts)
    after
      Process.flag(:trap_exit, was)
    end
  end

  defp listen_error(why) do
    case why do
      {:shutdown, {:failed_to_start_child, :listener, e}} -> :inet.format_error(e)
      other -> inspect(other)
    end
  end

  @doc "Thread.current[k] (thread locals are the process's)"
  def pget(k), do: PD.get({:rubeam_tl, k})
  def pput(k, v), do: (PD.put({:rubeam_tl, k}, v); v)
  def pkey?(k), do: PD.get({:rubeam_tl, k}, :__none) != :__none

  @doc "Socket.gethostname"
  def hostname, do: (({:ok, h} = :inet.gethostname()); List.to_string(h))

  @doc """
  The addresses the system's resolver (/etc/hosts, then DNS) has for a host, as
  strings; an address is its own, and [] is none. Resolv and IPSocket.
  """
  def addresses(host) when is_binary(host) do
    h = String.to_charlist(host)

    case {:inet.parse_strict_address(h), :inet.parse_address(h)} do
      {{:ok, _}, _} -> [host]
      # (`127.1`, `2130706433`: C's short forms, which Resolv finds no address for)
      {_, {:ok, _}} -> []
      _ -> for family <- [:inet, :inet6], {:ok, ips} <- [:inet.getaddrs(h, family)], ip <- Enum.uniq(ips), not mapped?(ip), do: List.to_string(:inet.ntoa(ip))
    end
  rescue
    # (not a host name at all)
    ArgumentError -> []
  end

  # an IPv4 address in IPv6's clothes, which some systems answer when there's no other
  defp mapped?({0, 0, 0, 0, 0, 0xFFFF, _, _}), do: true
  defp mapped?(_), do: false

  @doc "Concurrent.processor_count"
  def schedulers, do: System.schedulers_online()

  defp wait(max, n) when max != nil and n >= max, do: :ok

  defp wait(max, n) do
    receive do
      :served -> wait(max, n + 1)
      :stop -> :ok
    end
  end

  defp parse_ip(host) when host in [nil, "0.0.0.0", ""], do: {0, 0, 0, 0}
  defp parse_ip("localhost"), do: {127, 0, 0, 1}

  defp parse_ip(host) do
    case :inet.parse_address(String.to_charlist(host)) do
      {:ok, ip} -> ip
      _ -> RubyError.raise!("ArgumentError", "bad host #{host}")
    end
  end

  # ---------------------------------------------------------------------------
  # one request, as a Plug

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, {server, handler, heap}) do
    conn =
      case read_body(conn) do
        {:ok, body, conn} ->
          if Bandit.Headers.header_contains_token?(conn.req_headers, "upgrade", "websocket"),
            do: maybe_websocket(conn, handler, body),
            else: answer(conn, respond_apart(handler, request(conn, body), heap))

        {:too_large, conn} ->
          Plug.Conn.send_resp(conn, 413, "")
      end

    if server, do: send(server, :served)
    conn
  end

  defp answer(conn, {status, headers, out}),
    do: Plug.Conn.send_resp(%{conn | resp_headers: for([k, v] <- headers, do: {String.downcase(k), v})}, status, out)

  # In this process, the connection's: what the app makes for the WebSocket has
  # to be where its messages arrive (RuBEAM.Native.Cable)
  defp maybe_websocket(conn, handler, body) do
    Cable.upgrading()
    resp = respond(handler, request(conn, body))

    case Cable.accepted() do
      {:ok, protocol} ->
        # (Action Cable's clients say nothing while nothing happens: no timeout.
        # The size is the websocket-driver gem's)
        %{conn | resp_headers: if(protocol, do: [{"sec-websocket-protocol", protocol}], else: [])}
        |> Plug.Conn.upgrade_adapter(:websocket, {Cable, nil, timeout: :infinity, max_frame_size: 0x3FFFFFF, compress: false, fullsweep_after: 10})

      :no ->
        answer(conn, resp)
    end
  end

  # (a length that's too large is refused before any of it is read)
  defp read_body(conn) do
    case Plug.Conn.get_req_header(conn, "content-length") do
      [n] -> if String.to_integer(n) > @max_body, do: {:too_large, conn}, else: read_body(conn, [], 0)
      _ -> read_body(conn, [], 0)
    end
  end

  defp read_body(conn, acc, size) do
    {more, part, conn} = Plug.Conn.read_body(conn, length: 8_000_000)
    size = size + byte_size(part)

    cond do
      size > @max_body -> {:too_large, conn}
      more == :more -> read_body(conn, [acc | part], size)
      true -> {:ok, IO.iodata_to_binary([acc | part]), conn}
    end
  end

  defp request(conn, body) do
    %{
      method: conn.method,
      path: conn.request_path,
      query: conn.query_string,
      version: Atom.to_string(Plug.Conn.get_http_protocol(conn)),
      headers: conn.req_headers,
      body: body,
      peer: conn.remote_ip |> :inet.ntoa() |> to_string()
    }
  end

  # The heap a request's process starts with, in words. A /posts request grows
  # its heap to about 1 MB from 20,000 words, and each request running holds its
  # own: 256 at once peaked at 413-425 MB, and at 312-323 from 50,000, for as many
  # requests/s (docs/performance.md). From 2,000 it collects more as it goes.
  # RUBEAM_REQUEST_HEAP chooses, for an app short of memory.
  @request_heap 50_000

  # A request that outgrows its heap collects and copies what it holds, once
  # or several times; one that fits never collects. What a request used is
  # kept by the shape of its path (numbers taken out: /posts/3 and /posts/4 are
  # one), and the next request there starts with that much, if that's more
  # than twice the default: a page building 2 MB of lists answered 10-17% more
  # requests/s with a heap it fit in. Slots
  # are a fixed array, so paths a client makes up can't grow it (two shapes
  # may share one: each then starts with the other's last size). Up to 8 MB.
  # Not used when RUBEAM_REQUEST_HEAP sets the heap.
  @heap_slots 4096
  @heap_cap 1_000_000

  defp heap_sizes do
    if System.get_env("RUBEAM_REQUEST_HEAP") in [nil, ""], do: :atomics.new(@heap_slots, signed: false)
  end

  defp heap_slot(path) do
    shape = for seg <- :binary.split(path, "/", [:global]), do: if(digit?(seg), do: "_", else: seg)
    :erlang.phash2(shape, @heap_slots) + 1
  end

  defp digit?(<<c, _::binary>>) when c in ?0..?9, do: true
  defp digit?(<<_, rest::binary>>), do: digit?(rest)
  defp digit?(<<>>), do: false

  # words this process has used: live, garbage and fragments alike
  defp heap_used do
    {:garbage_collection_info, i} = :erlang.process_info(self(), :garbage_collection_info)
    i[:heap_size] + i[:old_heap_size] + i[:mbuf_size]
  end

  defp request_heap do
    case System.get_env("RUBEAM_REQUEST_HEAP") do
      v when v in [nil, ""] ->
        @request_heap

      v ->
        case Integer.parse(v) do
          {n, ""} when n > 0 -> n
          _ -> RubyError.raise!("ArgumentError", "RUBEAM_REQUEST_HEAP must be a positive number of words (8 bytes each), not #{inspect(v)}")
        end
    end
  end

  # Each request runs in a process of its own: all it made (Rails makes a lot)
  # goes at once when it ends, most often without a garbage collection, and
  # nothing is left over for the connection's next request.
  defp respond_apart(handler, req, {heap, nil}) do
    me = self()
    tag = make_ref()
    {pid, mon} = :erlang.spawn_opt(fn -> send(me, {tag, respond(handler, req)}) end, [:monitor, min_heap_size: heap])
    await(tag, pid, mon)
  end

  defp respond_apart(handler, req, {heap, sizes}) do
    me = self()
    tag = make_ref()
    slot = heap_slot(req.path)
    # (a page that grows once, as /posts does from 50,000 words to 75,000, was
    # 2-5% slower starting at the size above: only one that would collect
    # several times starts bigger)
    start = with used when used > 2 * heap <- :atomics.get(sizes, slot), do: used, else: (_ -> heap)

    {pid, mon} =
      :erlang.spawn_opt(
        fn ->
          resp = respond(handler, req)
          :atomics.put(sizes, slot, min(heap_used(), @heap_cap))
          send(me, {tag, resp})
        end,
        [:monitor, min_heap_size: start]
      )

    await(tag, pid, mon)
  end

  defp await(tag, pid, mon) do
    receive do
      {^tag, resp} ->
        Process.demonitor(mon, [:flush])
        resp

      {:DOWN, ^mon, :process, ^pid, why} ->
        error_response("request process ended: #{inspect(why)}")
    end
  end

  defp respond(handler, req) do
    rb_req =
      {:hash,
       [
         {"method", req.method},
         {"path", req.path},
         {"query", req.query},
         {"version", req.version},
         {"headers", Enum.map(req.headers, fn {k, v} -> [k, v] end)},
         {"body", req.body},
         {"remote_addr", req.peer}
       ]}

    try do
      case run(handler, rb_req) do
        [status, headers, body] when is_integer(status) and is_list(headers) and is_binary(body) -> {status, headers, body}
        other -> error_response("bad response from app: #{inspect(other)}")
      end
    rescue
      e ->
        exc = Interpreter.to_exception(e)
        error_response("#{exc.ivars[:"@message"]} (#{exc.class})")
    catch
      kind, v -> error_response("#{kind}: #{inspect(v)}")
    end
  end

  defp run(%RuBEAM.Proc{env: env} = pr, req), do: Interpreter.call_block(pr, [req], env)
  defp run(f, req) when is_function(f, 1), do: f.([req])

  defp error_response(msg) do
    IO.puts(:stderr, "rubeam/server: 500: #{msg}")
    {500, [["content-type", "text/plain"]], "Internal Server Error"}
  end
end
