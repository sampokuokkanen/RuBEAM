defmodule RuBEAM.Native.LogFile do
  @moduledoc """
  The file behind a `Logger.new(path)`: a process that has it open for as long
  as the program runs (`shims/patches/logger/log_device.rb`).

  A file opened by a request's process is closed when the request ends, and a
  `@dev` replaced in one copy of a logger isn't seen by the others. So the file
  belongs to a process of its own, every copy holds its pid, and rotating or
  reopening the log happens there, for all of them. A write returns once the
  bytes are with the system, as with CRuby's `sync = true`.

  When a rotation is due the write isn't done: the caller gets the file's
  generation, works out names and times (Logger's Ruby code) and asks for
  `shift/6`, which does nothing if another process has already shifted that
  generation.
  """
  use GenServer
  alias RuBEAM.RubyError

  def open(path, header), do: (case GenServer.start(__MODULE__, {path, header}) do {:ok, pid} -> pid; {:error, e} -> fail(e, path) end)

  @doc "When to rotate: past `max_size` bytes, or from `next_at` (seconds since 1970); nil: not"
  def limits(pid, max_size, next_at), do: ask(pid, {:limits, max_size, next_at})

  @doc "nil once written, or the file's generation when it must be rotated first"
  def write(pid, data), do: ask(pid, {:write, data})
  def write_now(pid, data), do: ask(pid, {:write_now, data})

  @doc """
  Rotates: to `target`, or with nil to `path.0`, the older ones up to
  `path.<keep - 2>` moving up by one. The new file starts with `header`.
  """
  def shift(pid, generation, target, keep, header, next_at), do: ask(pid, {:shift, generation, target, keep, header, next_at})

  def reopen(pid, path, header), do: ask(pid, {:reopen, path, header})
  def close(pid), do: ask(pid, :close)
  def closed?(pid), do: ask(pid, :closed?)
  def path(pid), do: ask(pid, :path)

  defp ask(pid, msg) do
    case GenServer.call(pid, msg, :infinity) do
      {:ok, v} -> v
      {:error, :closed} -> RubyError.raise!("IOError", "closed stream")
      {:error, {e, path}} -> fail(e, path)
    end
  end

  defp fail(e, path), do: RuBEAM.Native.Files.errno(e, path)

  @impl true
  def init({path, header}) do
    case open_file(path, header) do
      {:ok, fd} -> {:ok, %{fd: fd, path: path, gen: 0, max: nil, next: nil}}
      {:error, e} -> {:error, e}
    end
  end

  @impl true
  def handle_call(:path, _, s), do: {:reply, {:ok, s.path}, s}
  def handle_call(:closed?, _, s), do: {:reply, {:ok, s.fd == nil}, s}
  def handle_call({:limits, max, next}, _, s), do: {:reply, {:ok, nil}, %{s | max: max, next: next}}

  def handle_call(:close, _, s) do
    if s.fd, do: :file.close(s.fd)
    {:reply, {:ok, nil}, %{s | fd: nil}}
  end

  def handle_call({:reopen, path, header}, _, s) do
    if s.fd, do: :file.close(s.fd)

    case open_file(path, header) do
      {:ok, fd} -> {:reply, {:ok, nil}, %{s | fd: fd, path: path, gen: s.gen + 1}}
      {:error, e} -> {:reply, {:error, {e, path}}, %{s | fd: nil}}
    end
  end

  def handle_call({_, _}, _, %{fd: nil} = s), do: {:reply, {:error, :closed}, s}
  def handle_call({:write, data}, _, s), do: {:reply, if(due?(s), do: {:ok, s.gen}, else: put(s, data)), s}
  def handle_call({:write_now, data}, _, s), do: {:reply, put(s, data), s}

  def handle_call({:shift, gen, target, keep, header, next}, _, %{gen: gen, fd: fd} = s) when fd != nil do
    before = :file.read_file_info(s.path, [:raw])

    # (another program may have rotated it: its new file is opened, not rotated again)
    moved =
      if same_file?(before, :file.read_file_info(fd)) do
        if target == nil do
          for i <- (keep - 3)..0//-1, File.exists?("#{s.path}.#{i}"), do: :file.rename("#{s.path}.#{i}", "#{s.path}.#{i + 1}")
        end

        :file.rename(s.path, target || s.path <> ".0")
      else
        :other
      end

    with ok when ok in [:ok, :other] <- moved, {:ok, new} <- open_file(s.path, header) do
      :file.close(fd)
      if moved == :ok, do: keep_mode(before, s.path)
      {:reply, {:ok, nil}, %{s | fd: new, gen: gen + 1, next: next}}
    else
      {:error, e} -> {:reply, {:error, {e, s.path}}, s}
    end
  end

  def handle_call({:shift, _, _, _, _, _}, _, s), do: {:reply, {:ok, nil}, s}

  defp put(s, data) do
    case :file.write(s.fd, data) do
      :ok -> {:ok, nil}
      {:error, e} -> {:error, {e, s.path}}
    end
  end

  defp due?(%{max: nil, next: nil}), do: false
  # (the end of the file, not a count of our bytes: other programs may write it too)
  defp due?(%{max: max, fd: fd}) when max != nil, do: match?({:ok, n} when n > max, :file.position(fd, :eof))
  defp due?(%{next: next}), do: System.os_time(:microsecond) >= next * 1_000_000

  # a file made here gets the header; one that was there is appended to
  defp open_file(path, header) do
    case :file.open(path, [:append, :exclusive, :raw, :binary]) do
      {:ok, fd} -> (if header, do: :file.write(fd, header); RuBEAM.Native.Files.made({:ok, fd}))
      {:error, :eexist} -> :file.open(path, [:append, :raw, :binary])
      e -> e
    end
  end

  defp same_file?({:ok, a}, {:ok, b}), do: {elem(a, 9), elem(a, 11)} == {elem(b, 9), elem(b, 11)}
  defp same_file?(_, _), do: false

  defp keep_mode({:ok, info}, path) do
    :file.change_mode(path, Bitwise.band(elem(info, 7), 0o7777))
    :file.change_owner(path, elem(info, 12), elem(info, 13))
  end
end
