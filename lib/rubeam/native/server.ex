defmodule RuBEAM.Native.Server do
  require RuBEAM.PD, as: PD
  @moduledoc """
  The server behind `require "rubeam/server"` (shims/rubeam/server.rb):
  Bandit, which Phoenix uses too, with the Ruby app as its Plug. A process per
  connection, and one per request (see respond_apart). Ruby values are immutable,
  so they share nothing: each request runs the app on its own copy of it.

  The Ruby side is a handler proc: it gets the Rack env (rack_env/2) and the
  request's body, calls the app and returns `[status, headers, body]`: the
  headers as the app gave them (response_headers/2), the body already joined.
  """

  @behaviour Plug
  alias RuBEAM.{Interpreter, RubyError}
  alias RuBEAM.Native.{Admission, Cable, Pool}

  @max_body 64 * 1024 * 1024

  # headers whose env keys are ready-made: what browsers, proxies and API clients send
  @known_headers ~w(host connection cache-control user-agent accept accept-encoding accept-language accept-charset cookie
    referer origin authorization content-type content-length content-encoding transfer-encoding upgrade upgrade-insecure-requests pragma
    if-none-match if-modified-since if-match if-range range expect te dnt date via priority forwarded
    x-requested-with x-csrf-token x-forwarded-for x-forwarded-proto x-forwarded-host x-forwarded-port x-real-ip x-request-id
    sec-ch-ua sec-ch-ua-mobile sec-ch-ua-platform sec-fetch-site sec-fetch-mode sec-fetch-user sec-fetch-dest sec-gpc
    sec-websocket-key sec-websocket-version sec-websocket-extensions sec-websocket-protocol)

  # the env's own keys, newest first (rack_env/3)
  @env_keys Enum.reverse(~w(REQUEST_METHOD SCRIPT_NAME PATH_INFO QUERY_STRING SERVER_NAME SERVER_PORT SERVER_PROTOCOL REMOTE_ADDR
    rack.url_scheme rack.multithread rack.multiprocess rack.run_once rack.hijack?))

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
      plug: {__MODULE__, {if(opts["max_requests"], do: self()), {handler, opts["to_s"], host || "0.0.0.0", Integer.to_string(port)}, request_heaps(), Admission.new()}},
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

    # the app has booted: core classes close (Runtime.boot_done), before the port
    # opens: the first request may come at once
    RuBEAM.Runtime.boot_done()

    server =
      case start(bandit) do
        {:ok, pid} ->
          pid

        {:error, why} ->
          RuBEAM.Runtime.boot_undone()
          RubyError.raise!("Errno::EADDRINUSE", "#{listen_error(why)} - bind(2) for #{host}:#{port}")
      end

    {:ok, {_, actual}} = ThousandIsland.listener_info(server)
    if opts["quiet"] != true, do: IO.puts(:stderr, "RuBEAM listening on http://#{host}:#{actual}")

    RuBEAM.Timing.memory("serving")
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

  @doc "An address as C writes it (`0:0:0:0:0:0:0:1` is `::1`): Addrinfo"
  def canonical_address(ip) do
    case :inet.parse_strict_address(String.to_charlist(ip)) do
      {:ok, a} -> if String.contains?(ip, "%"), do: ip, else: List.to_string(:inet.ntoa(a))
      _ -> ip
    end
  end

  @doc "The port of a service in /etc/services (`http`), or nil: Addrinfo"
  def service_port(name, protocol) do
    case :inet.getservbyname(String.to_charlist(name), if(protocol == "udp", do: :udp, else: :tcp)) do
      {:ok, port} -> port
      _ -> nil
    end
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
  def call(conn, {server, handler, heap, admission}) do
    conn =
      case read_body(conn) do
        {:ok, body, conn} ->
          if Bandit.Headers.header_contains_token?(conn.req_headers, "upgrade", "websocket"),
            do: maybe_websocket(conn, handler, body),
            else: answer(conn, respond_apart(handler, request(conn, body), heap, admission))

        {:too_large, conn} ->
          Plug.Conn.send_resp(conn, 413, "")
      end

    if server, do: send(server, :served)
    conn
  end

  defp answer(conn, {status, headers, out}),
    do: Plug.Conn.send_resp(%{conn | resp_headers: headers}, status, out)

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
  #
  # The VM rounds the size up to one of its own: 46,422 words (371 KB), and
  # 75,113 (601 KB) for anything more. A block over 512 KB is given memory of its
  # own by the system and gives it back when freed, for every request: from
  # 50,000 words a page took 6-10% more CPU.
  @request_heap 46_000

  # A request that outgrows its heap collects and copies what it holds, once
  # or several times; one that fits never collects. What a request used is
  # kept by the shape of its path (numbers taken out: /posts/3 and /posts/4 are
  # one), and the next request there starts with that much, if that's more
  # than twice the default: a page building 2 MB of lists answered 10-17% more
  # requests/s with a heap it fit in. Slots
  # are a fixed array, so paths a client makes up can't grow it (two shapes
  # may share one: each then starts with the other's last size). Up to 8 MB,
  # which such a route reaches in a few requests: the VM counts a heap as used to
  # its end. Learning only from a request that outgrew its heap was no faster and
  # took no less memory (what isn't touched takes none).
  # Not used when RUBEAM_REQUEST_HEAP sets the heap.
  @heap_slots Admission.slots()
  @heap_cap 1_000_000

  defp heap_sizes do
    if System.get_env("RUBEAM_REQUEST_HEAP") in [nil, ""], do: :atomics.new(@heap_slots, signed: false)
  end

  defp path_slot(path) do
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

  # The most heap one request may take, in words (128 MB), and what keeps a
  # request that grows without end from taking the VM's memory and the machine's:
  # a page it doesn't fit is answered with 500, and the log says why (the
  # process is killed where the VM's own limit, max_heap_size, is crossed).
  # RUBEAM_REQUEST_MAX_HEAP chooses, for an app whose pages are larger.
  @request_max_heap 16_000_000

  @doc false
  # {the words a request starts with, what its route used last, {the most it may start with, the most it may take}}
  def request_heaps do
    max = max_heap()
    fits = largest_heap(max)
    {min(request_heap(), fits), heap_sizes(), {fits, max}}
  end

  # The VM gives a process the next of its own heap sizes (46,422 words for 46,000), and
  # doesn't start one whose first size is over its limit: the largest size within it.
  defp largest_heap(max) do
    {pid, mon} =
      spawn_monitor(fn ->
        size = fn size, last ->
          Process.flag(:min_heap_size, last + 1)
          {:min_heap_size, next} = Process.info(self(), :min_heap_size)
          if next > max, do: exit({:largest, last}), else: size.(size, next)
        end

        size.(size, 0)
      end)

    receive do
      {:DOWN, ^mon, :process, ^pid, {:largest, n}} -> n
    end
  end

  defp max_heap do
    case System.get_env("RUBEAM_REQUEST_MAX_HEAP") do
      v when v in [nil, ""] ->
        @request_max_heap

      v ->
        {:min_heap_size, least} = :erlang.system_info(:min_heap_size)

        case Integer.parse(v) do
          {n, ""} when n >= least -> n
          _ -> RubyError.raise!("ArgumentError", "RUBEAM_REQUEST_MAX_HEAP must be a number of words (8 bytes each), #{least} or more, not #{inspect(v)}")
        end
    end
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
  defp respond_apart(handler, req, {heap, nil, {_, max}}, admission) do
    slot = path_slot(req.path)
    ticket = Admission.enter(admission, slot)
    me = self()
    tag = make_ref()
    {pid, mon} =
      :erlang.spawn_opt(
        fn ->
          Pool.keep_here(true)
          resp = admitted(admission, ticket, handler, req)
          Admission.done(admission, slot)
          send(me, {tag, resp})
          Pool.give_back()
        end,
        [:monitor, min_heap_size: heap, max_heap_size: %{size: max, kill: true, error_logger: false}]
      )

    await(tag, pid, mon, admission, ticket, max)
  end

  defp respond_apart(handler, req, {heap, sizes, {fits, max}}, admission) do
    slot = path_slot(req.path)
    ticket = Admission.enter(admission, slot)
    me = self()
    tag = make_ref()
    # (a page that grows once, as /posts does from 50,000 words to 75,000, was
    # 2-5% slower starting at the size above: only one that would collect
    # several times starts bigger)
    start = with used when used > 2 * heap <- :atomics.get(sizes, slot), do: used, else: (_ -> heap)
    start = min(start, fits)

    {pid, mon} =
      :erlang.spawn_opt(
        fn ->
          Pool.keep_here(true)
          resp = admitted(admission, ticket, handler, req)
          :atomics.put(sizes, slot, min(heap_used(), @heap_cap))
          Admission.done(admission, slot)
          send(me, {tag, resp})
          # (the client has its answer by now)
          Pool.give_back()
        end,
        [:monitor, min_heap_size: start, max_heap_size: %{size: max, kill: true, error_logger: false}]
      )

    await(tag, pid, mon, admission, ticket, max)
  end

  # (its place is free before the client has its answer: the client's next
  # request would find itself one too many)
  defp admitted(admission, ticket, handler, req) do
    respond(handler, req)
  after
    Admission.leave(admission, ticket)
  end

  defp await(tag, pid, mon, admission, ticket, max) do
    receive do
      {^tag, resp} ->
        Process.demonitor(mon, [:flush])
        resp

      {:DOWN, ^mon, :process, ^pid, :killed} ->
        # (killed: it didn't give its place back)
        Admission.leave(admission, ticket)
        Pool.died(pid)
        # (the VM says no more than that it was: Thread#kill from another thread does the same)
        error_response("the request was killed: it used more than the #{Float.round(max * 8 / 1_000_000, 1)} MB of heap RUBEAM_REQUEST_MAX_HEAP allows (raise it for pages that need more), or another thread killed it")

      {:DOWN, ^mon, :process, ^pid, why} ->
        Pool.died(pid)
        error_response("request process ended: #{inspect(why)}")
    after
      if(ticket, do: Admission.long(), else: :infinity) ->
        Admission.leave(admission, ticket)
        await(tag, pid, mon, nil, nil, max)
    end
  end

  defp respond({handler, to_s, host, port}, req) do
    try do
      case run(handler, [rack_env(req, host, port), req.body]) do
        [status, headers, body] when is_integer(status) -> {status, response_headers(headers, to_s), text(body, to_s)}
        other -> error_response("bad response from app: #{inspect(other)}")
      end
    rescue
      e ->
        exc = Interpreter.to_exception(e)
        error_response("#{RuBEAM.Values.exc_message(exc)} (#{exc.class})")
    catch
      kind, v -> error_response("#{kind}: #{inspect(v)}")
    end
  end

  defp run(%RuBEAM.Proc{env: env} = pr, args), do: Interpreter.call_block(pr, args, env)
  defp run(f, args) when is_function(f, 1), do: f.(args)

  # The Rack env as a Ruby Hash, but for rack.input and rack.errors, which are
  # Ruby objects (shims/rubeam/server.rb). Made here: in Ruby each header took
  # 1.7 us, a browser's sixteen 30. It's a large hash (Values.mh_put) however few
  # the headers: Rails adds its own to it and reads it all through a request.
  defp rack_env(req, host, port) do
    env = %{
      "REQUEST_METHOD" => req.method,
      "SCRIPT_NAME" => "",
      "PATH_INFO" => req.path,
      "QUERY_STRING" => req.query,
      "SERVER_NAME" => host,
      "SERVER_PORT" => port,
      "SERVER_PROTOCOL" => req.version,
      "REMOTE_ADDR" => req.peer,
      "rack.url_scheme" => "http",
      "rack.multithread" => true,
      "rack.multiprocess" => false,
      "rack.run_once" => false,
      "rack.hijack?" => false
    }

    {env, keys} = env_headers(req.headers, env, @env_keys)

    env =
      case env do
        %{"HTTP_HOST" => h} -> server_name(env, h)
        _ -> env
      end

    {:mhash, env, keys}
  end

  # (the keys of the env above, newest first, as a large hash keeps them)
  defp env_headers([], env, keys), do: {env, keys}

  defp env_headers([{name, value} | rest], env, keys) do
    key = env_key(name)

    case env do
      %{^key => was} -> env_headers(rest, %{env | key => again(key, was, value)}, keys)
      _ -> env_headers(rest, Map.put(env, key, value), [key | keys])
    end
  end

  # a header sent twice
  defp again(key, _was, value) when key in ["CONTENT_TYPE", "CONTENT_LENGTH"], do: value
  defp again("HTTP_COOKIE", was, value), do: was <> "; " <> value
  defp again(_, was, value), do: was <> ", " <> value

  for name <- @known_headers do
    key = name |> String.upcase() |> String.replace("-", "_")
    defp env_key(unquote(name)), do: unquote(if(key in ["CONTENT_TYPE", "CONTENT_LENGTH"], do: key, else: "HTTP_" <> key))
  end

  # (CONTENT_TYPE, however it's spelled: `Content_Type` too)
  defp env_key(name) do
    case for(<<c <- name>>, into: "", do: <<env_char(c)>>) do
      key when key in ["CONTENT_TYPE", "CONTENT_LENGTH"] -> key
      key -> "HTTP_" <> key
    end
  end

  defp env_char(c) when c in ?a..?z, do: c - 32
  defp env_char(?-), do: ?_
  defp env_char(c), do: c

  # (an IPv6 address has colons of its own: `[::1]:9292`)
  defp server_name(env, host) do
    from = if(String.starts_with?(host, "["), do: byte_size(hd(:binary.split(host, "]"))), else: 0)

    case :binary.match(host, ":", scope: {from, byte_size(host) - from}) do
      :nomatch ->
        %{env | "SERVER_NAME" => host}

      {at, 1} ->
        env = %{env | "SERVER_NAME" => binary_part(host, 0, at)}
        port = binary_part(host, at + 1, byte_size(host) - at - 1)
        if port == "", do: env, else: %{env | "SERVER_PORT" => port}
    end
  end

  # What the app answered with, a Hash (or an instance of a subclass of it, as
  # Rack::Headers) or pairs, as Plug has headers. A value is a string, whose
  # lines are a header each, or a list of them.
  defp response_headers({:hash, pairs}, to_s), do: Enum.flat_map(pairs, fn {k, v} -> header(name_of(k, to_s), v, to_s) end)
  defp response_headers({t, _, _} = h, to_s) when t in [:mhash, :dhash], do: response_headers(RuBEAM.Values.to_list(h), to_s)
  defp response_headers(%RuBEAM.Obj{ivars: %{__value__: h}}, to_s), do: response_headers(h, to_s)
  defp response_headers(v, to_s), do: for(pair <- list(v), [k, v] = list(pair), h <- header(name_of(k, to_s), v, to_s), do: h)

  defp name_of(k, to_s), do: k |> text(to_s) |> String.downcase(:ascii)

  defp header(k, v, _) when is_binary(v) do
    case :binary.match(v, "\n") do
      :nomatch -> [{k, v}]
      _ -> for line <- v |> String.trim_trailing("\n") |> :binary.split("\n", [:global]), do: {k, line}
    end
  end

  defp header(_, nil, _), do: []
  defp header(k, v, to_s), do: if(l = list(v), do: Enum.map(l, &{k, text(&1, to_s)}), else: header(k, text(v, to_s), to_s))

  # a Ruby Array's elements, or nil
  defp list(v) when is_list(v), do: v
  defp list(%RuBEAM.Obj{ivars: %{__value__: v}}) when is_list(v), do: v
  defp list(v), do: if(RuBEAM.Runtime.vec?(v), do: RuBEAM.Runtime.unvec(v))

  # (`to_s` is Ruby's, for what isn't a string: a number, an object of the app's)
  defp text(s, _) when is_binary(s), do: s
  defp text(%RuBEAM.Obj{ivars: %{__value__: s}}, _) when is_binary(s), do: s
  defp text(v, to_s), do: to_s |> run([v]) |> text(nil)

  defp error_response(msg) do
    IO.puts(:stderr, "rubeam/server: 500: #{msg}")
    {500, [{"content-type", "text/plain"}], "Internal Server Error"}
  end
end
