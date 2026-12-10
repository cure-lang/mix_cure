defmodule MixCure.MixProject do
  use Mix.Project

  @app :mix_cure
  @version "0.1.0"
  @source_url "https://github.com/cure-lang/mix_cure"

  def project do
    [
      app: @app,
      version: @version,
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      elixirc_options: elixirc_options(Mix.env()),
      start_permanent: Mix.env() == :prod,
      consolidate_protocols: Mix.env() not in [:dev, :test],
      deps: deps(),
      description: description(),
      package: package(),
      docs: docs(),
      aliases: aliases(),
      test_coverage: [tool: ExCoveralls],
      dialyzer: [
        plt_file: {:no_warn, ".dialyzer/dialyzer.plt"},
        plt_add_deps: :app_tree,
        plt_add_apps: [:mix, :ex_unit],
        plt_core_path: ".dialyzer",
        exclude_files: ["/Cure\\..*\\.beam"],
        list_unused_filters: true,
        ignore_warnings: ".dialyzer/ignore.exs"
      ],
      name: "MixCure",
      source_url: @source_url
    ]
  end

  defp elixirc_paths(_), do: ["lib"]

  defp elixirc_options(:test), do: [warnings_as_errors: true]
  defp elixirc_options(_), do: []

  def application do
    [
      extra_applications: [:logger]
    ]
  end

  def cli do
    [
      preferred_envs: [
        coveralls: :test,
        "coveralls.detail": :test,
        "coveralls.post": :test,
        "coveralls.html": :test,
        "coveralls.json": :test
      ]
    ]
  end

  defp deps do
    cure_deps() ++
      [
        # Development, documentation, and quality
        {:ex_doc, "~> 0.34", only: :dev, runtime: false},
        {:excoveralls, "~> 0.18", only: :test, runtime: false},
        {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
        {:credo, "~> 1.7", only: [:dev, :test], runtime: false}
      ]
  end

  # By default, mix_cure has zero runtime dependencies and shells out to the
  # standalone `cure` release executable. Set USE_CURE_RELEASE=false (or "0")
  # to depend on the `:cure` Elixir package and compile in-process instead.
  defp cure_deps do
    if System.get_env("USE_CURE_RELEASE") in ["false", "0"] do
      [cure_dep()]
    else
      []
    end
  end

  defp cure_dep do
    sibling = Path.expand("../cure-lang", __DIR__)
    env_path = System.get_env("CURE_PATH")

    cond do
      System.get_env("MIX_CURE_USE_HEX") == "1" ->
        {:cure, "~> 0.40"}

      is_binary(env_path) and env_path != "" ->
        {:cure, path: Path.expand(env_path, __DIR__)}

      File.dir?(sibling) ->
        {:cure, path: sibling}

      true ->
        {:cure, "~> 0.40"}
    end
  end

  defp aliases do
    [
      quality: ["format", "credo --strict", "dialyzer"],
      "quality.ci": [
        "format --check-formatted",
        "credo --strict",
        "dialyzer"
      ]
    ]
  end

  defp description do
    """
    Mix compiler and runtime bridge for compiling and calling Cure libraries
    and `.cure` sources inside `mix.exs`-driven Elixir projects.
    """
  end

  defp package do
    [
      name: @app,
      files: ~w(
        lib
        guides
        .formatter.exs
        mix.exs
        README.md
        CHANGELOG.md
        LICENSE
      ),
      licenses: ["MIT"],
      maintainers: ["Aleksei Matiushkin"],
      links: %{
        "GitHub" => @source_url,
        "Documentation" => "https://hexdocs.pm/#{@app}",
        "Changelog" => "#{@source_url}/blob/main/CHANGELOG.md",
        "Cure" => "https://github.com/cure-lang/cure-lang"
      }
    ]
  end

  defp docs do
    [
      main: "readme",
      logo: "stuff/img/logo-256x256.png",
      assets: %{"stuff/img" => "assets"},
      extras: [
        "README.md",
        "guides/mix_integration.md": [title: "Mix Integration Guide"],
        "CHANGELOG.md": [title: "Changelog"],
        LICENSE: [title: "License"]
      ],
      extra_section: "GUIDES",
      source_url: @source_url,
      source_ref: "v#{@version}",
      formatters: ["html", "epub"],
      groups_for_modules: [
        Runtime: [MixCure],
        "Mix Compiler": [Mix.Tasks.Compile.Cure],
        Backends: [
          MixCure.Backend,
          MixCure.Backend.Library,
          MixCure.Backend.CLI
        ]
      ],
      authors: ["Aleksei Matiushkin"],
      canonical: "https://hexdocs.pm/#{@app}",
      before_closing_body_tag: &before_closing_body_tag/1
    ]
  end

  defp before_closing_body_tag(:html) do
    """
    <script src="https://cdn.jsdelivr.net/npm/mermaid@10.9.0/dist/mermaid.min.js"></script>
    <script>
      document.addEventListener("DOMContentLoaded", function () {
        mermaid.initialize({
          startOnLoad: true,
          theme: "default",
          flowchart: {
            useMaxWidth: true,
            htmlLabels: true,
            curve: "basis"
          }
        });
        window.mermaid = mermaid;
      });
    </script>
    """
  end

  defp before_closing_body_tag(_), do: ""
end
