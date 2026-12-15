defmodule Corundum.MixProject do
  use Mix.Project

  def project do
    [
      app: :corundum,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      escript: [main_module: Corundum.CLI, name: "corundum"],
      deps: []
    ]
  end

  # xmerl (OTP, no download) backs the Nokogiri shim
  def application, do: [extra_applications: [:logger, :xmerl]]
end
