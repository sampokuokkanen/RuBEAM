defmodule Corundum.Native do
  @moduledoc """
  Native shims: how Corundum replaces Ruby gems that ship C extensions.

  A Ruby C extension is written against libruby (mutable objects with identity,
  Ruby's GC, calls back into the VM), so it can't be loaded on the BEAM. A shim
  re-implements the gem's Ruby API instead, in two halves:

    * `shims/<name>.rb`: the gem's public Ruby API, written in Corundum. It is
      embedded in the compiler and resolves `require "<name>"` ahead of the load
      path (the real gem would need its C extension).
    * `Corundum.Native.<Mod>`: Elixir functions the shim calls with
      `__native__(:Mod, :function, args...)`. They take and return Corundum
      values (binaries, numbers, lists, `{:sym, s}`, `{:hash, pairs}`) plus
      opaque handles that only the shim looks inside. They are built on OTP
      (e.g. `xmerl`) first and a NIF only where nothing on the BEAM fits.

  `__native__` reaches only modules registered in `@modules`, so user code
  can't call arbitrary Elixir.
  """

  @modules %{"XML" => Corundum.Native.XML, "StrScan" => Corundum.Native.StrScan, "Time" => Corundum.Native.Time,
              "Web" => Corundum.Native.Web, "Server" => Corundum.Native.Server,
              "JSON" => Corundum.Native.JSON, "Digest" => Corundum.Native.Digest, "Zlib" => Corundum.Native.Zlib,
              "Cell" => Corundum.Native.Cell, "SQLite" => Corundum.Native.SQLite,
              "Marshal" => Corundum.Native.Marshal, "Pool" => Corundum.Native.Pool,
              "Thread" => Corundum.Native.Thread, "Routes" => Corundum.Native.Routes,
              "Holder" => Corundum.Holder, "View" => Corundum.Native.View, "SharedMap" => Corundum.Native.SharedMap,
              "Memo" => Corundum.Native.Memo, "Shape" => Corundum.Native.Shape, "Arel" => Corundum.Native.Arel, "Record" => Corundum.Native.Record,
              "I18nFallbacks" => Corundum.Native.I18nFallbacks, "ExecutionState" => Corundum.Native.ExecutionState,
               "LogFile" => Corundum.Native.LogFile, "Lock" => Corundum.Native.Lock, "Notify" => Corundum.Native.Notify,
              "Cable" => Corundum.Native.Cable}

  @shim_dir Path.expand("../../shims", __DIR__)
  # shims/cgi/escape.rb answers `require "cgi/escape"`
  @shim_files Path.wildcard(Path.join(@shim_dir, "**/*.rb"))
  for path <- @shim_files, do: @external_resource(path)
  @all Map.new(@shim_files, fn path -> {Path.rootname(Path.relative_to(path, @shim_dir)), File.read!(path)} end)

  # shims/patches/<gem>/<file>.rb: Corundum's version of one file of a pure-Ruby
  # gem, used in its place when it's loaded. For the few spots where a gem relies
  # on aliasing (mutating an object through a second reference) and value
  # semantics would silently lose the change.

  # CORUNDUM_SHIMS=<dir>: read from there instead, for working on them without a
  # build after every edit
  defp all do
    with nil <- :persistent_term.get({__MODULE__, :all}, nil) do
      all = read(System.get_env("CORUNDUM_SHIMS"))
      :persistent_term.put({__MODULE__, :all}, all)
      all
    end
  end

  defp read(dir) when dir in [nil, ""], do: @all

  defp read(dir) do
    case Path.wildcard(Path.join(dir, "**/*.rb")) do
      [] ->
        IO.puts(:stderr, "corundum: CORUNDUM_SHIMS=#{dir}: no Ruby files there")
        System.halt(1)

      files ->
        Map.new(files, fn path -> {Path.rootname(Path.relative_to(path, dir)), File.read!(path)} end)
    end
  end

  defp source(name), do: Map.get(all(), name)

  @doc "What the build doesn't say of the shims: their hash where they're read from disk and differ, or nil"
  # (without CORUNDUM_SHIMS it is the build's: nothing to read, 4.6 ms less)
  def on_disk do
    if System.get_env("CORUNDUM_SHIMS") not in [nil, ""] and all() != @all,
      do: :crypto.hash(:sha256, :erlang.term_to_binary(all(), [:deterministic]))
  end

  @doc """
  Patches for a gem file at `path` (…/lib/<rel>.rb) -> {replacement | nil, appended | nil}:
  `patches/<rel>.rb` replaces the file, `patches/<rel>.after.rb` runs after it.
  """
  def patch(path) do
    lookup = fn want -> source("patches/" <> want) end

    case Regex.run(~r{.*/lib/(.+)\.rb$}, path) do
      [_, rel] -> {lookup.(rel), lookup.(rel <> ".after")}
      nil -> {nil, nil}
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
          else: Corundum.RubyError.raise!("NoMethodError", "no native function #{mod}.#{fun}/#{length(args)}")

      _ ->
        Corundum.RubyError.raise!("NameError", "no native module #{mod}")
    end
  rescue
    ArgumentError -> Corundum.RubyError.raise!("NoMethodError", "no native function #{mod}.#{fun}")
  end

  def call(_), do: Corundum.RubyError.raise!("ArgumentError", "__native__(:Module, :function, args...)")
end
