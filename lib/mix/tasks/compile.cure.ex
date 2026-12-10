defmodule Mix.Tasks.Compile.Cure do
  @moduledoc """
  Compiles Cure (`.cure`) source trees and `Cure.toml` dependencies into the
  current Mix project's `ebin` directory.

  ## Project configuration (`mix.exs`)

      def project do
        [
          app: :my_app,
          compilers: [:cure] ++ Mix.compilers(),
          cure_paths: ["lib", "cure_lib"],
          cure_deps: [
            "deps/some_cure_lib"
          ]
        ]
      end

  Options read from `Mix.Project.config/0`:

    * `:cure_paths` -- list of directories containing `.cure` sources for this
      project. Defaults to `["lib"]` (plus `"proofs"` when present).
    * `:cure_deps` -- list of directories containing external `Cure.toml`
      libraries (for example Git or path dependencies declared with
      `app: false, compile: false`). Defaults to `[]`.
    * `:cure_edition` -- optional Cure edition string (e.g. `"2026"`) passed
      to `Cure.Compiler.Artifacts.sweep/1` for local `.cure` sources when no
      `Cure.toml` is present at the project root (library backend).
    * `:cure_build_dir` -- scratch directory for Cure's content-addressed
      generations and interface cache. Defaults to
      `Path.join(Mix.Project.build_path(), "cure_mix")`.
    * `:cure_backend` -- force `:cli` (shell out to the `cure` binary) or
      `:library` (in-process `:cure` Elixir API). Defaults to `:cli` unless
      `USE_CURE_RELEASE=false` (or `"0"`) is set and `:cure` is installed.
    * `:cure_bin` -- explicit path to the `cure` executable used by the `:cli`
      backend. Defaults to `CURE_BIN`, `System.find_executable("cure")`, or
      `$CURE_HOME/cure`.
  """

  use Mix.Task.Compiler

  alias Mix.Task.Compiler.Diagnostic
  alias MixCure.Backend

  @recursive true

  @impl Mix.Task.Compiler
  def run(argv) do
    {opts, _, _} = OptionParser.parse(argv, switches: [force: :boolean])
    force? = Keyword.get(opts, :force, false)

    compile_project(
      Mix.Project.config(),
      Mix.Project.compile_path(),
      force: force?,
      project_dir: File.cwd!()
    )
  end

  @impl Mix.Task.Compiler
  def manifests do
    [Path.join(Mix.Project.compile_path(), Backend.manifest_filename())]
  end

  @impl Mix.Task.Compiler
  def clean do
    clean_project(Mix.Project.config(), Mix.Project.compile_path())
  end

  @doc """
  Compile Cure dependencies and local `.cure` sources for `config`, staging
  BEAM artifacts flat into `compile_path`.

  Exposed so tests and custom build scripts can drive compilation without
  mutating the global `Mix.Project` stack.
  """
  @spec compile_project(keyword(), Path.t(), keyword()) ::
          {:ok | :noop | :error, [Diagnostic.t()]}
  def compile_project(config, compile_path, opts \\ []) do
    force? = Keyword.get(opts, :force, false)
    project_dir = Keyword.get(opts, :project_dir, File.cwd!())
    cure_paths = resolve_cure_paths(config, project_dir)
    cure_deps = Keyword.get(config, :cure_deps, [])

    local_files =
      cure_paths
      |> Enum.flat_map(&Path.wildcard(Path.join(&1, "**/*.cure")))
      |> Enum.uniq()
      |> Enum.sort()

    if local_files == [] and cure_deps == [] do
      {:noop, []}
    else
      build_dir = cure_build_dir(config)
      backend = Backend.resolve(config)

      backend.compile_all(
        config,
        compile_path,
        project_dir,
        cure_paths,
        local_files,
        cure_deps,
        force?,
        build_dir
      )
    end
  end

  @doc """
  Remove Cure-emitted `Cure.*.beam` files and the Cure manifest from
  `compile_path`, plus the scratch `cure_build_dir`.
  """
  @spec clean_project(keyword(), Path.t()) :: :ok
  def clean_project(config, compile_path) do
    build_dir = cure_build_dir(config)

    compile_path
    |> Path.join("Cure.*.beam")
    |> Path.wildcard()
    |> Enum.each(&File.rm/1)

    File.rm(Path.join(compile_path, Backend.manifest_filename()))
    File.rm_rf(build_dir)
    :ok
  end

  # -- Helpers ---------------------------------------------------------------

  defp resolve_cure_paths(config, project_dir) do
    case Keyword.fetch(config, :cure_paths) do
      {:ok, paths} ->
        paths
        |> List.wrap()
        |> Enum.map(&Path.expand(&1, project_dir))

      :error ->
        ["lib", "proofs"]
        |> Enum.map(&Path.expand(&1, project_dir))
        |> Enum.filter(&File.dir?/1)
    end
  end

  defp cure_build_dir(config) do
    Keyword.get_lazy(config, :cure_build_dir, fn ->
      Path.join(Mix.Project.build_path(), "cure_mix")
    end)
  end
end
