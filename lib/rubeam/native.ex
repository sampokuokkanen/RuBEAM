defmodule RuBEAM.Native do
  @moduledoc """
  Native shims: how RuBEAM replaces Ruby gems that ship C extensions.

  A Ruby C extension is written against libruby (mutable objects with identity,
  Ruby's GC, calls back into the VM), so it can't be loaded on the BEAM. A shim
  re-implements the gem's Ruby API instead, in two halves:

    * `shims/<name>.rb`: the gem's public Ruby API, written in RuBEAM. It is
      embedded in the compiler and resolves `require "<name>"` ahead of the load
      path (the real gem would need its C extension).
    * `RuBEAM.Native.<Mod>`: Elixir functions the shim calls with
      `__native__(:Mod, :function, args...)`. They take and return RuBEAM
      values (binaries, numbers, lists, `{:sym, s}`, `{:hash, pairs}`) plus
      opaque handles that only the shim looks inside. They are built on OTP
      (e.g. `xmerl`) first and a NIF only where nothing on the BEAM fits.

  `__native__` reaches only modules registered in `@modules`, so user code
  can't call arbitrary Elixir.
  """

  @modules %{"XML" => RuBEAM.Native.XML, "Tap" => RuBEAM.Native.Tap, "Keys" => RuBEAM.Native.Keys, "StrScan" => RuBEAM.Native.StrScan, "Time" => RuBEAM.Native.Time,
              "Web" => RuBEAM.Native.Web, "Server" => RuBEAM.Native.Server,
              "JSON" => RuBEAM.Native.JSON, "Kept" => RuBEAM.Kept, "Redis" => RuBEAM.Native.Redis, "Digest" => RuBEAM.Native.Digest, "Zlib" => RuBEAM.Native.Zlib,
              "Cell" => RuBEAM.Native.Cell, "SQLite" => RuBEAM.Native.SQLite,
              "Marshal" => RuBEAM.Native.Marshal, "Pool" => RuBEAM.Native.Pool,
              "Thread" => RuBEAM.Native.Thread, "Startup" => RuBEAM.Native.Startup, "Gemfile" => RuBEAM.Gemfile, "Vips" => RuBEAM.Native.Vips, "Mt" => RuBEAM.Native.Mt, "ThreadPool" => RuBEAM.Native.ThreadPool, "ThreadQueue" => RuBEAM.Native.ThreadQueue, "Deadline" => RuBEAM.Native.Deadline, "BCrypt" => RuBEAM.Native.BCrypt, "Files" => RuBEAM.Native.Files, "Routes" => RuBEAM.Native.Routes,
              "Number" => RuBEAM.Native.Number, "Holder" => RuBEAM.Holder, "View" => RuBEAM.Native.View, "SharedMap" => RuBEAM.Native.SharedMap,
              "Memo" => RuBEAM.Native.Memo, "Scopes" => RuBEAM.Native.Scopes, "Facts" => RuBEAM.Native.Facts, "Shape" => RuBEAM.Native.Shape, "Arel" => RuBEAM.Native.Arel, "Record" => RuBEAM.Native.Record, "Response" => RuBEAM.Native.Response, "Params" => RuBEAM.Native.Params,
              "Options" => RuBEAM.Native.Options, "I18nFallbacks" => RuBEAM.Native.I18nFallbacks, "ExecutionState" => RuBEAM.Native.ExecutionState,
               "LogFile" => RuBEAM.Native.LogFile, "Lock" => RuBEAM.Native.Lock, "SharedTable" => RuBEAM.Native.SharedTable, "Notify" => RuBEAM.Native.Notify, "Markdown" => RuBEAM.Native.Markdown,
              "Cable" => RuBEAM.Native.Cable, "Tcp" => RuBEAM.Native.Tcp, "Tls" => RuBEAM.Native.Tls}

  @shim_dir Path.expand("../../shims", __DIR__)
  # shims/cgi/escape.rb answers `require "cgi/escape"`
  @shim_files Path.wildcard(Path.join(@shim_dir, "**/*.rb"))
  for path <- @shim_files, do: @external_resource(path)
  @all Map.new(@shim_files, fn path -> {Path.rootname(Path.relative_to(path, @shim_dir)), File.read!(path)} end)

  # shims/patches/<gem>/<file>.rb: RuBEAM's version of one file of a pure-Ruby
  # gem, used in its place when it's loaded. For the few spots where a gem relies
  # on aliasing (mutating an object through a second reference) and value
  # semantics would silently lose the change.

  # RUBEAM_SHIMS=<dir>: read from there instead, for working on them without a
  # build after every edit
  defp all do
    with nil <- :persistent_term.get({__MODULE__, :all}, nil) do
      all = read(System.get_env("RUBEAM_SHIMS"))
      :persistent_term.put({__MODULE__, :all}, all)
      all
    end
  end

  defp read(dir) when dir in [nil, ""], do: @all

  defp read(dir) do
    case Path.wildcard(Path.join(dir, "**/*.rb")) do
      [] ->
        IO.puts(:stderr, "rubeam: RUBEAM_SHIMS=#{dir}: no Ruby files there")
        System.halt(1)

      files ->
        Map.new(files, fn path -> {Path.rootname(Path.relative_to(path, dir)), File.read!(path)} end)
    end
  end

  defp source(name), do: Map.get(all(), name)

  @doc "What the build doesn't say of the shims: their hash where they're read from disk and differ, or nil"
  # (without RUBEAM_SHIMS it is the build's: nothing to read, 4.6 ms less)
  def on_disk do
    if System.get_env("RUBEAM_SHIMS") not in [nil, ""] and all() != @all,
      do: :crypto.hash(:sha256, :erlang.term_to_binary(all(), [:deterministic]))
  end

  @doc """
  Patches for a gem file at `path` (…/lib/<rel>.rb, or an engine's …/app/models/<rel>.rb) -> {replacement | nil, appended | nil}:
  `patches/<rel>.rb` replaces the file, `patches/<rel>.after.rb` runs after it. One that starts with `# gem: <name>` is only for
  that gem: another can have files of the same names (slim-i18n, in i18n's place). `# gem: rouge 4` says which version it was
  written for: with another, compiling warns.
  """
  def patch(path) do
    lookup = fn want ->
      with "# gem: " <> rest = found <- source("patches/" <> want) do
        [name | version] = rest |> String.split("\n", parts: 2) |> hd() |> String.split(" ")
        if name == gem_name(path), do: (another_version(version, path, want); found)
      end
    end

    # (the app/ of an engine, Rails' own or a gem's: activestorage/app/controllers/…,
    # gems/solid_queue-1.7.2/app/models/…. An app's own files aren't a gem's; net/http is a gem's or, with no newer one installed,
    # Ruby's own: …/lib/ruby/4.0.0/net/http.rb)
    case Regex.run(~r{.*/(?:lib(?:/ruby/\d+\.\d+\.\d+)?|(?:(?:activestorage|actiontext|actionmailbox)(?:-[\w.]+)?|gems/[\w.-]+-\d[\w.]*)/app/[a-z_]+(?:/concerns)?)/(.+)\.rb$}, path) do
      [_, rel] -> {lookup.(rel), lookup.(rel <> ".after")}
      nil -> {nil, nil}
    end
  end

  defp another_version([version], path, patch) do
    with [_, had] <- Regex.run(~r{-(\d+(?:\.\w+)*)(?:-[\w.-]+)?/(?:lib|app)/}, path),
         false <- had == version or String.starts_with?(had, version <> "."),
         do: IO.puts(:stderr, "warning: RuBEAM's patch for #{patch}.rb is written for version #{version} of the gem, and this is #{had}: check that it still fits")
  end

  defp another_version([], _, _), do: :ok

  # The gem a file of its lib/ is in: as its gemspec is called (a checkout), or its folder, without the version or commit
  defp gem_name(path) do
    root = path |> String.split("/lib/") |> Enum.drop(-1) |> Enum.join("/lib/")

    case Path.wildcard(Path.join(root, "*.gemspec")) do
      [spec] -> Path.basename(spec, ".gemspec")
      _ -> String.replace(Path.basename(root), ~r/-(\d[\w.]*(-[\w.-]+)?|[0-9a-f]{7,40})$/, "")
    end
  end

  # recompile when a shim is added or removed (@external_resource only tracks
  # files that existed at compile time)
  def __mix_recompile__?, do: Enum.sort(Path.wildcard(Path.join(@shim_dir, "**/*.rb"))) != Enum.sort(@shim_files)

  @doc "Source of the shim for `require name`, or nil."
  def shim("patches/" <> _), do: nil
  def shim(name), do: source(name)

  def shims, do: Enum.reject(Map.keys(all()), &String.starts_with?(&1, "patches/"))

  @doc "{module, function} of a native known while compiling, called directly; or nil"
  def target(mod, fun, arity) do
    with %{^mod => m} <- @modules, {:module, _} <- Code.ensure_loaded(m), f = String.to_atom(fun), true <- function_exported?(m, f, arity), do: {m, f}, else: (_ -> nil)
  end

  @doc "`__native__(:Mod, :fun, args...)`"
  def call([{:sym, mod}, {:sym, fun} | args]) do
    case @modules do
      %{^mod => m} ->
        # escripts load modules lazily; the function atoms exist once it's loaded
        Code.ensure_loaded!(m)
        f = String.to_existing_atom(fun)

        if function_exported?(m, f, length(args)),
          do: apply(m, f, args),
          else: RuBEAM.RubyError.raise!("NoMethodError", "no native function #{mod}.#{fun}/#{length(args)}")

      _ ->
        RuBEAM.RubyError.raise!("NameError", "no native module #{mod}")
    end
  rescue
    ArgumentError -> RuBEAM.RubyError.raise!("NoMethodError", "no native function #{mod}.#{fun}")
  end

  def call(_), do: RuBEAM.RubyError.raise!("ArgumentError", "__native__(:Module, :function, args...)")
end
