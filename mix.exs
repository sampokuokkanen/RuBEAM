defmodule Corundum.MixProject do
  use Mix.Project

  def project do
    [
      app: :corundum,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      escript: [main_module: Corundum.CLI, name: "corundum"],
      deps: deps()
    ]
  end

  # exqlite: its low-level Exqlite.Sqlite3 NIF backs the sqlite3 gem shim
  # (ActiveRecord's SQLite adapter); the bundled SQLite amalgamation is
  # compiled with it
  defp deps, do: [{:exqlite, "~> 0.44.0"}, {:bandit, "~> 1.16.0"}]

  # xmerl (OTP, no download) backs the Nokogiri shim
  def application, do: [extra_applications: [:logger, :xmerl]]
end
