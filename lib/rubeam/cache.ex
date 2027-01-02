defmodule RuBEAM.Cache do
  @moduledoc """
  Compiled programs on disk, so a program (and the libraries it requires) is
  compiled once rather than on every run.

  An entry holds the program's BEAM modules, the compile-time state its run
  needs (the source file table, the compile context for runtime
  `module_eval`, memoized readers) and a manifest: the SHA-256 of every source
  file that went in. A run whose files all still match loads the modules and
  goes straight to running.

  The boot snapshot: modules compiled while the program boots (`module_eval`
  of source text, see RuBEAM.Eval) are kept in the entry too, keyed by
  owner and source, so a later boot loads them instead of compiling. So is the
  module a route set compiles to (RuBEAM.Native.Routes).

  When a file has changed, the program is parsed and its code generated again,
  but a module whose code comes out the same is taken from the old entry
  (`units`: the hash of a class's code => its modules, see
  Compiler.compile_unit). Names in generated code are made for that
  (RuBEAM.Fresh).

  An entry is an index, `<program>-<build>.cache`, and a directory of its
  modules, `<program>-<build>.<unique>.d`, a compressed `.beam` file for each. (Of a
  class with a slim version, that's the `.beam`, and `.whole` has all of it: RuBEAM.Cold.)
  The directory is on the code path, so the VM loads a module when something
  first calls it: a Rails app calls 270 of its 2,000 modules in a boot and two
  pages. RUBEAM_EAGER_LOAD=1 loads them all before the program starts.

  So a running program needs its directory for as long as it runs. One is never
  changed (a new compile makes another; what a boot compiled is added to it), and
  isn't deleted while a process it's marked by is alive (`mark`).

  The program is the entry file, the
  load path and GEM_PATH; the build is every RuBEAM module's md5, Elixir and
  OTP, so a changed compiler never reuses an entry. It generates the code again
  and takes the modules whose code is the same from the program's entries of
  other builds, as after an edit: `unit/3` says what else a module depends on.
  Entries live in $RUBEAM_CACHE_DIR, else ~/.cache/rubeam; the @keep most
  recently used are kept, of @builds builds for a program.
  RUBEAM_NO_CACHE=1 turns the cache off.

  Quick compiles also keep a library's classes for every program (`units/`,
  see `shared/1`).
  """

  @version 8
  # the compile context's file, in an entry's directory
  @ctx "ctx"

  def enabled?, do: System.get_env("RUBEAM_NO_CACHE") in [nil, "", "0"] and not RuBEAM.Compiler.collect?()

  def dir do
    case System.get_env("RUBEAM_CACHE_DIR") do
      d when d not in [nil, ""] -> d
      _ -> Path.join([System.user_home!(), ".cache", "rubeam"])
    end
  end

  @doc "Cache key of a program: its entry (file path or -e source), load path and Gemfile.lock"
  def key(entry, load_path) do
    short({@version, entry, Enum.map(load_path, &Path.expand/1), System.get_env("GEM_PATH"), RuBEAM.Gemfile.digest(), RuBEAM.Gemfile.env(), System.get_env("RUBEAM_SCHEMA_CACHE"), RuBEAM.Cold.chosen()} |> then(&if(RuBEAM.Compiler.quick?(), do: {&1, :quick}, else: &1))) <> "-" <> short(build_id())
  end

  # (md5, built in: crypto's NIF took 9 ms to load, for a program that may need
  # no crypto at all)
  defp short(term), do: :erlang.md5(:erlang.term_to_binary(term)) |> Base.encode16(case: :lower) |> binary_part(0, 24)

  defp program(key), do: key |> String.split("-") |> hd()

  @doc """
  The main module name for a cached program: every build's, or no class's code
  (which names its modules) would be the same in two
  """
  def main_module(key), do: Module.concat([RuBEAM.Prog, if(RuBEAM.Compiler.quick?(), do: "Quick", else: "C" <> program(key))])

  # --- classes that programs share --------------------------------------------
  # A quick compile's classes, by the hash of their code (unit/3), for every program:
  # those of ActiveRecord are the same in each that loads it (Compiler.listed), and
  # were compiled again for each. One file a class: `units/<hash>`.
  @doc "The modules any program's compile made of a unit, or nil"
  def shared(unit) do
    p = shared_path(unit)

    with {:ok, bin} <- File.read(p) do
      _ = File.touch(p)
      for {m, b} <- :erlang.binary_to_term(bin), do: {m, :zlib.gunzip(b)}
    else
      _ -> nil
    end
  rescue
    _ -> nil
  end

  @doc "Keeps what a unit compiled to for the other programs"
  def share(unit, beams) do
    p = shared_path(unit)
    File.mkdir_p!(Path.dirname(p))
    put_file(p, :erlang.term_to_binary(for {m, b} <- beams, do: {m, :zlib.gzip(strip(b))}))
  rescue
    _ -> :ok
  end

  # The most recently used are kept, up to this many bytes (all the Rails scripts' are
  # 322 MB). A program has copies of its own, so none that runs needs them. Looking at each
  # file's size takes a moment: once an hour, and after a compile, which takes longer.
  @units_kept 1_000_000_000
  @doc false
  def prune_units(kept \\ @units_kept) do
    d = Path.join(dir(), "units")
    stamp = Path.join(dir(), "units-pruned")

    if kept != @units_kept or System.os_time(:second) - mtime(stamp) > 3600 do
      _ = File.touch(stamp)

      sized = for f <- ls(d), p = Path.join(d, f), {:ok, st} <- [File.stat(p, time: :posix)], do: {st.mtime, st.size, p}

      sized
      |> Enum.sort(:desc)
      |> Enum.reduce(0, fn {_, size, p}, sum ->
        if sum + size > kept, do: File.rm(p)
        sum + size
      end)
    end

    :ok
  end

  defp shared_path(unit), do: Path.join([dir(), "units", Base.encode16(unit, case: :lower)])

  @doc """
  The hash of a module's code and of all that what it compiles to depends on
  besides: RuBEAM's structs, which Elixir expands in it, the compiler's
  options, Elixir and OTP. The runtime isn't part of it: its functions are
  called when the module runs, and its macros would need a `require`, which
  generated code has none of (one that gets it needs that module's md5 here).
  """
  def unit(quoted, file, opts), do: :crypto.hash(:sha256, :erlang.term_to_binary({expanded(), file, opts, quoted}, [:deterministic]))

  defp expanded do
    with nil <- :persistent_term.get(:rubeam_expanded, nil) do
      # (not the compiler's own: no generated code has one, and it changes often)
      structs = for m <- Enum.sort(modules()) -- [RuBEAM.Compiler.Ctx], Code.ensure_loaded?(m), function_exported?(m, :__struct__, 0), do: m.__struct__()
      id = :crypto.hash(:sha256, :erlang.term_to_binary({toolchain(), structs}, [:deterministic]))
      :persistent_term.put(:rubeam_expanded, id)
      id
    end
  end

  defp toolchain do
    _ = Application.load(:compiler)
    # (not system_version: it names the number of cores, and a program compiled on
    # one machine, for an image say, was compiled again on a smaller one)
    {System.build_info(), :erlang.system_info(:otp_release), :erlang.system_info(:version), Application.spec(:compiler, :vsn), System.get_env("ERL_COMPILER_OPTIONS")}
  end

  defp modules do
    _ = Application.load(:rubeam)

    case :application.get_key(:rubeam, :modules) do
      {:ok, ms} -> ms
      _ -> []
    end
  end

  defp build_id do
    case :persistent_term.get(:rubeam_build_id, nil) do
      nil ->
        id = :erlang.md5(:erlang.term_to_binary({code_id(), toolchain(), RuBEAM.Native.on_disk()}))
        :persistent_term.put(:rubeam_build_id, id)
        id

      id ->
        id
    end
  end

  # RuBEAM's own code: when running as an escript, its zip's central
  # directory, which has each module's CRC and size; else each module's md5,
  # which loads every module (142 ms of the 380 an empty program took)
  defp code_id do
    with name when is_list(name) <- escript_name(),
         dir when is_binary(dir) <- zip_directory(name) do
      {:escript, :erlang.md5(entries(dir, []))}
    else
      # (not CoreChanged.Mains: its code is replaced when a program changes a core
      # class, and what replaces it is in CoreChanged)
      _ -> Enum.map(Enum.sort(modules() -- [RuBEAM.CoreChanged.Mains]), & &1.module_info(:md5))
    end
  end

  # each file's name, CRC and size, not its time: a build of the same code is
  # the same build
  defp entries(<<0x50, 0x4B, 1, 2, _::binary-size(12), crc::binary-size(4), _csize::binary-size(4), usize::binary-size(4),
                 nlen::little-16, elen::little-16, clen::little-16, _::binary-size(12), name::binary-size(nlen), _::binary-size(elen),
                 _::binary-size(clen), rest::binary>>, acc),
       do: entries(rest, [name, crc, usize | acc])

  defp entries(_, acc), do: acc

  # (the end-of-directory record is the file's last 22 bytes: an escript's zip
  # has no comment)
  defp zip_directory(name) do
    with {:ok, f} <- :file.open(name, [:read, :binary, :raw]) do
      try do
        with {:ok, eof} <- :file.position(f, :eof),
             {:ok, <<0x50, 0x4B, 5, 6, _::binary-size(8), size::little-32, offset::little-32, 0::16>>} <- :file.pread(f, eof - 22, 22),
             {:ok, dir} <- :file.pread(f, eof - 22 - size, size),
             true <- offset < eof,
             do: dir,
             else: (_ -> nil)
      after
        :file.close(f)
      end
    else
      _ -> nil
    end
  end

  defp escript_name do
    :escript.script_name()
  rescue
    _ -> nil
  end

  defp path(key), do: Path.join(dir(), key <> ".cache")

  @doc "Whether load/1 would find the program, without loading it."
  def ready?(key) do
    with %{version: @version} = e <- index(path(key)),
         true <- Enum.all?(e.files, fn {p, h} -> file_hash(p) == h end),
         true <- Enum.all?(e.env, fn {name, v} -> System.get_env(name) == v end),
         true <- Enum.all?(e.globs, fn {g, h} -> glob_hash(Path.wildcard(g)) == h end),
         do: File.exists?(Path.join([dir(), e.dir, @ctx])),
         else: (_ -> false)
  end

  @doc "Whether there's an entry for the program, but something changed as it was compiled"
  def stale?(key), do: match?(%{version: @version}, index(path(key))) and not ready?(key)

  @doc """
  Readies a cached program when every source file still matches.
  Returns {:ok, main} or :miss, which leaves what can be used again of the
  program's entries (its files changed, or another build made them) for the
  compiler: :rubeam_last_units, and eval_unit/2 for what the boot compiles.
  """
  def load(key) do
    Process.put(:rubeam_last_units, %{})
    Process.put({__MODULE__, :read}, %{})

    with %{version: @version} = e <- index(path(key)),
         true <- Enum.all?(e.files, fn {p, h} -> file_hash(p) == h end),
         true <- Enum.all?(e.env, fn {name, v} -> System.get_env(name) == v end),
         true <- Enum.all?(e.globs, fn {g, h} -> glob_hash(Path.wildcard(g)) == h end),
         d = Path.join(dir(), e.dir),
         :ok <- mark(d),
         # (again: it may have been pruned before it was marked)
         true <- File.exists?(Path.join(d, @ctx)),
         beams when beams != nil <- read(d, now(e.mods ++ Enum.flat_map(Map.values(e.evals), & &1.mods))) do
      Process.delete(:rubeam_last_units)
      load_beams(beams)
      on_path(e.main, d)

      :persistent_term.put(:rubeam_files, e.file_table)
      # (decoded when something asks: see ctx/1)
      :persistent_term.put({:rubeam_ctx_packed, e.main}, Path.join(d, @ctx))
      :persistent_term.put({:rubeam_own_methods, e.main}, e.own_methods)
      :persistent_term.put({:rubeam_memo_readers, e.main}, e.memo)
      :persistent_term.put({:rubeam_eval_cache, e.main}, e.evals)
      main = e.main
      # the decoded entry (megabytes) mustn't stay on
      # this process's heap: every persistent_term update GCs the heap
      Process.put({__MODULE__, :entry}, key)
      # most recently used first when pruning
      _ = File.touch(path(key))
      :erlang.garbage_collect()
      {:ok, main}
    else
      _ ->
        reusable(key)
        :miss
    end
  end

  # What's loaded before the program starts: a module with a file of another name,
  # which the VM wouldn't find by its own, and one that's loaded already, an
  # earlier run's in this VM.
  defp now(mods) do
    all? = eager?()
    # (a class whose slim or whole version has a file of another name is loaded whole:
    # neither the VM nor whole/2 would find it, but maybe another class's)
    odd = for {k, file} <- mods, m = with({:slim, m} <- k, do: m), file != file_name(m) and file != whole_name(m), into: MapSet.new(), do: m
    # (the profiler counts the calls of the modules that are loaded: the whole ones)
    slim = if all? and not profiled?(), do: for({{:slim, m}, _} <- mods, m not in odd, into: MapSet.new(), do: m), else: MapSet.new()

    Enum.flat_map(mods, fn
      {{:slim, m}, file} -> if m in slim and not :erlang.module_loaded(m), do: [{m, file}], else: []
      {m, _} = x ->
        cond do
          :erlang.module_loaded(m) -> [x]
          m in slim -> []
          all? or m in odd -> [x]
          true -> []
        end
    end)
  end

  defp eager?, do: System.get_env("RUBEAM_EAGER_LOAD") not in [nil, "", "0"] or profiled?()
  # (one that only samples can do with those a run loads itself; a very big app's don't fit in the VM all at once)
  defp profiled?, do: System.get_env("RUBEAM_PROFILE") != nil and Enum.any?(~w(CALLS CALLERS MEMORY SITES), &System.get_env("RUBEAM_PROFILE_" <> &1))

  # (this VM's last run of the program had another directory)
  defp on_path(main, d) do
    key = {:rubeam_code_dir, main}
    if was = :persistent_term.get(key, nil), do: :code.del_path(String.to_charlist(was))
    true = :code.add_patha(String.to_charlist(d))
    :persistent_term.put(key, d)
  end

  defp reusable(key) do
    {units, evals} =
      for p <- Enum.reverse(entries(program(key))), %{version: @version} = e <- [index(p)], d = Path.join(dir(), e.dir), mark(d) == :ok, reduce: {%{}, %{}} do
        {units, evals} ->
          files = Map.new(e.mods)

          {Map.merge(units, Map.new(e.units, fn {unit, mods} -> {unit, {d, Enum.map(mods, &{&1, Map.fetch!(files, &1)})}} end)),
           Map.merge(evals, for({_, %{unit: unit, mods: mods}} <- e.evals, into: %{}, do: {unit, {d, mods}}))}
      end

    Process.put(:rubeam_last_units, units)
    :persistent_term.put({:rubeam_last_evals, main_module(key)}, evals)
  end

  @doc "The modules an earlier compile made of a unit, from :rubeam_last_units; or nil"
  def unit_beams(units, unit) do
    with {d, mods} <- units[unit], do: read(d, mods)
  end

  @doc "The modules an earlier compile made of a module_eval's very same code, or nil"
  def eval_unit(main, unit), do: unit_beams(:persistent_term.get({:rubeam_last_evals, main}, %{}), unit)

  # --- an entry's directory --------------------------------------------------
  # nil when one is missing
  defp read(d, mods) do
    beams =
      mods
      |> Task.async_stream(fn {m, file} -> {m, File.read(Path.join(d, file))} end, max_concurrency: System.schedulers_online(), ordered: true, timeout: :infinity)
      |> Enum.map(fn {:ok, {m, {:ok, bin}}} -> {m, :zlib.gunzip(bin)}; _ -> nil end)

    if nil not in beams, do: beams
  end

  # A class with a slim version (RuBEAM.Cold) has that under its own name, for the VM
  # to find, and the whole one beside it.
  defp file_name({:slim, m}), do: file_name(m)
  defp file_name(m), do: "#{m}.beam"
  defp whole_name(m), do: "#{m}.whole"

  @doc "The whole of a class whose slim version is loaded"
  def whole(main, mod) do
    with d when d != nil <- :persistent_term.get({:rubeam_code_dir, main}, nil),
         {:ok, bin} <- File.read(Path.join(d, whole_name(mod))),
         do: {:ok, :zlib.gunzip(bin)}
  end

  @doc """
  A slim class had to be loaded whole, for a method it was compiled without: the
  program's next runs load it whole, and its next compile knows of the method.
  """
  def missed(main, mod, method) do
    d = :persistent_term.get({:rubeam_code_dir, main})
    tmp = Path.join(d, "tmp-#{System.pid()}-#{System.unique_integer([:positive])}")
    with :ok <- File.ln(Path.join(d, whole_name(mod)), tmp), do: File.rename(tmp, Path.join(d, file_name(mod)))
    _ = File.write(misses_path(main), "#{RuBEAM.Cold.class(mod)} #{method}\n", [:append])
    :ok
  end

  @doc "What missed/3 wrote"
  def misses(main) do
    case File.read(misses_path(main)) do
      {:ok, text} -> text
      _ -> ""
    end
  end

  defp misses_path(main), do: Path.join(dir(), "#{main |> Atom.to_string() |> String.split(".") |> List.last()}.used")

  # Writes modules to a directory; [{module, its file}]. The VM looks for one in
  # `<name>.beam`: a name that can't be a file's, or is another's but for its
  # case (the same file on a Mac), gets a file of another name.
  defp write_beams(d, beams) do
    there = for f <- File.ls!(d), into: MapSet.new(), do: String.downcase(f)
    slim = for {{:slim, m}, _} <- beams, into: MapSet.new(), do: m

    {named, _} =
      Enum.map_reduce(beams, there, fn {m, b}, there ->
        name = if m in slim, do: whole_name(m), else: file_name(m)
        low = String.downcase(name)
        ok? = byte_size(name) <= 255 and not String.contains?(name, ["/", "\0"]) and low not in there
        file = if ok?, do: name, else: "other-" <> (:crypto.hash(:sha256, name) |> Base.encode16(case: :lower) |> binary_part(0, 32))
        {{m, file, b}, MapSet.put(there, low)}
      end)

    named
    |> Task.async_stream(fn {m, file, b} ->
      # (raised by the caller, which rescues it: raised here it would end the
      # caller too, and with it a program that only can't be cached)
      try do
        put_file(Path.join(d, file), :zlib.gzip(strip(b)))
        {m, file}
      rescue
        e in File.Error -> e
        e in File.RenameError -> e
      end
    end, max_concurrency: System.schedulers_online(), ordered: true, timeout: :infinity)
    |> Enum.map(fn {:ok, {_, _} = x} -> x; {:ok, e} -> raise(e) end)
  end

  # (what Elixir's type checker and docs read of a module, a tenth of its size)
  defp strip(beam) do
    {:ok, _, chunks} = :beam_lib.all_chunks(beam)
    {:ok, out} = :beam_lib.build_module(for {k, _} = c <- chunks, k not in [~c"ExCk", ~c"Docs"], do: c)
    out
  end

  defp put_file(path, data) do
    tmp = path |> Path.dirname() |> Path.join("tmp-#{System.pid()}-#{System.unique_integer([:positive])}")
    File.write!(tmp, data)
    File.rename!(tmp, path)
  end

  # `<directory>/running/<host>.<n>`: OS process n runs a program from it. (The
  # host: containers may share a cache, and each one's first process is 1.)
  defp mark(d) do
    dir = Path.join(d, "running")
    _ = File.mkdir(dir)
    # (a server stopped by a signal leaves its mark)
    if length(ls(dir)) > 20, do: running(d)
    File.write(Path.join(dir, me()), "")
  end

  defp me, do: "#{host()}.#{System.pid()}"

  defp host do
    {:ok, h} = :inet.gethostname()
    :erlang.md5(h) |> Base.encode16(case: :lower) |> binary_part(0, 12)
  end

  @doc "The program has run: its directory may be deleted"
  def done(main) do
    if d = :persistent_term.get({:rubeam_code_dir, main}, nil), do: File.rm(Path.join([d, "running", me()]))
    :ok
  end

  # The other processes that run from a directory. The marks of those that are
  # gone are deleted: on this host, those `ps` doesn't know; of another, those a
  # week old.
  defp running(d) do
    dir = Path.join(d, "running")
    {here, other} = dir |> ls() |> List.delete(me()) |> Enum.split_with(&String.starts_with?(&1, host() <> "."))
    alive = alive(here) ++ Enum.filter(other, &(System.os_time(:second) - mtime(Path.join(dir, &1)) < 7 * 86400))
    for m <- (here ++ other) -- alive, do: File.rm(Path.join(dir, m))
    alive
  end

  defp alive([]), do: []

  # (this process is asked for too: a ps that doesn't find it can't tell)
  defp alive(marks) do
    pid = fn m -> m |> String.split(".") |> List.last() end
    {out, _} = System.cmd("ps", ["-o", "pid=", "-p", Enum.map_join([me() | marks], ",", pid)], stderr_to_stdout: true)
    found = String.split(out)
    if System.pid() in found, do: Enum.filter(marks, &(pid.(&1) in found)), else: marks
  rescue
    _ -> marks
  end

  defp ls(d) do
    case File.ls(d) do
      {:ok, fs} -> fs
      _ -> []
    end
  end

  @doc """
  The program's compile context, or nil. Only code compiled at run time needs
  it, and a boot whose module_evals are all in the entry compiles none: over a
  hundred megabytes, so it's read when it's asked for, and a server lets go of it
  again (forget_ctx/4).
  """
  def ctx(main) do
    with nil <- :persistent_term.get({:rubeam_ctx, main}, nil),
         packed when packed != nil <- :persistent_term.get({:rubeam_ctx_packed, main}, nil) do
      # in a process of its own: left on this one's heap, it would be scanned at
      # every change of a persistent term, which a boot makes thousands of
      Task.await(Task.async(fn -> :persistent_term.put({:rubeam_ctx, main}, packed |> File.read!() |> :erlang.binary_to_term()) end), :infinity)
      :persistent_term.get({:rubeam_ctx, main})
    end
  end

  @doc """
  `fun` with the compile context, which stays while it runs, and in a request
  until that ends. (When a persistent term goes, a process that refers to any part
  of it, a name even, gets room for all of it on its heap. 150 MB is more than
  a request may have, so it would be killed.)
  """
  def with_ctx(main, fun) do
    ctx =
      RuBEAM.Native.Lock.with_lock(:rubeam_ctx, fn ->
        :ets.insert(table(:rubeam_ctx_users), {self()})
        ctx(main)
      end)

    # (what the compiler asks of all the program's classes is answered once)
    before = :erlang.put(:rubeam_answers, {table(:rubeam_ctx_answers), main})

    try do
      fun.(ctx)
    after
      if before == :undefined, do: :erlang.erase(:rubeam_answers), else: :erlang.put(:rubeam_answers, before)
      if not heap_limit?(), do: :ets.delete(table(:rubeam_ctx_users), self())
    end
  end

  @doc "All the method names of the compiled program, and those that end in !"
  def ctx_names(main, ctx) do
    with nil <- :persistent_term.get({:rubeam_ctx_names, main}, nil) do
      names = MapSet.new(RuBEAM.Compiler.defined_names(ctx.classes, %{}))
      found = {names, names |> MapSet.filter(&String.ends_with?(&1, "!")) |> MapSet.union(MapSet.new(RuBEAM.Compiler.reader_names(ctx.classes)))}
      :persistent_term.put({:rubeam_ctx_names, main}, found)
      found
    end
  end

  # (under the lock that a compile takes to get the context)
  defp drop_ctx(main) do
    for key <- [:rubeam_ctx, :rubeam_ctx_names], do: :persistent_term.erase({key, main})
    :ets.match_delete(table(:rubeam_ctx_answers), {{main, :_}, :_})
  end

  defp heap_limit?, do: match?({_, %{size: n}} when n > 0, Process.info(self(), :max_heap_size))

  defp ctx_used? do
    users = table(:rubeam_ctx_users)
    for {pid} <- :ets.tab2list(users), not Process.alive?(pid), do: :ets.delete(users, pid)
    :ets.info(users, :size) > 0
  end

  # Preparing a module (the costly part of loading) runs in parallel, then a
  # batch is committed at once: ~5x faster than load_binary one by one through
  # the code server. (Not all in one batch: what preparing takes is freed, but
  # the process stays as big as it was at its peak: 700 MB for a Rails app.
  # RUBEAM_LOW_MEMORY=1 loads fewer at a time, so it peaks lower and boots later.)
  @batch 64
  @low_memory {8, 4}

  def load_beams(beams) do
    beams = Enum.reject(beams, &match?({{:slim, _}, _}, &1))
    {batch, loaders} = if System.get_env("RUBEAM_LOW_MEMORY") in [nil, "", "0"], do: {@batch, System.schedulers_online()}, else: @low_memory
    beams |> Enum.chunk_every(batch) |> Enum.each(&load_batch(&1, loaders))
  end

  defp load_batch(beams, loaders) do
    prepared =
      beams
      |> Task.async_stream(fn {m, b} -> :erlang.prepare_loading(m, b) end,
        max_concurrency: loaders, ordered: true, timeout: :infinity)
      |> Enum.map(fn {:ok, p} -> p end)

    if Enum.any?(prepared, &match?({:error, _}, &1)) or :erlang.finish_loading(prepared) != :ok do
      for {m, b} <- beams, do: {:module, ^m} = :code.load_binary(m, ~c"#{m}", b)
    end
  end

  @doc "Saves the program just compiled (its modules were collected while compiling)"
  def store(key, main, entry \\ nil) do
    files = :persistent_term.get(:rubeam_files, %{})
    # the entry file isn't in the loader's table (it's index 0)
    sources = Enum.uniq((for {p, i} <- files, is_binary(p), is_integer(i), do: p) ++ (for {:file, p} <- [entry], do: p) ++ (Process.get(:rubeam_extra_sources) || []))

    e = %{
      version: @version,
      main: main,
      units: Process.get(:rubeam_units, []),
      file_table: files,
      files: as_read(sources),
      globs: Process.delete(:rubeam_globs) || %{},
      # (`require_relative ENV["X"] == "1" ? "a" : "b"`: what was chosen by)
      env: Process.delete(:rubeam_env_asked) || %{},
      own_methods: :persistent_term.get({:rubeam_own_methods, main}),
      memo: :persistent_term.get({:rubeam_memo_readers, main}, %{}),
      evals: %{}
    }

    beams = Process.delete(:rubeam_beams) || []
    Process.delete(:rubeam_units)
    :persistent_term.put({:rubeam_eval_cache, main}, %{})
    Process.put({__MODULE__, :entry}, key)

    name = "#{key}.#{System.os_time(:microsecond)}#{System.pid()}.d"
    d = Path.join(dir(), name)

    try do
      # (marked before it has its name: another program's prune deletes a
      # directory that has no index yet and no mark)
      new = Path.join(dir(), "new-#{name}") |> String.trim_trailing(".d")
      File.mkdir_p!(new)
      :ok = mark(new)
      File.rename!(new, d)
      mods = write_beams(d, beams)
      put_file(Path.join(d, @ctx), :erlang.term_to_binary(:persistent_term.get({:rubeam_ctx, main}), compressed: 1))
      :persistent_term.put({:rubeam_ctx_packed, main}, Path.join(d, @ctx))
      write(key, Map.merge(e, %{dir: name, mods: mods}))
      on_path(main, d)
      prune(key, name)
      # (as when it's started from the cache: those the VM wouldn't find by their name)
      if Process.get(:rubeam_unloaded), do: d |> read(now(mods)) |> load_beams()
      Process.delete(:rubeam_unloaded)
    rescue
      _ ->
        File.rm_rf(d)
        # (a big program's classes were to be loaded from here)
        if Process.delete(:rubeam_unloaded), do: load_beams(Enum.reject(beams, fn {m, _} -> is_atom(m) and :erlang.module_loaded(m) end))
    end

    :ok
  end

  @doc "After a run, or when its server starts: adds the modules its boot compiled to the entry"
  def store_evals(main, key \\ Process.get({__MODULE__, :entry})) do
    new = for {{^main, k}, ev} <- :ets.tab2list(table(:rubeam_eval_new)), into: %{}, do: {k, ev}

    with true <- is_binary(key) and new != %{},
         %{version: @version} = e <- index(path(key)) do
      for {k, _} <- new, do: :ets.delete(table(:rubeam_eval_new), {main, k})

      try do
        d = Path.join(dir(), e.dir)
        had = for {_, %{mods: mods}} <- e.evals, {m, _} = x <- mods, into: %{}, do: {m, x}
        files = d |> write_beams(for({_, ev} <- new, {m, _} = b <- ev.beams, not is_map_key(had, m), do: b) |> Enum.uniq_by(&elem(&1, 0))) |> Map.new(&{elem(&1, 0), &1}) |> Map.merge(had)
        new = Map.new(new, fn {k, ev} -> {k, ev |> Map.delete(:beams) |> Map.put(:mods, Enum.map(ev.beams, &Map.fetch!(files, elem(&1, 0))))} end)
        write(key, %{e | evals: Map.merge(e.evals, new)})
      rescue
        _ -> :ok
      end
    else
      _ -> :ok
    end
  end

  # An app that evals a new string in each request would add to the entry for ever
  @most_served 1000

  @doc """
  A server's first requests compile too: Rails defines a model's attribute methods
  when one is first used. They join the entry once nothing new has been
  compiled for a while, so that the next server's first request finds them.
  """
  def store_served(main, every \\ 2000) do
    if key = Process.get({__MODULE__, :entry}) do
      # (made here: of two processes that make a table at once, one waits up to 250 ms)
      for t <- [:rubeam_eval_run, :rubeam_eval_new, :rubeam_ctx_users, :rubeam_ctx_answers], do: table(t)

      spawn(fn ->
        spawn_link(fn -> forget_ctx(main, every, 0, nil) end)
        store_served(main, key, every, 0, 0)
      end)
    end
  end

  defp store_served(main, key, every, last, stored) do
    Process.sleep(every)
    n = :ets.select_count(table(:rubeam_eval_new), [{{{main, :_}, :_}, [], [true]}])

    cond do
      n == 0 or n != last -> store_served(main, key, every, n, stored)
      stored + n > @most_served -> :ok
      true -> (store_evals(main, key); store_served(main, key, every, 0, stored + n))
    end
  end

  # The context those were compiled with (ctx/1) is 150 MB for a Rails app, and most
  # servers never need it again: it goes once nothing has been compiled for five
  # rounds, and no request that compiled is still running. A later compile reads it back from the
  # entry. (The VM can give the memory back because +MIsbct, in mix.exs, has it in
  # a carrier of its own.)
  @quiet_rounds 5

  defp forget_ctx(main, every, quiet, last) do
    Process.sleep(every)
    ran = :ets.info(run_table(), :size)

    cond do
      ran != last or not ctx?(main) or ctx_used?() -> forget_ctx(main, every, 0, ran)
      quiet + 1 < @quiet_rounds -> forget_ctx(main, every, quiet + 1, ran)
      true ->
        RuBEAM.Native.Lock.with_lock(:rubeam_ctx, fn -> if not ctx_used?(), do: drop_ctx(main) end)
        forget_ctx(main, every, 0, ran)
    end
  end

  # in memory, and on disk to be read again
  defp ctx?(main) do
    packed = :persistent_term.get({:rubeam_ctx_packed, main}, nil)
    :persistent_term.get({:rubeam_ctx, main}, nil) != nil and packed != nil and File.exists?(packed)
  end

  @doc "A module_eval compiled at an earlier boot: {mod, entries} or nil"
  def eval_hit(main, ekey) do
    :persistent_term.get({:rubeam_eval_cache, main}, %{})[ekey] || ran(main, ekey)
  end

  # Compiled earlier in this run: its module is loaded, in every process. (A
  # template compiled as a request rendered it was compiled again by every
  # request, 80 ms each: the cache above is what an earlier boot compiled.)
  defp ran(main, ekey) do
    case :ets.lookup(run_table(), {main, ekey}) do
      [{_, entries}] -> %{entries: entries}
      [] -> nil
    end
  end

  # (a table, not a persistent_term: Rails boots by eval'ing thousands of
  # strings, and each put of a persistent_term makes the VM scan every process)
  defp run_table, do: table(:rubeam_eval_run)

  defp table(name) do
    case :persistent_term.get(name, nil) do
      nil -> :global.trans({name, self()}, fn -> :persistent_term.get(name, nil) || start_table(name) end)
      t -> t
    end
  end

  defp start_table(name) do
    me = self()

    spawn(fn ->
      send(me, {name, :ets.new(name, [:set, :public, read_concurrency: true])})
      receive do: (:never -> :ok)
    end)

    t = receive do: ({^name, t} -> t)
    :persistent_term.put(name, t)
    t
  end

  @doc "Records a module_eval compiled now: for the rest of the run, and for later runs when the program is cached"
  def eval_compiled(main, ekey, beams, entries, unit \\ nil) do
    :ets.insert(run_table(), {{main, ekey}, entries})

    if :persistent_term.get({:rubeam_eval_cache, main}, nil) != nil do
      # (a table as well: one map of them all was copied for each)
      :ets.insert(table(:rubeam_eval_new), {{main, ekey}, if(unit, do: %{beams: beams, entries: entries, unit: unit}, else: %{beams: beams, entries: entries})})
    end
  end

  @doc """
  Records a module made as the program runs that isn't a module_eval's (the
  routes'), under a name that says what's in it: whoever would make it looks for
  a module of that name first.
  """
  def compiled(mod, beams) do
    if main = :persistent_term.get(:rubeam_cached_main, nil), do: eval_compiled(main, {:module, mod}, beams, [])
  end

  # an anonymous module (`#<Module:0x…>`) gets a new name every boot
  def eval_key(owner, src, file, line) do
    owner = if is_binary(owner) and String.starts_with?(owner, "#<"), do: :anonymous, else: owner
    :crypto.hash(:sha256, :erlang.term_to_binary({owner, src, file, line}))
  end

  defp write(key, e), do: put_file(path(key), :erlang.term_to_binary(e, compressed: 1))

  # Two builds of a program: the last one's modules are what a new build starts
  # from, and comparing two builds goes back and forth. (Twice the Rails scripts
  # fit in @keep: running them all with a new build finds the old one's.)
  @builds 2
  # RUBEAM_CACHE_KEEP=<n>: for a cache of more programs (test/spec/run.rb)
  @keep 80
  defp keep, do: String.to_integer(System.get_env("RUBEAM_CACHE_KEEP") || "#{@keep}")

  # (the entry just written is kept whatever the clock, which counts seconds, says)
  defp prune(key, name) do
    # (this process's own mark doesn't keep a directory: the texts that the boot is about to take
    # from the last entry's do. The next compile deletes it)
    wanted = for {_, {d, _}} <- :persistent_term.get({:rubeam_last_evals, main_module(key)}, %{}), into: MapSet.new(), do: d
    new = path(key)
    old = Enum.drop(entries(program(key)) -- [new], @builds - 1)
    Enum.each(old ++ Enum.drop(entries("") -- [new | old], keep() - 1), &File.rm/1)

    # (what a program's slim classes missed goes with its last index)
    for f <- ls(dir()), String.ends_with?(f, ".used"), "C" <> p = Path.rootname(f), entries(p) == [], do: File.rm(Path.join(dir(), f))

    # the directories of no index, and the ones this program's index had before
    # (one another process is writing is marked by it)
    for "" <> d <- ls(dir()), String.ends_with?(d, ".d"), d != name,
        k = d |> String.split(".") |> hd(),
        k == key or not File.exists?(path(k)),
        full = Path.join(dir(), d),
        full not in wanted,
        running(full) == [],
        do: File.rm_rf(full)

    prune_units()
  end

  # the most recently used first
  defp entries(program), do: dir() |> Path.join(program <> "*.cache") |> Path.wildcard() |> Enum.sort_by(&(-mtime(&1)))

  defp mtime(p) do
    case File.stat(p, time: :posix) do
      {:ok, st} -> st.mtime
      _ -> 0
    end
  end

  defp index(p) do
    with {:ok, bin} <- File.read(p), do: :erlang.binary_to_term(bin)
  rescue
    _ -> nil
  end

  @doc "Path.wildcard for the application's folders: a file added to one compiles the program again"
  def glob(pattern) do
    found = Path.wildcard(pattern)
    Process.put(:rubeam_globs, Map.put(Process.get(:rubeam_globs, %{}), pattern, glob_hash(found)))
    found
  end

  @doc "What matches these patterns was looked at: when that changes, the program is compiled again"
  def watch(patterns) do
    for p <- patterns, not is_map_key(Process.get(:rubeam_globs, %{}), p), do: glob(p)
    :ok
  end

  defp glob_hash(paths), do: paths |> Enum.sort() |> :erlang.term_to_binary() |> :erlang.md5()

  @doc """
  A source's text, its hash noted for the entry: the file may be another one by the time the program is compiled and
  stored, and the next run has to see that it changed.
  """
  def read_source(path) do
    with {:ok, src} <- :file.read_file(path, [:raw]) do
      read = Process.get({__MODULE__, :read}, %{})
      h = :erlang.md5(src)
      # (read twice, and edited between: a hash that no file has)
      Process.put({__MODULE__, :read}, Map.update(read, Path.expand(path), h, &if(&1 == h, do: h, else: :changed)))
      {:ok, src}
    end
  end

  def read_source!(path) do
    case read_source(path) do
      {:ok, src} -> src
      {:error, reason} -> raise File.Error, reason: reason, action: "read file", path: path
    end
  end

  @doc "path -> hash, of these sources: as they were read, or as they are now if they weren't (a patch is compiled in their place)"
  def as_read(sources) do
    read = Process.delete({__MODULE__, :read}) || %{}
    for p <- sources, h = read[Path.expand(p)] || file_hash(p), into: %{}, do: {p, h}
  end

  # (whether a source changed: md5 is built in, crypto a NIF to load)
  defp file_hash(p) do
    case File.read(p) do
      {:ok, b} -> :erlang.md5(b)
      _ -> nil
    end
  end
end
