defmodule RuBEAM.MixProject do
  use Mix.Project

  def project do
    patch_exqlite()

    [
      app: :rubeam,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      # (no busy waiting: a scheduler with nothing to do sleeps at once, where it
      # would spin first in case work comes. A server with idle connections
      # spent half its CPU on that: docs/performance.md. ERL_FLAGS can turn it back on.
      # +MMmcs 0: no freed memory segments kept for reuse; boot's large ones kept
      # an idle server at 790 MB instead of 210, for no measurable speed)
      escript: [main_module: RuBEAM.CLI, name: "rubeam", app: nil, emu_args: "+sbwt none +sbwtdcpu none +sbwtdio none +MMmcs 0"],
      deps: deps()
    ]
  end

  # exqlite: its low-level Exqlite.Sqlite3 NIF backs the sqlite3 gem shim
  # (ActiveRecord's SQLite adapter); the bundled SQLite amalgamation is
  # compiled with it
  defp deps, do: [{:exqlite, "~> 0.44.0"}, 
    # 1.16.0 with three pull requests of nyo16's (775, 776, 777): what a WebSocket
    # is given at once goes out in one write
    {:bandit, github: "sampokuokkanen/bandit", ref: "80e1474dc0a2c6db4f665170f3fd1a2dcb2c7baf"}]

  # exqlite as it's fetched, with patches/exqlite.patch: a short read runs
  # without waking a dirty scheduler (docs/performance.md, "Short reads"). It's
  # applied when mix next starts after a `mix deps.get`, and exqlite compiled again.
  defp patch_exqlite do
    dep = Path.join(__DIR__, "deps/exqlite")
    patch = Path.join(__DIR__, "patches/exqlite.patch")
    stamp = Path.join(dep, ".rubeam_patch")
    hash = :crypto.hash(:sha256, File.read!(patch)) |> Base.encode16(case: :lower)

    case File.dir?(dep) && File.read(stamp) do
      false ->
        :ok

      {:ok, ^hash} ->
        :ok

      {:ok, _} ->
        Mix.raise("deps/exqlite has an earlier patches/exqlite.patch: run `mix deps.clean exqlite` and `mix deps.get`")

      {:error, _} ->
        case System.cmd("patch", ["-p1", "-N", "-i", patch], cd: dep, stderr_to_stdout: true) do
          {_, 0} -> File.write!(stamp, hash)
          {out, _} -> Mix.raise("patches/exqlite.patch doesn't apply to deps/exqlite:\n" <> out)
        end

        # (without this file, mix takes the dependency as not compiled yet)
        for f <- Path.wildcard(Path.join(__DIR__, "_build/*/lib/exqlite/.mix/compile.elixir_scm"), match_dot: true), do: File.rm!(f)
    end
  end

  # xmerl (OTP, no download) backs the Nokogiri shim
  def application, do: [extra_applications: [:logger, :xmerl]]
end
