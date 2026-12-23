defmodule Corundum.Native.Server do
  require Corundum.PD, as: PD
  @moduledoc """
  The HTTP/1.1 server behind `require "corundum/server"` (shims/corundum/server.rb).

  Pure OTP: a `gen_tcp` listen socket, one acceptor per scheduler and a process
  per connection, parsing requests with the VM's built-in `http_bin` packet
  mode. Ruby values are immutable, so connection processes share nothing and
  need no locks: each request runs the app on its own copy of it.

  The Ruby side is a handler proc: it gets a request hash (method, path,
  query, headers, body, ...), builds the Rack env, calls the app and returns
  `[status, [[name, value], ...], body]` with the body already joined.
  """

  alias Corundum.{Interpreter, RubyError}

  @max_body 64 * 1024 * 1024
  @idle_timeout 60_000

  @doc """
  Serve until stopped; with `max_requests`, stop after that many responses
  (used by tests). Returns nil.
  """
  def serve(host, port, handler, opts \\ {:hash, []}) do
    opts = Map.new(elem(Corundum.Values.hn(opts), 1), fn {{:sym, k}, v} -> {k, v}; {k, v} -> {k, v} end)
    ip = parse_ip(host)

    {:ok, listen} =
      case :gen_tcp.listen(port, [:binary, packet: :http_bin, active: false, reuseaddr: true, backlog: 1024, ip: ip, nodelay: true]) do
        {:ok, _} = ok -> ok
        {:error, e} -> RubyError.raise!("Errno::EADDRINUSE", "#{:inet.format_error(e)} - bind(2) for #{host}:#{port}")
      end

    {:ok, actual} = :inet.port(listen)

    if opts["quiet"] != true,
      do: IO.puts(:stderr, "Corundum listening on http://#{host}:#{actual} (#{System.schedulers_online()} acceptors)")

    Corundum.Native.SharedMap.share(handler)
    Corundum.Timing.memory("serving")
    # the app has booted: core classes close (Runtime.boot_done)
    Corundum.Runtime.boot_done()
    # (now: a server is mostly stopped by a signal, which nothing runs after)
    if main = :persistent_term.get(:corundum_cached_main, nil), do: Corundum.Cache.store_evals(main)
    server = self()
    # the handler's code and env live in this process's module/persistent_term
    # state; connection processes only need the closure itself
    acceptors = for _ <- 1..System.schedulers_online(), do: spawn_link(fn -> accept_loop(listen, server, handler) end)

    wait(opts["max_requests"], 0)

    Enum.each(acceptors, &(Process.unlink(&1) && Process.exit(&1, :kill)))
    :gen_tcp.close(listen)
    Corundum.Runtime.boot_undone()
    nil
  end

  @doc "Thread.current[k] (thread locals are the process's)"
  def pget(k), do: PD.get({:corundum_tl, k})
  def pput(k, v), do: (PD.put({:corundum_tl, k}, v); v)
  def pkey?(k), do: PD.get({:corundum_tl, k}, :__none) != :__none

  @doc "Socket.gethostname"
  def hostname, do: (({:ok, h} = :inet.gethostname()); List.to_string(h))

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

  defp accept_loop(listen, server, handler) do
    case :gen_tcp.accept(listen) do
      {:ok, sock} ->
        pid = spawn(fn -> receive(do: (:go -> connection(sock, server, handler))) end)
        :ok = :gen_tcp.controlling_process(sock, pid)
        send(pid, :go)
        accept_loop(listen, server, handler)

      {:error, :closed} ->
        :ok

      {:error, _} ->
        accept_loop(listen, server, handler)
    end
  end

  # ---------------------------------------------------------------------------
  # one connection: requests until close (HTTP/1.1 keep-alive)

  defp connection(sock, server, handler) do
    case read_request(sock) do
      {:ok, req} ->
        {status, headers, body} = respond_apart(handler, req)
        keep? = keep_alive?(req)
        :ok = send_response(sock, req, status, headers, body, keep?)
        send(server, :served)
        if keep?, do: connection(sock, server, handler), else: :gen_tcp.close(sock)

      {:error, :bad_request} ->
        :gen_tcp.send(sock, "HTTP/1.1 400 Bad Request\r\ncontent-length: 0\r\nconnection: close\r\n\r\n")
        :gen_tcp.close(sock)

      {:error, _} ->
        :gen_tcp.close(sock)
    end
  end

  defp read_request(sock) do
    with {:ok, {:http_request, method, target, version}} <- recv(sock),
         {:ok, headers} <- read_headers(sock, []),
         {:ok, body} <- read_body(sock, headers) do
      {path, query} = split_target(target)
      {:ok, peer} = peer(sock)

      {:ok,
       %{
         method: method_name(method),
         path: path,
         query: query,
         version: version,
         headers: headers,
         body: body,
         peer: peer
       }}
    else
      {:ok, {:http_error, _}} -> {:error, :bad_request}
      {:ok, _other} -> {:error, :bad_request}
      err -> err
    end
  end

  defp recv(sock), do: :gen_tcp.recv(sock, 0, @idle_timeout)

  defp read_headers(sock, acc) do
    case recv(sock) do
      {:ok, {:http_header, _, name, _, value}} -> read_headers(sock, [{header_name(name), value} | acc])
      {:ok, :http_eoh} -> {:ok, Enum.reverse(acc)}
      {:ok, {:http_error, _}} -> {:error, :bad_request}
      err -> err
    end
  end

  # the socket stays in http_bin mode unless there's a body to read raw
  defp read_body(sock, headers) do
    cond do
      chunked?(headers) ->
        raw(sock, fn -> read_chunks(sock, []) end)

      len = header(headers, "content-length") ->
        case Integer.parse(len) do
          {0, ""} -> {:ok, ""}
          {n, ""} when n > 0 and n <= @max_body -> raw(sock, fn -> :gen_tcp.recv(sock, n, @idle_timeout) end)
          _ -> {:error, :bad_request}
        end

      true ->
        {:ok, ""}
    end
  end

  defp raw(sock, f) do
    :ok = :inet.setopts(sock, packet: :raw)
    result = f.()
    :ok = :inet.setopts(sock, packet: :http_bin)
    result
  end

  defp read_chunks(sock, acc) do
    :ok = :inet.setopts(sock, packet: :line)

    with {:ok, line} <- :gen_tcp.recv(sock, 0, @idle_timeout),
         {size, _} <- Integer.parse(String.trim(line), 16) do
      if size == 0 do
        skip_trailers(sock)
        {:ok, IO.iodata_to_binary(Enum.reverse(acc))}
      else
        :ok = :inet.setopts(sock, packet: :raw)

        with {:ok, data} <- :gen_tcp.recv(sock, size, @idle_timeout),
             {:ok, _crlf} <- :gen_tcp.recv(sock, 2, @idle_timeout) do
          read_chunks(sock, [data | acc])
        end
      end
    else
      :error -> {:error, :bad_request}
      err -> err
    end
  end

  defp skip_trailers(sock) do
    case :gen_tcp.recv(sock, 0, @idle_timeout) do
      {:ok, line} when line in ["\r\n", "\n"] -> :ok
      {:ok, _} -> skip_trailers(sock)
      _ -> :ok
    end
  end

  defp chunked?(headers), do: (te = header(headers, "transfer-encoding")) != nil and String.contains?(String.downcase(te), "chunked")

  defp header(headers, name), do: Enum.find_value(headers, fn {k, v} -> if String.downcase(k) == name, do: v end)

  defp header_name(a) when is_atom(a), do: Atom.to_string(a)
  defp header_name(b), do: b

  defp method_name(a) when is_atom(a), do: Atom.to_string(a)
  defp method_name(b), do: b

  defp split_target({:abs_path, p}), do: split_path(p)
  defp split_target({:absoluteURI, _scheme, _host, _port, p}), do: split_path(p)
  defp split_target(:*), do: {"*", ""}
  defp split_target({:scheme, _, p}), do: split_path(p)
  defp split_target(p) when is_binary(p), do: split_path(p)

  defp split_path(p) do
    case :binary.split(p, "?") do
      [path, q] -> {path, q}
      [path] -> {path, ""}
    end
  end

  defp peer(sock) do
    case :inet.peername(sock) do
      {:ok, {ip, port}} -> {:ok, {List.to_string(:inet.ntoa(ip)), port}}
      _ -> {:ok, {"", 0}}
    end
  end

  defp keep_alive?(%{version: {1, 1}} = req), do: not token?(req, "close")
  defp keep_alive?(req), do: token?(req, "keep-alive")

  defp token?(req, t), do: (c = header(req.headers, "connection")) != nil and String.contains?(String.downcase(c), t)

  # ---------------------------------------------------------------------------
  # the app

  # Each request runs in a process of its own: all it made (Rails makes a lot)
  # goes at once when it ends, most often without a garbage collection, and
  # nothing is left over for the connection's next request.
  defp respond_apart(handler, req) do
    me = self()
    tag = make_ref()
    {pid, mon} = :erlang.spawn_opt(fn -> send(me, {tag, respond(handler, req)}) end, [:monitor, min_heap_size: 20_000])

    receive do
      {^tag, resp} ->
        Process.demonitor(mon, [:flush])
        resp

      {:DOWN, ^mon, :process, ^pid, why} ->
        error_response("request process ended: #{inspect(why)}")
    end
  end

  defp respond(handler, req) do
    {peer_ip, _} = req.peer
    {maj, min} = req.version

    rb_req =
      {:hash,
       [
         {"method", req.method},
         {"path", req.path},
         {"query", req.query},
         {"version", "HTTP/#{maj}.#{min}"},
         {"headers", Enum.map(req.headers, fn {k, v} -> [k, v] end)},
         {"body", req.body},
         {"remote_addr", peer_ip}
       ]}

    try do
      case call(handler, rb_req) do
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

  defp call(%Corundum.Proc{env: env} = pr, req), do: Interpreter.call_block(pr, [req], env)
  defp call(f, req) when is_function(f, 1), do: f.([req])

  defp error_response(msg) do
    IO.puts(:stderr, "corundum/server: 500: #{msg}")
    {500, [["content-type", "text/plain"]], "Internal Server Error"}
  end

  defp send_response(sock, req, status, headers, body, keep?) do
    no_body? = req.method == "HEAD" or status in [204, 304] or (status >= 100 and status < 200)
    has_len? = Enum.any?(headers, fn [k, _] -> String.downcase(k) == "content-length" end)

    extra =
      [
        if(not has_len? and not no_body?, do: ["content-length: ", Integer.to_string(byte_size(body)), "\r\n"], else: []),
        # (an HTTP/1.0 client keeps the connection only when the response says
        # so: without it, `ab -k` waits for the close)
        cond do
          not keep? -> "connection: close\r\n"
          req.version != {1, 1} -> "connection: keep-alive\r\n"
          true -> []
        end
      ]

    head = [
      "HTTP/1.1 ",
      Integer.to_string(status),
      " ",
      reason(status),
      "\r\n",
      Enum.map(headers, fn [k, v] -> [k, ": ", v, "\r\n"] end),
      extra,
      "\r\n"
    ]

    case :gen_tcp.send(sock, if(no_body?, do: head, else: [head, body])) do
      :ok -> :ok
      {:error, _} -> :ok
    end
  end

  @reasons %{
    100 => "Continue", 101 => "Switching Protocols", 200 => "OK", 201 => "Created", 202 => "Accepted",
    204 => "No Content", 206 => "Partial Content", 301 => "Moved Permanently", 302 => "Found",
    303 => "See Other", 304 => "Not Modified", 307 => "Temporary Redirect", 308 => "Permanent Redirect",
    400 => "Bad Request", 401 => "Unauthorized", 403 => "Forbidden", 404 => "Not Found",
    405 => "Method Not Allowed", 406 => "Not Acceptable", 409 => "Conflict", 410 => "Gone",
    411 => "Length Required", 412 => "Precondition Failed", 413 => "Content Too Large",
    415 => "Unsupported Media Type", 416 => "Range Not Satisfiable", 422 => "Unprocessable Content",
    429 => "Too Many Requests", 500 => "Internal Server Error", 501 => "Not Implemented",
    502 => "Bad Gateway", 503 => "Service Unavailable", 504 => "Gateway Timeout"
  }

  defp reason(status), do: Map.get(@reasons, status, "Unknown")
end
