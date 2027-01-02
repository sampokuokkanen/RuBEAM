defmodule RuBEAM.Native.Files do
  @moduledoc """
  `File` and `Dir` class methods: path manipulation (pure) and whole-file
  reads and writes, and the devices `File.open` returns.
  """
  alias RuBEAM.RubyError

  # (the values of File::CREAT & co. in values.ex)
  @append 8
  @creat 512
  @trunc 1024
  @excl 2048

  @doc """
  File.open's mode and permissions, given in order or by name
  (`File.open(p, "w", 0o600)`, `mode: "w", perm: 0o600`)
  """
  def open_args(args) do
    {opts, args} = Enum.split_with(args, &match?({:hash, _}, &1))
    opts = for {:hash, p} <- opts, {{:sym, k}, v} <- p, into: %{}, do: {k, v}
    {Enum.at(args, 0) || opts["mode"] || "r", Enum.at(args, 1) || opts["perm"]}
  end

  @doc """
  Is there surely no file for a request's path (ActionDispatch::FileHandler)? Only for a path of plain names: the top
  one isn't there, nor, if it's the only one, with any of the endings.
  """
  def nothing_for?(root, "/" <> path, endings) when is_binary(root) do
    case top_name(path, path, 0) do
      nil -> false
      {name, :below} -> not there?(root, name)
      {name, :only} -> not Enum.any?(endings, &there?(root, name <> &1))
    end
  end

  def nothing_for?(_, _, _), do: false

  # A name that isn't there isn't asked for again for @missing_for ms: the VM's file calls run on threads of their own, and
  # waking one takes 20-30 us (3 when it's awake). Until then a file that another program adds isn't seen; one that this
  # program makes is (made/1). @names_most names are kept: a client can ask for any.
  @missing_for 100
  @names_most 1_000

  defp there?(root, name) do
    {t, version} = missing()
    now = :erlang.monotonic_time(:millisecond)
    v = :counters.get(version, 1)
    key = {root, name}

    case :ets.lookup(t, key) do
      [{_, ^v, at}] when now - at < @missing_for ->
        false

      _ ->
        gone? = :file.read_file_info(root <> "/" <> name, [:raw]) == {:error, :enoent}

        if gone? do
          if :ets.info(t, :size) >= @names_most, do: :ets.delete_all_objects(t)
          :ets.insert(t, {{root, :binary.copy(name)}, v, now})
        end

        not gone?
    end
  end

  defp missing, do: :persistent_term.get({__MODULE__, :missing}, nil) || RuBEAM.Once.put({__MODULE__, :missing}, {names_table(), :counters.new(1, [])})

  defp names_table do
    me = self()
    spawn(fn -> send(me, {:names, :ets.new(:rubeam_missing_files, [:public, read_concurrency: true])}); Process.sleep(:infinity) end)
    receive do: ({:names, t} -> t)
  end

  @doc "this program has made a file, or renamed one: what wasn't there may be now. Gives x back"
  def made(x) do
    with {_, version} <- :persistent_term.get({__MODULE__, :missing}, nil), do: :counters.add(version, 1, 1)
    x
  end

  defp top_name(<<c, rest::binary>>, path, n) when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in [?_, ?-], do: top_name(rest, path, n + 1)
  defp top_name("", path, n) when n > 0, do: {path, :only}
  defp top_name("/" <> rest, path, n) when n > 0, do: if(plain?(rest, ?/), do: {binary_part(path, 0, n), :below})
  defp top_name(_, _, _), do: nil

  # names with one slash between them, and none after
  defp plain?(<<c, rest::binary>>, _) when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in [?_, ?-], do: plain?(rest, c)
  defp plain?("/" <> rest, before) when before != ?/, do: plain?(rest, ?/)
  defp plain?("", before), do: before != ?/
  defp plain?(_, _), do: false

  @doc "An Erlang file device for File.open (binary; Ruby mode string, or File::WRONLY & co.)"
  def open_device(path, mode, perm) do
    path = path_arg(path)
    made = perm != nil and not File.exists?(path)

    # (made with its permissions before anything is written to it)
    if made and creates?(mode) do
      perm = make!(path, perm)
      device = open_device(path, if(is_integer(mode), do: Bitwise.band(mode, Bitwise.bnot(@excl)), else: mode))
      # (last: one made to be read only is written by who made it)
      done(:file.change_mode(path, perm), path)
      device
    else
      open_device(path, mode)
    end
  end

  defp creates?(mode) when is_integer(mode), do: Bitwise.band(mode, @creat) != 0
  defp creates?(mode), do: String.starts_with?(mode, ["w", "a"])

  # an empty file that only its owner opens; the permissions it's to have, less the umask's. (Erlang can't ask
  # what that is: it's what is missing from 0666 in a file just made. One that
  # hides reading hides running it too)
  defp make!(path, perm) do
    import Bitwise
    write!(path, "")
    hidden = band(0o666, bnot(stat!(path).mode))
    hidden = bor(hidden, bsr(band(hidden, 0o444), 2))
    done(:file.change_mode(path, 0o600), path)
    band(perm, bnot(hidden))
  end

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
    opened = :file.open(path, [:binary | modes])
    if modes != [:read], do: made(nil)

    case opened do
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

  # locks: file => {:ex | :sh, the devices that have it}; waiting: those asking, in order
  defp watch(t, locks \\ %{}, waiting \\ []) do
    {locks, waiting} =
      receive do
        {:watch, dev} ->
          Process.monitor(dev)
          {locks, waiting}

        {:DOWN, _, _, dev, _} ->
          :ets.delete(t, dev)
          {unlock(locks, dev), Enum.reject(waiting, fn {_, d, _, _} -> d == dev end)}

        {:flock, from, dev, :un, _, _} ->
          answer(from, 0)
          {unlock(locks, dev), waiting}

        {:flock, from, dev, kind, file, wait?} ->
          case lock(unlock(locks, dev), dev, kind, file) do
            nil when wait? -> {unlock(locks, dev), waiting ++ [{from, dev, kind, file}]}
            nil -> (answer(from, false); {locks, waiting})
            new -> (answer(from, 0); {new, waiting})
          end
      end

    {locks, waiting} =
      Enum.reduce(waiting, {locks, []}, fn {from, dev, kind, file} = w, {locks, left} ->
        case lock(locks, dev, kind, file) do
          nil -> {locks, left ++ [w]}
          new -> (answer(from, 0); {new, left})
        end
      end)

    watch(t, locks, waiting)
  end

  defp answer({pid, ref}, a), do: send(pid, {ref, a})
  defp unlock(locks, dev), do: for({f, {k, ds}} <- locks, ds = List.delete(ds, dev), ds != [], into: %{}, do: {f, {k, ds}})

  defp lock(locks, dev, kind, file) do
    case locks do
      %{^file => {:sh, ds}} when kind == :sh -> %{locks | file => {:sh, [dev | ds]}}
      %{^file => _} -> nil
      _ -> Map.put(locks, file, {kind, [dev]})
    end
  end

  @doc """
  File#flock: 0, or false for LOCK_NB and a file another has. The locks are this
  program's own (Erlang has no flock): its threads and requests keep out of each
  other's way, but another program doesn't see them.
  """
  def flock(dev, how) do
    import Bitwise
    path = device_path(dev) || RubyError.raise!("IOError", "closed stream")
    st = stat!(path)
    kind = cond do band(how, 8) != 0 -> :un; band(how, 2) != 0 -> :ex; band(how, 1) != 0 -> :sh; true -> raise_errno(:einval, path) end
    ref = make_ref()
    send(:persistent_term.get({__MODULE__, :owner}), {:flock, {self(), ref}, dev, kind, {st.major_device, st.inode}, band(how, 4) == 0})
    receive do: ({^ref, a} -> a)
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

  @doc "in seconds: File.mtime makes a Time of it (shims/time.rb)"
  def mtime(path), do: stat!(path).mtime |> NaiveDateTime.from_erl!() |> NaiveDateTime.diff(~N[1970-01-01 00:00:00])

  @doc "File.x / Dir.x: paths may be Pathnames or String subclasses, as Ruby's to_path / to_str take them"
  def call(c, name, args) do
    with :none <- find(c, name, args), do: RubyError.raise!("NoMethodError", "undefined method '#{name}' for class #{c}")
  end

  @doc "the same, or :none for a method that isn't one of theirs (Object's and Class's)"
  def find(c, name, args), do: file_call(c, name, Enum.map(args, &path_arg/1))

  @doc "File.stat and File.lstat's answers, for File::Stat (shims/file_stat.rb)"
  def stat(path, link?) do
    p = path_arg(path)

    case info(p, if(link?, do: :link, else: :file)) do
      {:ok, {:file_info, size, type, _, atime, mtime, ctime, mode, links, _, _, inode, uid, gid}} ->
        [size, Atom.to_string(type), mode, mtime, atime, ctime, uid, gid, inode, links]

      {:error, e} ->
        raise_errno(e, "rb_file_s_#{if link?, do: "l"}stat - #{p}")
    end
  end

  defp path_arg(%RuBEAM.Obj{ivars: %{"@path": p}}) when is_binary(p), do: p
  defp path_arg(%RuBEAM.Obj{ivars: %{__value__: p}}) when is_binary(p), do: p
  defp path_arg(l) when is_list(l), do: Enum.map(l, &path_arg/1)
  defp path_arg(x), do: x

  defp part(_, 0, _), do: ""
  defp part(data, nil, at), do: binary_part(data, min(at, byte_size(data)), max(byte_size(data) - at, 0))
  defp part(data, _, at) when at >= byte_size(data), do: nil
  defp part(data, size, at), do: binary_part(data, at, min(size, byte_size(data) - at))

  defp lines(data, [], false), do: lines(data)
  defp lines(data, [], true), do: data |> lines() |> Enum.map(&String.replace(&1, ~r/\r?\n\z/, ""))
  defp lines("", _, _), do: []
  defp lines(data, [nil], _), do: [data]

  # (paragraphs: an empty line ends one, and those after it are skipped)
  defp lines(data, [""], chomp?) do
    found = ~r/\n*((?:(?!\n\n).)+(?:\n\n)?)/s |> Regex.scan(data, capture: :all_but_first) |> List.flatten()
    if chomp?, do: Enum.map(found, &String.replace_suffix(&1, "\n\n", "")), else: found
  end

  defp lines(data, [sep], chomp?) when is_binary(sep) do
    parts = :binary.split(data, sep, [:global])
    {ended, [last]} = Enum.split(parts, -1)
    if(chomp?, do: ended, else: Enum.map(ended, &(&1 <> sep))) ++ if(last == "", do: [], else: [last])
  end

  defp lines(_, _, _),
    do: RuBEAM.RubyError.raise!("NotImplementedError", "a limit for the length of a file's lines isn't supported: read the lines, then cut them")

  defp file_call("File", "join", parts), do: parts |> List.flatten() |> join()
  defp file_call("File", "basename", [p]), do: basename(p)
  defp file_call("File", "basename", [p, ".*"]), do: p |> basename() |> Path.rootname()
  defp file_call("File", "basename", [p, suffix]), do: p |> basename() |> String.replace_suffix(suffix, "")
  defp file_call("File", "dirname", [p]), do: dirname(p)
  defp file_call("File", "extname", [p]), do: extname(p)
  defp file_call("File", n, [pattern, p | flags]) when n in ["fnmatch", "fnmatch?"], do: RuBEAM.Native.Fnmatch.match?(pattern, p, List.first(flags) || 0)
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
  # (`mode:` and `encoding:` change nothing here: a String is its bytes)
  defp file_call("File", n, [p | rest]) when n in ["read", "binread"] do
    data = read!(p)

    case Enum.reject(rest, &match?({:hash, _}, &1)) do
      [] -> data
      [size | at] -> part(data, size, List.first(at) || 0)
    end
  end

  defp file_call("File", "readlines", [p | rest]) do
    {opts, given} = Enum.split_with(rest, &match?({:hash, _}, &1))
    chomp? = Enum.any?(opts, fn {:hash, o} -> List.keyfind(o, {:sym, "chomp"}, 0, {nil, nil}) |> elem(1) |> RuBEAM.Values.truthy() end)
    p |> read!() |> lines(given, chomp?)
  end

  defp file_call("File", n, [p, data]) when n in ["write", "binwrite"] do
    data = if is_binary(data), do: data, else: Kernel.to_string(data)
    write!(p, data)
    byte_size(data)
  end

  # (at a place in the file, which keeps the rest; or `mode:`, `perm:`)
  defp file_call("File", n, [p, data | rest]) when n in ["write", "binwrite"] do
    {opts, at} = Enum.split_with(rest, &match?({:hash, _}, &1))
    {mode, perm} = open_args(opts)
    given = Enum.any?(opts, fn {:hash, o} -> List.keymember?(o, {:sym, "mode"}, 0) end)

    dev =
      case at do
        [i] when is_integer(i) -> open_device(p, Bitwise.bor(1, @creat), perm)
        _ -> open_device(p, if(given, do: mode, else: "w"), perm)
      end

    try do
      with [i] when is_integer(i) <- at, do: :file.position(dev, i)
      device_write(dev, data)
    after
      File.close(dev)
    end

    byte_size(data)
  end

  defp file_call("File", "chmod", [mode | paths]) do
    for p <- paths, do: done(:file.change_mode(p, mode), "apply2files - #{p}")
    length(paths)
  end
  defp file_call("File", "delete", paths), do: (Enum.each(paths, &File.rm!/1); length(paths))
  defp file_call("File", "unlink", paths), do: call("File", "delete", paths)
  defp file_call("File", "rename", [a, b]), do: a |> :file.rename(b) |> made() |> done("rb_file_s_rename - (#{a}, #{b})")
  defp file_call("Dir", "mkdir", [p | rest]) do
    opts = case List.last(rest) do {:hash, o} -> o; _ -> [] end
    {_, parents} = List.keyfind(opts, {:sym, "parents"}, 0, {nil, nil})
    if parents in [nil, false], do: mkdir(p), else: (made(File.mkdir_p!(p)); 0)
  end
  defp file_call("Dir", n, [p]) when n in ["rmdir", "delete", "unlink"], do: done(:file.del_dir(p), "dir_s_rmdir - #{p}")
  defp file_call("Dir", "pwd", []), do: File.cwd!()
  defp file_call("Dir", "getwd", []), do: File.cwd!()
  defp file_call("Dir", n, [p]) when n in ["exist?", "exists?"], do: match?({:ok, {:file_info, _, :directory, _, _, _, _, _, _, _, _, _, _, _}}, info(p))
  defp file_call("Dir", "entries", [p]), do: [".", ".." | Enum.sort(File.ls!(p))]
  defp file_call("Dir", "children", [p]), do: Enum.sort(File.ls!(p))
  defp file_call("Dir", "[]", args), do: (case Enum.split_with(args, &match?({:hash, _}, &1)) do {o, pats} -> globs(List.flatten(pats), 0, o) end)
  defp file_call("Dir", "glob", [pat, flags | o]) when is_integer(flags), do: globs(List.wrap(pat), flags, o)
  defp file_call("Dir", "glob", [pat | o]), do: globs(List.wrap(pat), 0, o)
  defp file_call("Dir", "tmpdir", []), do: System.tmp_dir!()
  defp file_call("Dir", "home", []), do: System.user_home!()

  defp file_call(_, _, _), do: :none

  @dotmatch 4

  defp globs(pats, flags, opts) do
    opts = case opts do [{:hash, p}] -> Map.new(p, fn {{:sym, k}, v} -> {k, v} end); [] -> %{} end
    flags = Map.get(opts, "flags", flags)

    # (FNM_EXTGLOB is the braces, which glob always takes)
    if Bitwise.band(flags, Bitwise.bnot(Bitwise.bor(@dotmatch, 16))) != 0,
      do: RubyError.raise!("NotImplementedError", "Dir.glob on RuBEAM takes File::FNM_DOTMATCH and no other flag yet")

    dot? = Bitwise.band(flags, @dotmatch) != 0
    base = case Map.get(opts, "base") do b when b in [nil, ""] -> nil; b -> b end

    paths = Enum.flat_map(pats, fn pat -> pat |> braces() |> Enum.flat_map(&glob(&1, base, dot?)) end)
    if Map.get(opts, "sort", true), do: paths, else: Enum.uniq(paths)
  end

  # Ruby takes the braces first, each alternative a pattern of its own, in
  # order (`Dir["a{.yml,/**/*.yml}"]`): Path.wildcard's can't hold a slash
  defp braces(pat) do
    case upto_brace(pat, "") do
      nil ->
        [pat]

      {pre, rest} ->
        case alternatives(rest, 0, "", []) do
          {alts, post} -> for(a <- alts, p <- braces(pre <> a <> post), do: p)
          # (never closed: a character like any other)
          nil -> [pre <> String.replace(pat |> binary_part(byte_size(pre), byte_size(pat) - byte_size(pre)), ~r/[{}]/, &("\\" <> &1))]
        end
    end
  end

  defp upto_brace(<<?\\, c::utf8, t::binary>>, acc), do: upto_brace(t, <<acc::binary, ?\\, c::utf8>>)
  defp upto_brace(<<?{, t::binary>>, acc), do: {acc, t}
  defp upto_brace(<<c, t::binary>>, acc), do: upto_brace(t, <<acc::binary, c>>)
  defp upto_brace("", _), do: nil

  defp alternatives(<<?\\, c::utf8, t::binary>>, n, a, acc), do: alternatives(t, n, <<a::binary, ?\\, c::utf8>>, acc)
  defp alternatives(<<?}, t::binary>>, 0, a, acc), do: {Enum.reverse([a | acc]), t}
  defp alternatives(<<?,, t::binary>>, 0, a, acc), do: alternatives(t, 0, "", [a | acc])
  defp alternatives(<<c, t::binary>>, n, a, acc) do
    alternatives(t, (case c do ?{ -> n + 1; ?} -> n - 1; _ -> n end), <<a::binary, c>>, acc)
  end
  defp alternatives("", _, _, _), do: nil

  defp glob("", _, _), do: []

  defp glob(pat, base, dot?) do
    root = if base && Path.type(pat) == :relative, do: base |> to_string() |> String.trim_trailing("/") |> Kernel.<>("/"), else: ""
    # (a pattern ending in a slash: directories, and their names do too)
    dirs? = String.ends_with?(pat, "/") and pat != "/"
    parts = if(dirs?, do: String.trim_trailing(pat, "/"), else: pat) |> String.split("/")

    # (`**` looks into directories only as a whole part before a slash)
    last = length(parts) - 1
    parts = parts |> Enum.with_index() |> Enum.map(fn {p, i} -> if p == "**" and i < last, do: p, else: String.replace(p, ~r/\*\*+/, "*") end)

    (escape(root) <> Enum.join(parts, "/"))
    |> Path.wildcard(match_dot: dot?)
    |> Enum.filter(&(not dirs? or File.dir?(&1)))
    # (a directory's names in order, and what's in it before the next)
    |> Enum.sort_by(&String.split(&1, "/"))
    |> Enum.map(&(binary_part(&1, byte_size(root), byte_size(&1) - byte_size(root)) <> if(dirs?, do: "/", else: "")))
  end

  defp escape(path), do: String.replace(path, ~r/[\\*?\[\]{}]/, &("\\" <> &1))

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
    case made(File.write(p, data)) do
      :ok -> :ok
      {:error, reason} -> errno(reason, p)
    end
  end

  defp lines(s), do: s |> String.split(~r/(?<=\n)/) |> Enum.reject(&(&1 == ""))

  defp mkdir(p), do: p |> :file.make_dir() |> made() |> done("dir_s_mkdir - #{p}")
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
