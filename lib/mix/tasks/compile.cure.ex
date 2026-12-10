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
      `Cure.toml` is present at the project root.
    * `:cure_build_dir` -- scratch directory for Cure's content-addressed
      generations and interface cache. Defaults to
      `Path.join(Mix.Project.build_path(), "cure_mix")`.
  """

  use Mix.Task.Compiler

  alias Cure.Compiler.{Artifacts, BuildManifest}
  alias Cure.Diagnostic.{Host, Sink}
  alias Cure.Stdlib.Preload
  alias Mix.Task.Compiler.Diagnostic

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
    [Path.join(Mix.Project.compile_path(), BuildManifest.filename())]
  end

  @impl Mix.Task.Compiler
  def clean do
    clean_project(Mix.Project.config(), Mix.Project.compile_path())
  end

  @doc """
  Compile Cure dependencies and local `.cure` sources for `config`, staging
  verified BEAM artifacts flat into `compile_path`.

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
      compile_all(config, compile_path, project_dir, cure_paths, local_files, cure_deps, force?)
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

    File.rm(Path.join(compile_path, BuildManifest.filename()))
    File.rm_rf(build_dir)
    :ok
  end

  # -- Compilation pipeline --------------------------------------------------

  defp compile_all(config, compile_path, project_dir, cure_paths, local_files, cure_deps, force?) do
    ensure_cure_started!()

    build_dir = cure_build_dir(config)
    if force?, do: File.rm_rf!(build_dir)

    previous_digest = existing_staged_digest(compile_path)

    with {:ok, dep_info} <- compile_cure_deps(cure_deps, build_dir),
         {:ok, local_root, local_changed?} <-
           compile_local_sources(
             config,
             project_dir,
             cure_paths,
             local_files,
             dep_info,
             build_dir
           ),
         roots = Enum.reject(dep_info.roots ++ [local_root], &is_nil/1),
         {:ok, staged} <- stage_into_compile_path(roots, compile_path) do
      changed? =
        force? or local_changed? or is_nil(previous_digest) or
          (staged != nil and staged.artifact_digest != previous_digest)

      status = if changed?, do: :ok, else: :noop
      {status, []}
    else
      {:error, diagnostics} when is_list(diagnostics) ->
        {:error, diagnostics}

      {:error, reason} ->
        diag = to_mix_diagnostic(reason, Path.join(project_dir, "mix.exs"))
        Mix.shell().error(diag.message)
        {:error, [diag]}
    end
  end

  defp ensure_cure_started! do
    case Application.ensure_all_started(:cure) do
      {:ok, _} -> :ok
      {:error, reason} -> Mix.raise("failed to start :cure application: #{inspect(reason)}")
    end

    case Preload.preload(kind: :all) do
      :ok -> :ok
      {:error, reason} -> Mix.raise("failed to preload Cure stdlib: #{inspect(reason)}")
    end
  end

  defp existing_staged_digest(compile_path) do
    case Artifacts.open_verified_set(compile_path) do
      {:ok, set} -> set.artifact_digest
      {:error, _} -> nil
    end
  end

  defp compile_cure_deps([], _build_dir) do
    {:ok, %{roots: [], source_roots: [], package_sets: %{}}}
  end

  defp compile_cure_deps(dep_dirs, build_dir) do
    acc = %{roots: [], source_roots: [], package_sets: %{}}

    Enum.reduce_while(dep_dirs, {:ok, acc}, fn dep_dir, {:ok, state} ->
      abs_dep = Path.expand(dep_dir)
      dep_slug = abs_dep |> Path.basename() |> String.replace(~r/[^a-zA-Z0-9_-]/, "_")
      dep_out = Path.join([build_dir, "deps", dep_slug, "ebin"])

      with {:ok, project} <- Cure.Project.load(abs_dep),
           {:ok, _result} <-
             Cure.Project.compile_project(project,
               output_dir: dep_out,
               emit_events: false
             ),
           {:ok, verified} <- Artifacts.open_verified_set(dep_out),
           {:ok, transitive_sets} <- Cure.Project.dependency_artifact_sets(project) do
        transitive_roots =
          transitive_sets
          |> Map.values()
          |> Enum.map(& &1.root)

        pkg_name = project.name || dep_slug

        pkg_entry = %{
          root: verified.artifact_root,
          artifact_digest: verified.artifact_digest,
          exports: Map.get(verified.context, :package_exports, %{})
        }

        updated = %{
          roots: state.roots ++ transitive_roots ++ [verified.artifact_root],
          source_roots: state.source_roots ++ Cure.Project.compile_roots(project),
          package_sets:
            state.package_sets
            |> Map.merge(transitive_sets)
            |> Map.put(pkg_name, pkg_entry)
        }

        {:cont, {:ok, updated}}
      else
        {:error, reason} ->
          diag = to_mix_diagnostic(reason, Path.join(abs_dep, "Cure.toml"))
          Mix.shell().error(diag.message)
          {:halt, {:error, [diag]}}
      end
    end)
  end

  defp compile_local_sources(_config, _project_dir, _cure_paths, [], _dep_info, _build_dir) do
    {:ok, nil, false}
  end

  defp compile_local_sources(config, project_dir, cure_paths, local_files, dep_info, build_dir) do
    out_dir = Path.join([build_dir, "project", "ebin"])
    existing_roots = Enum.filter(cure_paths, &File.dir?/1)

    # Load compiled cure_deps BEAMs into the VM before sweeping local sources
    # so macro expansion or compile-time evaluation can reach them.
    Enum.each(dep_info.roots, fn root ->
      _ = Artifacts.load_verified_set(root)
    end)

    sweep_opts =
      [
        module_pipeline: :canonical,
        source_roots: Enum.uniq(existing_roots ++ dep_info.source_roots),
        source_paths: local_files,
        output_dir: out_dir,
        kind: :project,
        repair: true,
        verify_stdlib: true,
        stdlib_artifact_digest: Artifacts.stdlib_fingerprint()
      ]
      |> maybe_put_edition(config, project_dir)
      |> maybe_put_package_sets(dep_info.package_sets)

    case Artifacts.sweep(sweep_opts) do
      {:ok, result} ->
        handle_sweep_ok(result, existing_roots)

      {:error, {:artifact_sweep_failed, errors}} ->
        diagnostics = Enum.map(errors, &sweep_error_diagnostic(&1, local_files))
        {:error, diagnostics}

      {:error, reason} ->
        d = to_mix_diagnostic(reason, hd(local_files))
        Mix.shell().error(d.message)
        {:error, [d]}
    end
  end

  defp handle_sweep_ok(%{cycles: [_ | _] = cycles}, existing_roots) do
    diagnostics =
      Enum.map(cycles, fn cycle ->
        d = to_mix_diagnostic({:import_cycle, cycle}, hd(existing_roots))
        Mix.shell().error(d.message)
        d
      end)

    {:error, diagnostics}
  end

  defp handle_sweep_ok(result, _existing_roots) do
    changed? = map_size(result.rebuilt) > 0 or map_size(result.removed) > 0

    if changed? do
      Mix.shell().info(
        "Compiled #{map_size(result.rebuilt)} Cure file(s) " <>
          "(#{length(result.reused)} up-to-date)"
      )
    end

    {:ok, result.artifact_root, changed?}
  end

  defp sweep_error_diagnostic({target, reason}, local_files) do
    file =
      if is_binary(target) and File.regular?(target),
        do: target,
        else: hd(local_files)

    diagnostic = to_mix_diagnostic(reason, file)
    Mix.shell().error(diagnostic.message)
    diagnostic
  end

  defp maybe_put_edition(opts, config, project_dir) do
    cond do
      is_binary(Keyword.get(config, :cure_edition)) ->
        Keyword.put(opts, :edition, Keyword.fetch!(config, :cure_edition))

      File.regular?(Path.join(project_dir, "Cure.toml")) ->
        Keyword.put(opts, :project_dir, project_dir)

      true ->
        opts
    end
  end

  defp maybe_put_package_sets(opts, sets) when map_size(sets) == 0, do: opts

  defp maybe_put_package_sets(opts, sets) do
    digests = Map.new(sets, fn {name, set} -> {name, set.artifact_digest} end)

    opts
    |> Keyword.put(:package_artifact_sets, sets)
    |> Keyword.put(:package_artifact_digests, digests)
  end

  defp stage_into_compile_path([], _compile_path), do: {:ok, nil}

  defp stage_into_compile_path([single_root], compile_path) do
    Artifacts.copy_verified_flat(single_root, compile_path)
  end

  defp stage_into_compile_path(roots, compile_path) do
    Artifacts.merge_verified_flat(Enum.uniq(roots), compile_path)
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

  defp to_mix_diagnostic(reason, file) do
    {diagnostic, registry} = Host.to_diagnostic(reason, file)

    rendered =
      Sink.new(format: :plain, color: :auto, width: 80, registry: registry)
      |> Sink.render(diagnostic)

    %Diagnostic{
      file: Path.expand(file),
      severity: :error,
      message: rendered,
      position: nil,
      compiler_name: "cure"
    }
  end
end
