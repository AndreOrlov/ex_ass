defmodule ExAss.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/AndreOrlov/ex_ass"

  def project do
    [
      app: :ex_ass,
      version: @version,
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      elixirc_paths: elixirc_paths(Mix.env()),
      name: "ExAss",
      source_url: @source_url,
      package: package(),
      docs: [
        main: "ExAss",
        source_ref: "v#{@version}",
        extras: ["CHANGELOG.md", "guides/live_protocol.md", "guides/operator_input.md"]
      ],
      dialyzer: [
        plt_file: {:no_warn, "priv/plts/dialyzer.plt"},
        plt_add_apps: [:ex_unit, :mix]
      ]
    ]
  end

  def application, do: [extra_applications: []]

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:stream_data, "~> 1.0", only: :test},
      {:ex_doc, "~> 0.34", only: :docs, runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false}
    ]
  end

  defp package do
    [
      description:
        "ASS (Advanced SubStation Alpha) v4.00+ subtitle document model, parser and writer",
      licenses: ["MIT"],
      files: ~w(lib .formatter.exs mix.exs README* LICENSE* CHANGELOG*),
      links: %{"GitHub" => @source_url}
    ]
  end
end
