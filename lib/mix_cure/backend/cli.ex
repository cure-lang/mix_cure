defmodule MixCure.Backend.CLI do
  @moduledoc """
  Zero-dependency compilation and stdlib-loading backend that shells out to a
  standalone `cure` release executable.

  This is the default backend (requiring zero runtime dependencies). It is also
  selected whenever `cure_backend: :cli` is set in `mix.exs` or `:cure` is not
  present as an Elixir dependency.

  ## Executable resolution

  The `cure` binary is located in the following order:

    1. `:cure_bin` option in `mix.exs` project config (or `opts`)
    2. `CURE_BIN` environment variable
    3. `cure` found on `PATH` via `System.find_executable/1`
    4. `$CURE_HOME/cure` if `CURE_HOME` is set

  ## Stdlib BEAM resolution

  When `MixCure.ensure_stdlib/1` runs under this backend, precompiled
  `Cure.Std.*.beam` modules are located in the following order:

    1. `:stdlib_dir` option passed to `ensure_stdlib/1`
    2. `Application.get_env(:mix_cure, :stdlib_dir)`
    3. `CURE_LIB` environment variable
    4. `$CURE_HOME/priv/ebin` and `$CURE_HOME/_build/cure/ebin`
    5. `priv/ebin` and `_build/cure/ebin` next to the resolved `cure` binary
    6. `_build/cure/ebin` in the current working directory
  """

  alias Mix.Task.Compiler.Diagnostic
  alias MixCure.Backend

  @doc """
  Locate the `cure` executable path, or return `{:error, :cure_binary_not_found}`.
  """
  @spec find_executable(keyword()) :: {:ok, Path.t()} | {:error, :cure_binary_not_found}
  def find_executable(config \\ []) when is_list(config) do
    candidates =
      [
        Keyword.get(config, :cure_bin),
        env_non_empty("CURE_BIN"),
        System.find_executable("cure"),
        cure_home_executable()
      ]
      |> Enum.reject(&is_nil/1)

    case Enum.find(candidates, &executable_file?/1) do
      nil -> {:error, :cure_binary_not_found}
      path -> {:ok, Path.expand(path)}
    end
  end

  @doc """
  Load precompiled Cure standard library BEAM modules from disk into the
  running VM without requiring the `:cure` OTP application.
  """
  @spec ensure_stdlib(keyword()) :: :ok | {:error, term()}
  def ensure_stdlib(opts \\ []) when is_list(opts) do
    force? = Keyword.get(opts, :force, false)

    case resolve_stdlib_beam_dir(opts) do
      {:ok, beam_dir} ->
        with :ok <- load_beams_from_dir(beam_dir, force?) do
          load_erlang_stdlib_helpers(beam_dir, opts, force?)
        end

      :error ->
        load_stdlib_from_escript(opts, force?)
    end
  end

  @doc """
  Compile `cure_deps` and `local_files` by invoking the standalone `cure`
  executable and staging the emitted `Cure.*.beam` files flat into
  `compile_path`.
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
    with {:ok, cure_bin} <- find_executable(config),
         {:ok, dep_roots} <- collect_dep_source_roots(cure_deps, project_dir) do
      if force?, do: File.rm_rf!(build_dir)

      previous_snapshot = snapshot_staged_beams(compile_path)
      out_dir = Path.join([build_dir, "project", "ebin"])
      existing_roots = Enum.filter(cure_paths, &File.dir?/1)
      targets = Enum.uniq(dep_roots ++ existing_roots)

      run_cure_compile(
        cure_bin,
        targets,
        out_dir,
        compile_path,
        project_dir,
        local_files,
        previous_snapshot,
        force?
      )
    else
      {:error, :cure_binary_not_found} ->
        msg =
          "Could not find the `cure` executable. Install Cure on PATH, " <>
            "set CURE_BIN / CURE_HOME, or configure :cure_bin in mix.exs."

        error_result(msg, Path.join(project_dir, "mix.exs"))

      {:error, {file, reason}} ->
        error_result(reason, file)
    end
  end

  # -- CLI invocation & staging ----------------------------------------------

  # credo:disable-for-next-line Credo.Check.Refactor.FunctionArity
  defp run_cure_compile(
         cure_bin,
         targets,
         out_dir,
         compile_path,
         project_dir,
         local_files,
         previous_snapshot,
         force?
       ) do
    File.mkdir_p!(out_dir)
    args = ["compile", "--output-dir", out_dir | targets]

    case System.cmd(cure_bin, args, cd: project_dir, stderr_to_stdout: true) do
      {output, 0} ->
        stage_and_diff(out_dir, compile_path, previous_snapshot, force?, output)

      {output, exit_code} ->
        fallback_file = List.first(local_files) || Path.join(project_dir, "mix.exs")
        message = format_cli_error(output, exit_code)
        error_result(message, fallback_file)
    end
  end

  defp stage_and_diff(out_dir, compile_path, previous_snapshot, force?, _output) do
    gen_dir = resolve_generation_dir(out_dir)
    File.mkdir_p!(compile_path)

    source_beams =
      gen_dir
      |> Path.join("Cure.*.beam")
      |> Path.wildcard()
      |> Enum.sort()

    staged_names = MapSet.new(source_beams, &Path.basename/1)

    # Remove stale Cure.*.beam files from previous compilations.
    compile_path
    |> Path.join("Cure.*.beam")
    |> Path.wildcard()
    |> Enum.each(fn existing ->
      unless MapSet.member?(staged_names, Path.basename(existing)) do
        File.rm(existing)
      end
    end)

    Enum.each(source_beams, fn src ->
      File.cp!(src, Path.join(compile_path, Path.basename(src)))
    end)

    stage_manifest!(gen_dir, compile_path)

    new_snapshot = snapshot_staged_beams(compile_path)
    changed? = force? or is_nil(previous_snapshot) or new_snapshot != previous_snapshot

    if changed? and source_beams != [] do
      Mix.shell().info("Compiled #{length(source_beams)} Cure module(s) via cure CLI")
    end

    status = if changed?, do: :ok, else: :noop
    {status, []}
  end

  defp stage_manifest!(gen_dir, compile_path) do
    manifest_name = Backend.manifest_filename()
    src_manifest = Path.join(gen_dir, manifest_name)
    dst_manifest = Path.join(compile_path, manifest_name)

    if File.regular?(src_manifest) do
      File.cp!(src_manifest, dst_manifest)
    else
      File.write!(dst_manifest, "cure_cli_manifest_v1\n")
    end
  end

  defp snapshot_staged_beams(compile_path) do
    manifest_path = Path.join(compile_path, Backend.manifest_filename())

    if File.regular?(manifest_path) do
      compile_path
      |> Path.join("Cure.*.beam")
      |> Path.wildcard()
      |> Enum.sort()
      |> Map.new(fn path ->
        {Path.basename(path), :crypto.hash(:sha256, File.read!(path))}
      end)
    else
      nil
    end
  end

  defp collect_dep_source_roots(cure_deps, project_dir) do
    Enum.reduce_while(cure_deps, {:ok, []}, fn dep_dir, {:ok, acc} ->
      abs_dep = Path.expand(dep_dir, project_dir)

      if File.dir?(abs_dep) do
        roots = dep_source_dirs(abs_dep)
        {:cont, {:ok, acc ++ roots}}
      else
        {:halt,
         {:error,
          {Path.join(abs_dep, "Cure.toml"), "Cure dependency directory not found: #{abs_dep}"}}}
      end
    end)
  end

  defp dep_source_dirs(abs_dep) do
    candidates =
      ["lib", "proofs"]
      |> Enum.map(&Path.join(abs_dep, &1))
      |> Enum.filter(&File.dir?/1)

    case candidates do
      [] -> [abs_dep]
      dirs -> dirs
    end
  end

  # -- Stdlib resolution & loading -------------------------------------------

  defp resolve_stdlib_beam_dir(opts) do
    candidates =
      [
        Keyword.get(opts, :stdlib_dir),
        Application.get_env(:mix_cure, :stdlib_dir),
        env_non_empty("CURE_LIB")
      ] ++
        cure_home_beam_dirs() ++
        executable_beam_dirs(opts) ++
        [Path.expand("_build/cure/ebin")]

    candidates
    |> Enum.reject(&is_nil/1)
    |> Enum.map(&resolve_generation_dir/1)
    |> Enum.uniq()
    |> Enum.find(&contains_stdlib_beams?/1)
    |> case do
      nil -> :error
      dir -> {:ok, dir}
    end
  end

  defp contains_stdlib_beams?(dir) do
    File.dir?(dir) and Path.wildcard(Path.join(dir, "Cure.Std.*.beam")) != []
  end

  defp load_beams_from_dir(beam_dir, force?) do
    beam_dir
    |> Path.join("Cure.*.beam")
    |> Path.wildcard()
    |> Enum.sort()
    |> load_beam_files(force?)
  end

  defp load_beam_files(paths, force?) do
    Enum.reduce_while(paths, :ok, fn path, :ok ->
      case maybe_load_beam(path, force?) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp load_erlang_stdlib_helpers(beam_dir, opts, force?) do
    case find_erlang_helper_beams(beam_dir, opts) do
      [_ | _] = paths ->
        load_beam_files(paths, force?)

      [] ->
        load_erlang_helpers_from_escript(opts, force?)
    end
  end

  defp find_erlang_helper_beams(beam_dir, opts) do
    candidates =
      [beam_dir] ++
        cure_home_erlang_ebin_dirs() ++
        executable_erlang_ebin_dirs(opts)

    candidates
    |> Enum.uniq()
    |> Enum.find_value([], fn dir ->
      case dir |> Path.join("cure_std_*.beam") |> Path.wildcard() |> Enum.sort() do
        [] -> nil
        paths -> paths
      end
    end)
  end

  defp load_stdlib_from_escript(opts, force?) do
    with {:ok, bin_path} <- find_executable(opts),
         {:ok, sections} <- :escript.extract(String.to_charlist(bin_path), []),
         archive when is_binary(archive) <- Keyword.get(sections, :archive),
         {:ok, entries} <- :zip.list_dir(archive),
         [_ | _] = names <- escript_stdlib_entries(entries),
         {:ok, files} <- :zip.unzip(archive, [:memory, {:file_list, names}]),
         :ok <- load_beam_binaries(files, force?) do
      load_erlang_helpers_from_escript(opts, force?)
    else
      {:error, _} = error -> error
      _ -> {:error, :stdlib_not_found}
    end
  end

  defp escript_stdlib_entries(entries) do
    for {:zip_file, name, _, _, _, _} <- entries,
        str = to_string(name),
        String.starts_with?(Path.basename(str), "Cure."),
        String.ends_with?(str, ".beam") do
      name
    end
  end

  defp load_erlang_helpers_from_escript(opts, force?) do
    with {:ok, bin_path} <- find_executable(opts),
         {:ok, sections} <- :escript.extract(String.to_charlist(bin_path), []),
         archive when is_binary(archive) <- Keyword.get(sections, :archive),
         {:ok, entries} <- :zip.list_dir(archive),
         [_ | _] = names <- escript_helper_entries(entries),
         {:ok, files} <- :zip.unzip(archive, [:memory, {:file_list, names}]) do
      load_beam_binaries(files, force?)
    else
      _ -> :ok
    end
  end

  defp load_beam_binaries(files, force?) do
    Enum.reduce_while(files, :ok, fn {entry_name, binary}, :ok ->
      case maybe_load_beam_binary(to_string(entry_name), binary, force?) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp escript_helper_entries(entries) do
    for {:zip_file, name, _, _, _, _} <- entries,
        str = to_string(name),
        String.starts_with?(Path.basename(str), "cure_std_"),
        String.ends_with?(str, ".beam") do
      name
    end
  end

  defp maybe_load_beam(path, force?) do
    maybe_load_beam_binary(path, File.read!(path), force?)
  end

  defp maybe_load_beam_binary(path, binary, force?) do
    mod = path |> Path.basename(".beam") |> String.to_atom()

    if not force? and match?({:file, _}, :code.is_loaded(mod)) do
      :ok
    else
      case :code.load_binary(mod, String.to_charlist(path), binary) do
        {:module, ^mod} -> :ok
        {:error, reason} -> {:error, {mod, reason}}
      end
    end
  end

  defp cure_home_erlang_ebin_dirs do
    case env_non_empty("CURE_HOME") do
      nil ->
        []

      home ->
        [
          Path.join([home, "_build", "prod", "lib", "cure", "ebin"]),
          Path.join([home, "_build", "dev", "lib", "cure", "ebin"]),
          Path.join([home, "lib", "cure", "ebin"])
        ]
    end
  end

  defp executable_erlang_ebin_dirs(opts) do
    case find_executable(opts) do
      {:ok, bin_path} ->
        real_dir = bin_path |> resolve_symlinks() |> Path.dirname()

        [
          Path.join([real_dir, "_build", "prod", "lib", "cure", "ebin"]),
          Path.join([real_dir, "_build", "dev", "lib", "cure", "ebin"]),
          Path.expand(Path.join([real_dir, "..", "lib", "cure", "ebin"]))
        ]

      {:error, _} ->
        []
    end
  end

  defp resolve_generation_dir(dir) do
    current_file = Path.join(dir, "current")

    if File.regular?(current_file) do
      gen_id = current_file |> File.read!() |> String.trim()
      gen_dir = Path.join([dir, ".cure_generations", gen_id])
      if File.dir?(gen_dir), do: gen_dir, else: dir
    else
      dir
    end
  end

  defp cure_home_beam_dirs do
    case env_non_empty("CURE_HOME") do
      nil ->
        []

      home ->
        [
          Path.join([home, "priv", "ebin"]),
          Path.join([home, "_build", "cure", "ebin"])
        ]
    end
  end

  defp executable_beam_dirs(opts) do
    case find_executable(opts) do
      {:ok, bin_path} ->
        real_dir = bin_path |> resolve_symlinks() |> Path.dirname()

        [
          Path.join([real_dir, "priv", "ebin"]),
          Path.join([real_dir, "_build", "cure", "ebin"]),
          Path.expand(Path.join([real_dir, "..", "lib", "cure", "priv", "ebin"]))
        ]

      {:error, _} ->
        []
    end
  end

  defp resolve_symlinks(path, depth \\ 10)
  defp resolve_symlinks(path, 0), do: path

  defp resolve_symlinks(path, depth) do
    case File.read_link(path) do
      {:ok, target} ->
        resolved = Path.expand(target, Path.dirname(path))
        resolve_symlinks(resolved, depth - 1)

      {:error, _} ->
        path
    end
  end

  defp cure_home_executable do
    case env_non_empty("CURE_HOME") do
      nil -> nil
      home -> Path.join(home, "cure")
    end
  end

  defp executable_file?(path) when is_binary(path) do
    File.regular?(path) and not File.dir?(path)
  end

  defp env_non_empty(var) do
    case System.get_env(var) do
      value when is_binary(value) ->
        trimmed = String.trim(value)
        if trimmed == "", do: nil, else: trimmed

      _ ->
        nil
    end
  end

  defp format_cli_error(output, exit_code) do
    trimmed = String.trim(output)

    if trimmed == "" do
      "cure compile exited with status #{exit_code}"
    else
      trimmed
    end
  end

  defp error_result(message, file) do
    Mix.shell().error(message)

    {:error,
     [
       %Diagnostic{
         file: Path.expand(file),
         severity: :error,
         message: message,
         position: 0,
         compiler_name: "cure"
       }
     ]}
  end
end
