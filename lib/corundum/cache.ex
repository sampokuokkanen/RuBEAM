defmodule Corundum.Cache do
  @moduledoc """
  Compiled programs on disk, so a program (and the libraries it requires) is
  compiled once rather than on every run.

  An entry holds the program's BEAM modules, the compile-time state its run
  needs (the source file table, the compile context for runtime
  `module_eval`, memoized readers) and a manifest: the SHA-256 of every source
  file that went in. A run whose files all still match loads the modules and
  goes straight to running.

  The boot snapshot: modules compiled while the program boots (`module_eval`
  of source text, see Corundum.Eval) are kept in the entry too, keyed by
  owner and source, so a later boot loads them instead of compiling. So is the
  module a route set compiles to (Corundum.Native.Routes).

  When a file has changed, the program is parsed and its code generated again,
  but a module whose code comes out the same is taken from the old entry
  (`units`: the hash of a class's code => its modules, see
  Compiler.compile_unit). Names in generated code are made for that
  (Corundum.Fresh).

  The key covers the entry file, the load path, GEM_PATH and the Corundum build
  (every Corundum module's md5), so a changed compiler never reuses an entry.
  Entries live in $CORUNDUM_CACHE_DIR, else ~/.cache/corundum; the 40 most
  recently used are kept.
  CORUNDUM_NO_CACHE=1 turns the cache off.
  """

  @version 3

  def enabled?, do: System.get_env("CORUNDUM_NO_CACHE") in [nil, "", "0"]

  def dir do
    case System.get_env("CORUNDUM_CACHE_DIR") do
      d when d not in [nil, ""] -> d
      _ -> Path.join([System.user_home!(), ".cache", "corundum"])
    end
  end

  @doc "Cache key of a program: its entry (file path or -e source) and load path"
  def key(entry, load_path) do
    :crypto.hash(:sha256, :erlang.term_to_binary({@version, build_id(), entry, Enum.map(load_path, &Path.expand/1), System.get_env("GEM_PATH")}))
    |> Base.encode16(case: :lower)
    |> binary_part(0, 24)
  end

  @doc "The main module name for a cached program (stable per key)"
  def main_module(key), do: Module.concat([Corundum.Prog, "C" <> key])

  defp build_id do
    case :persistent_term.get(:corundum_build_id, nil) do
      nil ->
        _ = Application.load(:corundum)
        mods = case :application.get_key(:corundum, :modules) do
          {:ok, ms} -> ms
          _ -> []
        end
        id = :crypto.hash(:md5, Enum.map(Enum.sort(mods), &(&1.module_info(:md5))))
        :persistent_term.put(:corundum_build_id, id)
        id

      id ->
        id
    end
  end

  defp path(key), do: Path.join(dir(), key <> ".cache")

  @doc """
  Loads a cached program when every source file still matches.
  Returns {:ok, main} or :miss, which leaves what can be used again of an entry
  whose files changed for the compiler (:corundum_last_units).
  """
  def load(key) do
    Process.put(:corundum_last_units, %{})

    with {:ok, bin} <- File.read(path(key)),
         %{version: @version} = e <- safe_term(bin),
         true <- Enum.all?(e.files, fn {p, h} -> file_hash(p) == h end) || {:changed, e} do
      Process.delete(:corundum_last_units)
      load_beams(e.beams ++ Enum.flat_map(Map.values(e.evals), & &1.beams))

      :persistent_term.put(:corundum_files, e.file_table)
      # (decoded when something asks: see ctx/1)
      :persistent_term.put({:corundum_ctx_packed, e.main}, e.ctx)
      :persistent_term.put({:corundum_own_methods, e.main}, e.own_methods)
      :persistent_term.put({:corundum_memo_readers, e.main}, e.memo)
      :persistent_term.put({:corundum_eval_cache, e.main}, e.evals)
      main = e.main
      # the decoded entry (megabytes) mustn't stay on
      # this process's heap: every persistent_term update GCs the heap
      Process.put({__MODULE__, :entry}, key)
      # most recently used first when pruning
      _ = File.touch(path(key))
      :erlang.garbage_collect()
      {:ok, main}
    else
      {:changed, e} ->
        beams = Map.new(e.beams)
        Process.put(:corundum_last_units, Map.new(e.units, fn {unit, mods} -> {unit, Enum.map(mods, &{&1, Map.fetch!(beams, &1)})} end))
        :miss

      _ ->
        :miss
    end
  end

  @doc """
  The program's compile context, or nil. Only code compiled at run time needs
  it, and a boot whose module_evals are all in the entry compiles none: tens of
  megabytes, two thirds of the time an entry takes to decode, so it's kept
  packed until it's asked for.
  """
  def ctx(main) do
    with nil <- :persistent_term.get({:corundum_ctx, main}, nil),
         packed when packed != nil <- :persistent_term.get({:corundum_ctx_packed, main}, nil) do
      # in a process of its own: left on this one's heap, it would be scanned at
      # every change of a persistent term, which a boot makes thousands of
      Task.await(Task.async(fn -> :persistent_term.put({:corundum_ctx, main}, :erlang.binary_to_term(packed)) end), :infinity)
      :persistent_term.get({:corundum_ctx, main})
    end
  end

  # Preparing a module (the costly part of loading) runs in parallel, then a
  # batch is committed at once: ~5x faster than load_binary one by one through
  # the code server. (Not all in one batch: what preparing takes is freed, but
  # the process stays as big as it was at its peak: 700 MB for a Rails app)
  @batch 64

  def load_beams(beams), do: beams |> Enum.chunk_every(@batch) |> Enum.each(&load_batch/1)

  defp load_batch(beams) do
    prepared =
      beams
      |> Task.async_stream(fn {m, b} -> :erlang.prepare_loading(m, b) end,
        max_concurrency: System.schedulers_online(), ordered: true, timeout: :infinity)
      |> Enum.map(fn {:ok, p} -> p end)

    if Enum.any?(prepared, &match?({:error, _}, &1)) or :erlang.finish_loading(prepared) != :ok do
      for {m, b} <- beams, do: {:module, ^m} = :code.load_binary(m, ~c"#{m}", b)
    end
  end

  @doc "Saves the program just compiled (its modules were collected while compiling)"
  def store(key, main, entry \\ nil) do
    files = :persistent_term.get(:corundum_files, %{})
    # the entry file isn't in the loader's table (it's index 0)
    sources = Enum.uniq((for {p, i} <- files, is_binary(p), is_integer(i), do: p) ++ (for {:file, p} <- [entry], do: p))

    e = %{
      version: @version,
      main: main,
      beams: Process.get(:corundum_beams, []),
      units: Process.get(:corundum_units, []),
      file_table: files,
      files: for(p <- sources, File.regular?(p), into: %{}, do: {p, file_hash(p)}),
      ctx: :erlang.term_to_binary(:persistent_term.get({:corundum_ctx, main}), compressed: 1),
      own_methods: :persistent_term.get({:corundum_own_methods, main}),
      memo: :persistent_term.get({:corundum_memo_readers, main}, %{}),
      evals: %{}
    }

    Process.delete(:corundum_beams)
    Process.delete(:corundum_units)
    :persistent_term.put({:corundum_eval_cache, main}, %{})
    Process.put({__MODULE__, :entry}, key)
    write(key, e)
  end

  @doc "After a run, or when its server starts: adds the modules its boot compiled to the entry"
  def store_evals(main) do
    new = :persistent_term.get({:corundum_eval_new, main}, %{})

    with key when is_binary(key) and new != %{} <- Process.get({__MODULE__, :entry}),
         {:ok, bin} <- File.read(path(key)),
         %{version: @version} = e <- safe_term(bin) do
      :persistent_term.erase({:corundum_eval_new, main})
      write(key, %{e | evals: Map.merge(e.evals, new)})
    else
      _ -> :ok
    end
  end

  @doc "A module_eval compiled at an earlier boot: {mod, entries} or nil"
  def eval_hit(main, ekey) do
    :persistent_term.get({:corundum_eval_cache, main}, %{})[ekey] || ran(main, ekey)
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
  defp run_table do
    case :persistent_term.get(:corundum_eval_run, nil) do
      nil -> :global.trans({:corundum_eval_run, self()}, fn -> :persistent_term.get(:corundum_eval_run, nil) || start_run_table() end)
      t -> t
    end
  end

  defp start_run_table do
    me = self()

    spawn(fn ->
      send(me, {:corundum_eval_run, :ets.new(:corundum_eval_run, [:set, :public, read_concurrency: true])})
      receive do: (:never -> :ok)
    end)

    t = receive do: ({:corundum_eval_run, t} -> t)
    :persistent_term.put(:corundum_eval_run, t)
    t
  end

  @doc "Records a module_eval compiled now: for the rest of the run, and for later runs when the program is cached"
  def eval_compiled(main, ekey, beams, entries) do
    :ets.insert(run_table(), {{main, ekey}, entries})

    if :persistent_term.get({:corundum_eval_cache, main}, nil) != nil do
      key = {:corundum_eval_new, main}
      :persistent_term.put(key, Map.put(:persistent_term.get(key, %{}), ekey, %{beams: beams, entries: entries}))
    end
  end

  @doc """
  Records a module made as the program runs that isn't a module_eval's (the
  routes'), under a name that says what's in it: the entry's modules are all
  loaded before the program starts, so whoever makes it finds it loaded.
  """
  def compiled(mod, beams) do
    if main = :persistent_term.get(:corundum_cached_main, nil), do: eval_compiled(main, {:module, mod}, beams, [])
  end

  # an anonymous module (`#<Module:0x…>`) gets a new name every boot
  def eval_key(owner, src, file, line) do
    owner = if is_binary(owner) and String.starts_with?(owner, "#<"), do: :anonymous, else: owner
    :crypto.hash(:sha256, :erlang.term_to_binary({owner, src, file, line}))
  end

  defp write(key, e) do
    File.mkdir_p!(dir())
    tmp = path(key) <> ".#{System.unique_integer([:positive])}.tmp"
    File.write!(tmp, :erlang.term_to_binary(e, compressed: 1))
    File.rename!(tmp, path(key))
    prune()
  rescue
    _ -> :ok
  end

  # Each Corundum build keys its own entries, so old ones are dead weight:
  # only the most recently used @keep stay
  @keep 40

  defp prune do
    dir()
    |> Path.join("*.cache")
    |> Path.wildcard()
    |> Enum.sort_by(&(-mtime(&1)))
    |> Enum.drop(@keep)
    |> Enum.each(&File.rm/1)
  end

  defp mtime(p) do
    case File.stat(p, time: :posix) do
      {:ok, st} -> st.mtime
      _ -> 0
    end
  end

  defp safe_term(bin) do
    :erlang.binary_to_term(bin)
  rescue
    _ -> nil
  end

  defp file_hash(p) do
    case File.read(p) do
      {:ok, b} -> :crypto.hash(:sha256, b)
      _ -> nil
    end
  end
end
