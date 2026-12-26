defmodule RuBEAM.MixProject do
  use Mix.Project

  def project do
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
    # the bcrypt gem's hashes (its C, compiled with RuBEAM)
    {:bcrypt_elixir, "~> 4.0"},
    # 1.16.0 with three pull requests of nyo16's (775, 776, 777): what a WebSocket
    # is given at once goes out in one write
    {:bandit, github: "sampokuokkanen/bandit", ref: "80e1474dc0a2c6db4f665170f3fd1a2dcb2c7baf"}]

  # xmerl (OTP, no download) backs the Nokogiri shim
  def application, do: [extra_applications: [:logger, :xmerl]]
end
