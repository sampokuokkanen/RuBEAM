defmodule Corundum.Native.Files do
  @moduledoc """
  `File` and `Dir` class methods: path manipulation (pure) and whole-file
  reads and writes, and the devices `File.open` returns.
  """
  alias Corundum.RubyError

  # (the values of File::CREAT & co. in values.ex)
  @append 8
  @creat 512
  @trunc 1024
  @excl 2048

  @doc "An Erlang file device for File.open (binary; Ruby mode string, or File::WRONLY & co.)"
  def open_device(path, mode) when is_integer(mode) do
    import Bitwise
    has = &(band(mode, &1) != 0)
    there = File.exists?(path)
    creat = has.(@creat)

    cond do
      not there and not creat -> errno(:enoent, path)
      there and creat and has.(@excl) -> errno(:eexist, path)
      true -> :ok
    end

    # (Erlang empties a file opened for writing alone, so it's opened for both)
    access = case band(mode, 3) do 0 -> [:read]; _ -> if(has.(@append), do: [:read, :append], else: [:read, :write]) end
    if not there or has.(@trunc), do: write!(path, "")
    device(path, access)
  end

  def open_device(path, mode) do
    m = String.replace(mode, ~r/[bt]|:.*/, "")

    modes =
      case m do
        "r" -> [:read]
        "w" -> [:write]
        "a" -> [:append]
        "r+" -> [:read, :write]
        "w+" -> [:read, :write]
        "a+" -> [:read, :append]
        _ -> [:read]
      end

    if m == "w+", do: File.write!(path, "")

    device(path, modes)
  end

  defp device(path, modes) do
    case :file.open(path, [:binary | modes]) do
      {:ok, dev} -> (:ets.insert(paths(), {dev, path}); send(:persistent_term.get({__MODULE__, :owner}), {:watch, dev}); dev)
      {:error, e} -> errno(e, path)
    end
  end

  @doc "The path a device was opened with, in any process (nil once it's closed)"
  def device_path(dev), do: :ets.lookup_element(paths(), dev, 2, nil)

  # open devices' paths, for every process: a logger's file is opened at boot and
  # written by requests. The table's owner drops each when its device ends.
  defp paths do
    :persistent_term.get({__MODULE__, :paths}, nil) ||
      :global.trans({{__MODULE__, :paths}, self()}, fn ->
        :persistent_term.get({__MODULE__, :paths}, nil) ||
          (
            me = self()

            owner =
              spawn(fn ->
                t = :ets.new(__MODULE__, [:set, :public, read_concurrency: true])
                send(me, {__MODULE__, t})
                watch(t)
              end)

            t = receive do: ({__MODULE__, t} -> t)
            :persistent_term.put({__MODULE__, :owner}, owner)
            :persistent_term.put({__MODULE__, :paths}, t)
            t
          )
      end)
  end

  defp watch(t) do
    receive do
      {:watch, dev} -> Process.monitor(dev)
      {:DOWN, _, _, dev, _} -> :ets.delete(t, dev)
    end

    watch(t)
  end

  @doc "Bytes to a device as they are (IO.write would turn UTF-8 into Latin-1)"
  def device_write(dev, data) do
    case :file.write(dev, data) do
      :ok -> :ok
      {:error, :ebadf} -> RubyError.raise!("IOError", "not opened for writing")
      {:error, e} when e in [:terminated, :einval] -> RubyError.raise!("IOError", "closed stream")
      {:error, e} -> errno(e, device_path(dev))
    end
  end

  @doc "File.x / Dir.x: paths may be Pathnames or String subclasses, as Ruby's to_path / to_str take them"
  def call(c, name, args), do: file_call(c, name, Enum.map(args, &path_arg/1))

  defp path_arg(%Corundum.Obj{ivars: %{"@path": p}}) when is_binary(p), do: p
  defp path_arg(%Corundum.Obj{ivars: %{__value__: p}}) when is_binary(p), do: p
  defp path_arg(l) when is_list(l), do: Enum.map(l, &path_arg/1)
  defp path_arg(x), do: x

  defp file_call("File", "join", parts), do: parts |> List.flatten() |> join()
  defp file_call("File", "basename", [p]), do: basename(p)
  defp file_call("File", "basename", [p, ".*"]), do: p |> basename() |> Path.rootname()
  defp file_call("File", "basename", [p, suffix]), do: p |> basename() |> String.replace_suffix(suffix, "")
  defp file_call("File", "dirname", [p]), do: dirname(p)
  defp file_call("File", "extname", [p]), do: extname(p)
  defp file_call("File", "split", [p]), do: [dirname(p), basename(p)]
  defp file_call("File", n, [p]) when n in ["expand_path", "absolute_path", "realpath"], do: expand(p, File.cwd!())
  defp file_call("File", n, [p, dir]) when n in ["expand_path", "absolute_path", "realpath"], do: expand(p, expand(dir || ".", File.cwd!()))
  defp file_call("File", "absolute_path?", [p]), do: String.starts_with?(p, "/")
  defp file_call("File", n, [p]) when n in ["exist?", "exists?"], do: match?({:ok, _}, info(p))
  defp file_call("File", "file?", [p]), do: match?({:ok, {:file_info, _, :regular, _, _, _, _, _, _, _, _, _, _, _}}, info(p))
  defp file_call("File", "directory?", [p]), do: match?({:ok, {:file_info, _, :directory, _, _, _, _, _, _, _, _, _, _, _}}, info(p))
  defp file_call("File", "symlink?", [p]), do: match?({:ok, {:file_info, _, :symlink, _, _, _, _, _, _, _, _, _, _, _}}, info(p, :link))
  defp file_call("File", "readable?", [p]), do: match?({:ok, {:file_info, _, _, a, _, _, _, _, _, _, _, _, _, _}} when a in [:read, :read_write], info(p))
  defp file_call("File", "writable?", [p]), do: match?({:ok, {:file_info, _, _, a, _, _, _, _, _, _, _, _, _, _}} when a in [:write, :read_write], info(p))
  defp file_call("File", "size", [p]), do: stat!(p).size
  defp file_call("File", "size?", [p]), do: (case info(p) do {:ok, {:file_info, s, _, _, _, _, _, _, _, _, _, _, _, _}} when s > 0 -> s; _ -> nil end)
  defp file_call("File", n, [p]) when n in ["zero?", "empty?"], do: match?({:ok, {:file_info, 0, _, _, _, _, _, _, _, _, _, _, _, _}}, info(p))
  defp file_call("File", "mtime", [p]), do: stat!(p).mtime |> NaiveDateTime.from_erl!() |> NaiveDateTime.diff(~N[1970-01-01 00:00:00])
  defp file_call("File", n, [p | _]) when n in ["read", "binread"], do: read!(p)
  defp file_call("File", "readlines", [p | _]), do: p |> read!() |> lines()
  defp file_call("File", n, [p, data | _]) when n in ["write", "binwrite"], do: (write!(p, data); byte_size(data))
  defp file_call("File", "delete", paths), do: (Enum.each(paths, &File.rm!/1); length(paths))
  defp file_call("File", "unlink", paths), do: call("File", "delete", paths)
  defp file_call("File", "rename", [a, b]), do: done(:file.rename(a, b), "rb_file_s_rename - (#{a}, #{b})")
  defp file_call("Dir", "mkdir", [p | _]), do: done(:file.make_dir(p), "dir_s_mkdir - #{p}")
  defp file_call("Dir", n, [p]) when n in ["rmdir", "delete", "unlink"], do: done(:file.del_dir(p), "dir_s_rmdir - #{p}")
  defp file_call("Dir", "pwd", []), do: File.cwd!()
  defp file_call("Dir", "getwd", []), do: File.cwd!()
  defp file_call("Dir", n, [p]) when n in ["exist?", "exists?"], do: match?({:ok, {:file_info, _, :directory, _, _, _, _, _, _, _, _, _, _, _}}, info(p))
  defp file_call("Dir", "entries", [p]), do: [".", ".." | Enum.sort(File.ls!(p))]
  defp file_call("Dir", "children", [p]), do: Enum.sort(File.ls!(p))
  defp file_call("Dir", n, [pat | _]) when n in ["glob", "[]"], do: pat |> List.wrap() |> Enum.flat_map(&Path.wildcard/1) |> Enum.sort()
  defp file_call("Dir", "tmpdir", []), do: System.tmp_dir!()

  defp file_call(c, name, _args), do: RubyError.raise!("NoMethodError", "undefined method '#{name}' for class #{c}")

  defp join([]), do: ""

  defp join(parts) do
    parts
    |> Enum.with_index()
    |> Enum.map_join("/", fn
      {p, 0} -> String.trim_trailing(p, "/") |> then(&if(&1 == "" and p != "", do: "", else: &1))
      {p, _} -> String.trim(p, "/")
    end)
    |> then(&if(&1 == "" and hd(parts) == "/", do: "/", else: &1))
  end

  # Ruby's basename: trailing slashes ignored, "/" stays "/"
  defp basename(p) do
    case String.trim_trailing(p, "/") do
      "" -> if p == "", do: "", else: "/"
      t -> t |> String.split("/") |> List.last()
    end
  end

  defp dirname(p) do
    case p |> String.trim_trailing("/") |> String.split("/") do
      [_] -> if String.starts_with?(p, "/"), do: "/", else: "."
      ["" | _] = parts when length(parts) == 2 -> "/"
      parts -> parts |> Enum.drop(-1) |> Enum.join("/") |> then(&if(&1 == "", do: "/", else: &1))
    end
  end

  # ".bashrc" has no extension; "a.tar.gz" -> ".gz"
  defp extname(p) do
    b = basename(p)

    case String.split(String.trim_leading(b, "."), ".") do
      [_] -> ""
      parts -> if List.last(parts) == "", do: "", else: "." <> List.last(parts)
    end
  end

  defp expand("~" <> rest, _dir), do: Path.expand(System.user_home!() <> rest)
  defp expand(p, dir), do: Path.expand(p, dir)

  # a file's #file_info, asked of the file driver directly (`:raw`): Elixir's
  # File.exists? & co. go through the file server process, a message and a
  # reply each (ActionDispatch::Static asks for a few names a request: ~15 us
  # each that way, ~2 us so)
  defp info(p, kind \\ :file) do
    p = IO.chardata_to_string(p)
    if kind == :link, do: :file.read_link_info(p, [:raw, {:time, :posix}]), else: :file.read_file_info(p, [:raw, {:time, :posix}])
  end

  defp stat!(p) do
    case File.stat(p) do
      {:ok, s} -> s
      {:error, reason} -> errno(reason, p)
    end
  end

  defp read!(p) do
    case File.read(p) do
      {:ok, b} -> b
      {:error, reason} -> errno(reason, p)
    end
  end

  defp write!(p, data) do
    case File.write(p, data) do
      :ok -> :ok
      {:error, reason} -> errno(reason, p)
    end
  end

  defp lines(s), do: s |> String.split(~r/(?<=\n)/) |> Enum.reject(&(&1 == ""))

  defp done(:ok, _), do: 0
  defp done({:error, reason}, at), do: raise_errno(reason, at)

  @doc false
  def errno(reason, p), do: raise_errno(reason, "rb_sysopen - #{p}")

  defp raise_errno(reason, at) do
    cls = "Errno::" <> (reason |> Atom.to_string() |> String.upcase())
    text = %{enoent: "No such file or directory", eacces: "Permission denied", eisdir: "Is a directory", enotdir: "Not a directory", eexist: "File exists", enospc: "No space left on device"}[reason] || "#{reason}"
    RubyError.raise!(cls, "#{text} @ #{at}")
  end
end
