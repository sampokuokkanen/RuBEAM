defmodule RuBEAM.AtExit do
  @moduledoc """
  `at_exit { … }`: run when the program ends (RuBEAM.CLI), or when it's told to
  by SIGTERM, which is how a server is stopped. (Ctrl-C can't be told of: the
  VM keeps it for itself.)
  """
  @behaviour :gen_event
  @key :at_exit

  def reset, do: Application.delete_env(:rubeam, @key)

  def add(blk) do
    RuBEAM.Native.SharedMap.share(blk)
    if blocks() == [], do: on_term()
    Application.put_env(:rubeam, @key, [blk | blocks()])
    blk
  end

  defp blocks, do: Application.get_env(:rubeam, @key, [])

  @doc """
  Runs them, the last one given first, and any that they give in turn. `status`
  is the program's; one that exits or raises gives it another, and the rest run.
  `failed` is told of what one raises.
  """
  def run(status, failed) do
    case blocks() do
      [] ->
        status

      [blk | rest] ->
        Application.put_env(:rubeam, @key, rest)

        status =
          try do
            RuBEAM.Interpreter.call_block(blk, [], nil)
            status
          rescue
            e -> (failed.(e, __STACKTRACE__); 1)
          catch
            :throw, {:rubeam_exit, code} -> code
          end

        run(status, failed)
    end
  end

  # --- SIGTERM ------------------------------------------------------------

  # (in place of the VM's own handler, which stops it at once, and which has the
  # other signals still)
  defp on_term do
    if __MODULE__ not in :gen_event.which_handlers(:erl_signal_server) do
      :gen_event.delete_handler(:erl_signal_server, :erl_signal_handler, [])
      :ok = :gen_event.add_handler(:erl_signal_server, __MODULE__, [])
    end
  end

  @impl true
  def init(_), do: {:ok, :running}

  @impl true
  def handle_event(:sigterm, :running) do
    spawn(fn ->
      run(0, fn e, _ -> IO.puts(:stderr, "at_exit: #{RuBEAM.Values.exc_message(RuBEAM.Interpreter.to_exception(e))}") end)
      stop()
    end)

    {:ok, :stopping}
  end

  # (told again: without waiting for them)
  def handle_event(:sigterm, :stopping), do: (stop(); {:ok, :stopping})

  def handle_event(signal, state) do
    :erl_signal_handler.handle_event(signal, [])
    {:ok, state}
  end

  @impl true
  def handle_call(_, state), do: {:ok, :ok, state}

  defp stop, do: :erl_signal_handler.handle_event(:sigterm, [])
end
