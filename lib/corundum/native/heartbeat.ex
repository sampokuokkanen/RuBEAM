defmodule Corundum.Native.Heartbeat do
  @moduledoc """
  Action Cable's pings, from one process for all WebSockets, as Rails has one
  timer go through its connections. It writes them to the sockets itself, so a
  quiet connection's process stays hibernated: when each woke for its own, that
  (its heap growing, and collected again 100 ms later) was most of what idle
  connections cost.

  A write to a port is one frame, whoever writes it, so a ping comes between two
  of the connection's own.
  """

  @doc "The process that does, for as long as the calling one (a server) lives."
  def start do
    parent = self()

    pid =
      spawn_link(fn ->
        Process.flag(:trap_exit, true)
        Process.register(self(), __MODULE__)
        send(parent, {__MODULE__, :up})
        loop(%{parent: parent, every: %{}, due: %{}, timer: nil})
      end)

    receive do: ({__MODULE__, :up} -> pid)
  end

  def stop(pid) do
    ref = Process.monitor(pid)
    send(pid, :stop)
    receive do: ({:DOWN, ^ref, _, _, _} -> :ok)
  end

  @doc "Ping the socket every so many ms from now on; false when nobody does that here."
  def add(port, ms), do: tell({:add, port, ms})
  def remove(port), do: tell({:remove, port})

  defp tell(msg) do
    case Process.whereis(__MODULE__) do
      nil -> false
      pid -> (send(pid, msg); true)
    end
  end

  # `every`: port => ms. `due`: time => the ports to write to then (one that was
  # removed is found missing from `every`).
  defp loop(st) do
    receive do
      {:add, port, ms} ->
        st |> put_in([:every, port], ms) |> later(port, ms, now()) |> arm() |> loop()

      {:remove, port} ->
        loop(%{st | every: Map.delete(st.every, port)})

      {:tick, at} ->
        {ports, due} = Map.pop(st.due, at, [])
        frame = ping()
        Enum.reduce(ports, %{st | due: due, timer: nil}, &beat(&1, frame, at, &2)) |> arm() |> loop()

      {:EXIT, pid, _} when pid == st.parent ->
        :ok

      :stop ->
        :ok

      _ ->
        loop(st)
    end
  end

  defp beat(port, frame, at, st) do
    case st.every do
      %{^port => ms} ->
        if write(port, frame), do: later(st, port, ms, at), else: %{st | every: Map.delete(st.every, port)}

      _ ->
        st
    end
  end

  # (a client that doesn't read is passed over, not waited for: :gen_tcp.send
  # would. A socket that's gone is its own process's to notice)
  defp write(port, frame) do
    case :erlang.port_info(port, :queue_size) do
      {:queue_size, 0} -> :prim_inet.send(port, frame, [:nosuspend]) in [:ok, {:error, :busy}]
      {:queue_size, _} -> true
      :undefined -> false
    end
  end

  # A third of the interval's pings go together, the first of a socket's up to
  # that much early: a write from a core that's awake takes half of what one
  # that wakes it does.
  defp later(st, port, ms, from) do
    step = max(1, div(ms, 3))
    at = max(div(from + ms, step), div(now(), step) + 1) * step
    %{st | due: Map.update(st.due, at, [port], &[port | &1])}
  end

  # one timer, for the next slot anything is due in
  defp arm(%{due: due} = st) when due == %{}, do: st

  defp arm(st) do
    next = st.due |> Map.keys() |> Enum.min()

    case st.timer do
      {_, at} when at <= next ->
        st

      was ->
        with {ref, _} <- was, do: Process.cancel_timer(ref)
        %{st | timer: {Process.send_after(self(), {:tick, next}, max(0, next - now())), next}}
    end
  end

  # (from 0: the VM's clock starts below it)
  defp now, do: System.monotonic_time(:millisecond) - :erlang.convert_time_unit(:erlang.system_info(:start_time), :native, :millisecond)

  defp ping do
    text = ~s({"type":"ping","message":#{System.os_time(:second)}})
    <<0x81, byte_size(text), text::binary>>
  end
end
