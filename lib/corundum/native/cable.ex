defmodule Corundum.Native.Cable do
  require Corundum.PD, as: PD

  @moduledoc """
  WebSockets for Action Cable (shims/patches/action_cable/server): Bandit's
  process for the connection runs the upgrade request, and everything Rails made
  in it (socket, connection, channels, subscriptions: Corundum::Holders) stays
  there, in that process alone. What Rails gives to threads runs there too, one
  job after another.

  Broadcasts go between processes through a Registry of who listens to which
  stream. Each delivers to its own subscribers.

  A process has the state here under `@key`: what it's about to send, jobs
  waiting for the one that runs, its streams and timers.
  """

  @behaviour WebSock
  @key {__MODULE__, :state}
  @registry Corundum.CableRegistry
  @everyone {__MODULE__, :everyone}
  # (as many as are waiting are sent at once, up to this)
  @batch 64

  # how long after an event what it left behind is looked for, ms
  @tidy_after 3000

  alias Corundum.Interpreter
  alias Corundum.Native.Heartbeat

  # --- the server's side ---------------------------------------------------

  @doc "The registry and the heartbeat, for as long as the calling process (a server) lives."
  def start do
    case Registry.start_link(keys: :duplicate, name: @registry, partitions: System.schedulers_online()) do
      {:ok, pid} -> {pid, Heartbeat.start()}
      {:error, {:already_started, _}} -> nil
    end
  end

  def stop(nil), do: :ok
  def stop({registry, heartbeat}), do: (Heartbeat.stop(heartbeat); Supervisor.stop(registry))

  @doc "This process runs a request that may become a WebSocket."
  def upgrading, do: PD.put(@key, %{handler: nil, protocol: nil, open: false, out: [], jobs: :queue.new(), busy: false, close: nil, kept: 0, streams: %{}, timers: %{}, beats: nil, socket: nil, tidying: false})

  @doc "What `accept` was given while the request ran: the WebSocket's protocol, or :no"
  def accepted do
    case PD.get(@key) do
      %{handler: h, protocol: p} when h != nil -> {:ok, p}
      _ -> (PD.delete(@key); :no)
    end
  end

  # --- Ruby's side ----------------------------------------------------------

  @doc "Answer the request with a WebSocket: handler.(event, *args) hears of it."
  def accept(handler, protocol) do
    case PD.get(@key) do
      %{open: false} = st -> (PD.put(@key, %{st | handler: handler, protocol: protocol}); true)
      _ -> false
    end
  end

  @doc "Is this process a WebSocket's, or about to be?"
  def here?, do: PD.get(@key) != nil

  def push(kind, data) do
    update(fn st -> %{st | out: [{if(kind == "binary", do: :binary, else: :text), data} | st.out]} end)
  end

  def close(code, reason), do: update(fn st -> %{st | close: st.close || {code, reason}} end)

  @doc "Run a block now, or after the job that's running, as Rails' serial executor does."
  def post(task) do
    case PD.get(@key) do
      %{busy: true} = st -> PD.put(@key, %{st | jobs: :queue.in(task, st.jobs)})
      _ -> run(task, [])
    end

    true
  end

  @doc "Run a block every so many seconds from when the WebSocket opens. nil: this process has none."
  def timer(seconds, task) do
    if st = PD.get(@key) do
      ref = make_ref()
      ms = max(1, round(seconds * 1000))
      if st.open, do: Process.send_after(self(), {__MODULE__, :timer, ref}, ms)
      PD.put(@key, %{st | timers: Map.put(st.timers, ref, {ms, task})})
      ref
    end
  end

  def cancel(ref), do: update(fn st -> %{st | timers: Map.delete(st.timers, ref)} end)

  @doc """
  Send Action Cable's ping every so many seconds, without running Ruby or waking
  this process for it (Corundum.Native.Heartbeat): all a quiet connection does.
  """
  def heartbeat(seconds) do
    update(fn st -> beating(%{st | beats: max(1, round(seconds * 1000))}) end)
  end

  defp beating(%{open: true, beats: ms, socket: port} = st) when ms != nil, do: (Heartbeat.add(port, ms); st)
  defp beating(st), do: st

  @doc "deliver.(payload, json, decoded) for each broadcast to the stream"
  def subscribe(stream, deliver) do
    if st = PD.get(@key) do
      if not is_map_key(st.streams, stream), do: {:ok, _} = Registry.register(@registry, stream, nil)
      PD.put(@key, %{st | streams: Map.put(st.streams, stream, deliver)})
      true
    else
      false
    end
  end

  def unsubscribe(stream) do
    if here?(), do: Registry.unregister(@registry, stream)
    update(fn st -> %{st | streams: Map.delete(st.streams, stream)} end)
  end

  @doc "Does any WebSocket listen to the stream?"
  def listened?(stream), do: running?() and Registry.lookup(@registry, stream) != []

  def publish(stream, payload, json, decoded), do: send_all(stream, {__MODULE__, :broadcast, stream, [payload, json, decoded]})

  @doc "Each WebSocket's handler hears the event."
  def everyone(event), do: send_all(@everyone, {__MODULE__, :event, event})

  defp send_all(key, msg) do
    if running?(), do: Registry.dispatch(@registry, key, fn entries -> for {pid, _} <- entries, do: send(pid, msg) end)
    nil
  end

  defp running?, do: Process.whereis(@registry) != nil

  defp update(f) do
    if st = PD.get(@key), do: PD.put(@key, f.(st))
    nil
  end

  # --- a WebSocket, as Bandit's -------------------------------------------

  @impl WebSock
  def init(_) do
    Registry.register(@registry, @everyone, nil)
    port = socket()
    small_buffer(port)
    st = PD.get(@key)
    for {ref, {ms, _}} <- st.timers, do: Process.send_after(self(), {__MODULE__, :timer, ref}, ms)
    PD.put(@key, beating(%{st | open: true, socket: port}))
    event("open", [])
    tidy_later()
    reply()
  end

  defp socket do
    {:links, links} = Process.info(self(), :links)
    Enum.find(links, &(is_port(&1) and Port.info(&1, :name) == {:name, ~c"tcp_inet"}))
  end

  # The VM keeps a receive buffer for each socket it waits on: 9 KB, two thirds of
  # what the rest of a quiet connection takes. What a browser sends is small, and
  # a bigger message comes in more pieces.
  defp small_buffer(port), do: :inet.setopts(port, buffer: 1024)

  @impl WebSock
  def handle_in({data, opcode: _}, _), do: (event("message", [data]); tidy(2); tidy_later(); reply())

  @impl WebSock
  def handle_info({__MODULE__, :tidy}, _) do
    PD.put(@key, %{PD.get(@key) | tidying: false})
    tidy(1)
    {:ok, nil}
  end

  def handle_info(msg, _) do
    heard(msg)
    waiting(@batch)
    tidy(2)
    tidy_later()
    reply()
  end

  @impl WebSock
  def terminate(reason, _) do
    unbeat()
    {code, text} =
      case reason do
        {:remote, code} when is_integer(code) -> {code, ""}
        :remote -> {1000, ""}
        :normal -> (PD.get(@key) || %{})[:close] || {1000, ""}
        _ -> {1006, ""}
      end

    event("close", [text, code])
  end

  # What has come in since is dealt with before anything is sent: a busy stream's
  # broadcasts leave in one write.
  defp waiting(0), do: :ok

  defp waiting(n) do
    if PD.get(@key).close == nil do
      receive do
        {__MODULE__, _, _} = msg -> (heard(msg); waiting(n - 1))
        {__MODULE__, _, _, _} = msg -> (heard(msg); waiting(n - 1))
      after
        0 -> :ok
      end
    end
  end

  defp heard({__MODULE__, :broadcast, stream, args}) do
    if deliver = PD.get(@key).streams[stream], do: run(deliver, args)
  end

  defp heard({__MODULE__, :event, name}), do: event(name, [])

  defp heard({__MODULE__, :timer, ref}) do
    with {ms, task} <- PD.get(@key).timers[ref] do
      Process.send_after(self(), {__MODULE__, :timer, ref}, ms)
      run(task, [])
    end
  end

  defp heard(_), do: :ok

  # What events leave behind (each broadcast's payload, the records an action
  # loaded: Corundum.Holder.sweep) goes once there's as much of it as of what
  # stays, and once a few seconds later, so a quiet connection keeps none.
  defp tidy(times) do
    st = PD.get(@key)

    if length(:erlang.get_keys()) > st.kept * times + (times - 1) * 32 do
      Corundum.Holder.sweep()
      PD.put(@key, %{PD.get(@key) | kept: length(:erlang.get_keys())})
    end
  end

  defp tidy_later do
    st = PD.get(@key)

    if not st.tidying and length(:erlang.get_keys()) > st.kept do
      Process.send_after(self(), {__MODULE__, :tidy}, @tidy_after)
      PD.put(@key, %{st | tidying: true})
    end
  end

  defp unbeat do
    with %{beats: ms, socket: port} when ms != nil and port != nil <- PD.get(@key), do: Heartbeat.remove(port)
  end

  defp reply do
    %{out: out, close: close} = st = PD.get(@key)
    PD.put(@key, %{st | out: []})

    case {Enum.reverse(out), close} do
      {[], nil} -> {:ok, nil}
      {[one], nil} -> {:push, one, nil}
      {all, nil} -> {:push, all, nil}
      # (nothing may follow the frame that closes)
      {all, {code, reason}} -> unbeat(); {:stop, :normal, {code, reason}, all, nil}
    end
  end

  defp event(name, args), do: run(PD.get(@key).handler, [name | args])

  # One job, then those it left. What one raises is said, and the next still runs.
  defp run(task, args) do
    case PD.get(@key) do
      nil ->
        call(task, args)

      st ->
        PD.put(@key, %{st | busy: true})

        try do
          call(task, args)
        rescue
          e ->
            exc = Interpreter.to_exception(e)
            IO.puts(:stderr, "corundum/server: WebSocket: #{exc.ivars[:"@message"]} (#{exc.class})")
        end

        st = PD.get(@key)

        case :queue.out(st.jobs) do
          {{:value, next}, jobs} -> (PD.put(@key, %{st | jobs: jobs}); run(next, []))
          {:empty, _} -> PD.put(@key, %{st | busy: false})
        end
    end

    nil
  end

  defp call(%Corundum.Proc{env: env} = pr, args), do: Interpreter.call_block(pr, args, env)
  defp call(f, args) when is_function(f), do: f.(args)
end
