defmodule MixCure.Backend.Library do
  @moduledoc """
  In-process compilation and stdlib-loading backend backed by the `:cure`
  Elixir application.

  Used when `USE_CURE_RELEASE=false` (or `"0"`) and `:cure` is installed as a
  Mix dependency.
  """

  alias Mix.Task.Compiler.Diagnostic

  @doc """
  Return `true` when the `:cure` Elixir application is available in this VM.
  """
  @spec available?() :: boolean()
  def available?, do: Code.ensure_loaded?(Cure.Compiler.Artifacts)

  if Code.ensure_loaded?(Cure.Compiler.Artifacts) do
    alias Cure.Compiler.Artifacts
    alias Cure.Diagnostic.{Host, Sink}
    alias Cure.Stdlib.Preload

    @doc """
    Preload the Cure standard library via `Cure.Stdlib.Preload.preload/1`.
    """
    @spec ensure_stdlib(keyword()) :: :ok | {:error, term()}
    def ensure_stdlib(opts) when is_list(opts) do
      opts = Keyword.put_new(opts, :kind, :all)
      Preload.preload(opts)
    end

    @doc """
    Compile `cure_deps` and `local_files` in-process via `:cure` and stage
    verified BEAM artifacts flat into `compile_path`.
    """
    @spec compile_all(
            keyword(),
            Path.t(),
            Path.t(),
            [Path.t()],
            [Path.t()],
            [Path.t()],
            boolean(),
            Path.t()
          ) :: {:ok | :noop | :error, [Diagnostic.t()]}
    # credo:disable-for-next-line Credo.Check.Refactor.FunctionArity
    def compile_all(
          config,
          compile_path,
          project_dir,
          cure_paths,
          local_files,
          cure_deps,
          force?,
          build_dir
        ) do
      ensure_cure_started!()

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

    defp to_mix_diagnostic(reason, file) do
      {diagnostic, registry} = Host.to_diagnostic(reason, file)

      rendered =
        Sink.new(format: :plain, color: :auto, width: 80, registry: registry)
        |> Sink.render(diagnostic)

      %Diagnostic{
        file: Path.expand(file),
        severity: :error,
        message: rendered,
        position: 0,
        compiler_name: "cure"
      }
    end
  else
    @doc """
    Returns `{:error, :cure_library_unavailable}` when `:cure` is not in deps
    (the default release mode).
    """
    @spec ensure_stdlib(keyword()) :: {:error, :cure_library_unavailable}
    def ensure_stdlib(_opts), do: {:error, :cure_library_unavailable}

    @doc """
    Returns an error diagnostic when `:cure` is not in deps.
    """
    @spec compile_all(
            keyword(),
            Path.t(),
            Path.t(),
            [Path.t()],
            [Path.t()],
            [Path.t()],
            boolean(),
            Path.t()
          ) :: {:error, [Diagnostic.t()]}
    # credo:disable-for-next-line Credo.Check.Refactor.FunctionArity
    def compile_all(
          _config,
          _compile_path,
          project_dir,
          _cure_paths,
          _local_files,
          _cure_deps,
          _force?,
          _build_dir
        ) do
      message =
        "The :cure Elixir dependency is not available in this build. " <>
          "Either set USE_CURE_RELEASE=false and fetch :cure, or use cure_backend: :cli."

      Mix.shell().error(message)

      {:error,
       [
         %Diagnostic{
           file: Path.join(project_dir, "mix.exs"),
           severity: :error,
           message: message,
           position: 0,
           compiler_name: "cure"
         }
       ]}
    end
  end
end
