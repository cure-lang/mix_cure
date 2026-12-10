defmodule Mix.Tasks.Compile.CureTest do
  use ExUnit.Case, async: false

  alias Mix.Task.Compiler.Diagnostic
  alias Mix.Tasks.Compile.Cure, as: CureCompiler
  alias MixCure.Backend

  setup do
    tmp_root =
      Path.join(
        System.tmp_dir!(),
        "mix_cure_test_#{System.unique_integer([:positive, :monotonic])}"
      )

    File.mkdir_p!(tmp_root)
    on_exit(fn -> File.rm_rf(tmp_root) end)

    {:ok, tmp_root: tmp_root}
  end

  test "returns {:noop, []} when there are no .cure files or cure_deps", %{tmp_root: root} do
    compile_path = Path.join(root, "ebin")
    build_dir = Path.join(root, "_build/cure_mix")
    File.mkdir_p!(Path.join(root, "lib"))

    config = [cure_paths: ["lib"], cure_deps: [], cure_build_dir: build_dir]

    assert {:noop, []} =
             CureCompiler.compile_project(config, compile_path, project_dir: root)
  end

  test "compiles local .cure files, supports incremental noop, force, and clean", %{
    tmp_root: root
  } do
    assert_local_compile_lifecycle(root, [])
  end

  test "compiles a Cure.toml cure_dep and a local .cure consumer together", %{tmp_root: root} do
    assert_cure_dep_and_consumer(root, [])
  end

  test "returns structured Mix.Task.Compiler.Diagnostic on Cure type error", %{tmp_root: root} do
    assert_type_error_diagnostic(root, [])
  end

  describe "CLI release backend (cure_backend: :cli)" do
    test "compiles local .cure files, supports incremental noop, force, and clean", %{
      tmp_root: root
    } do
      assert_local_compile_lifecycle(root, cure_backend: :cli)
    end

    test "compiles a Cure.toml cure_dep and a local .cure consumer together", %{tmp_root: root} do
      assert_cure_dep_and_consumer(root, cure_backend: :cli)
    end

    test "returns structured Mix.Task.Compiler.Diagnostic on Cure type error", %{tmp_root: root} do
      assert_type_error_diagnostic(root, cure_backend: :cli)
    end

    test "returns a clear diagnostic when the cure binary cannot be found", %{tmp_root: root} do
      src_dir = Path.join(root, "cure_lib")
      compile_path = Path.join(root, "ebin")
      build_dir = Path.join(root, "_build/cure_mix")
      File.mkdir_p!(src_dir)

      File.write!(Path.join(src_dir, "ok.cure"), """
      mod MixCureFixture.MissingBin
        fn id(x: Int) -> Int = x
      """)

      config = [
        cure_backend: :cli,
        cure_bin: Path.join(root, "no_such_cure_binary"),
        cure_paths: ["cure_lib"],
        cure_deps: [],
        cure_build_dir: build_dir
      ]

      # Temporarily shadow PATH and CURE_BIN/CURE_HOME so fallback does not pick up a real binary
      previous_bin = System.get_env("CURE_BIN")
      previous_home = System.get_env("CURE_HOME")
      previous_path = System.get_env("PATH")

      on_exit(fn ->
        restore_env("CURE_BIN", previous_bin)
        restore_env("CURE_HOME", previous_home)
        restore_env("PATH", previous_path)
      end)

      System.delete_env("CURE_BIN")
      System.delete_env("CURE_HOME")
      System.put_env("PATH", root)

      assert {:error, [%Diagnostic{compiler_name: "cure", severity: :error} = diag]} =
               CureCompiler.compile_project(config, compile_path, project_dir: root)

      assert diag.message =~ "Could not find the `cure` executable"
    end
  end

  # -- Shared assertions -----------------------------------------------------

  defp assert_local_compile_lifecycle(root, extra_config) do
    src_dir = Path.join(root, "cure_lib")
    compile_path = Path.join(root, "ebin")
    build_dir = Path.join(root, "_build/cure_mix")

    File.mkdir_p!(src_dir)
    File.mkdir_p!(compile_path)

    # Plant a non-Cure BEAM file to verify clean_project/2 preserves it.
    unrelated_beam = Path.join(compile_path, "Elixir.Unrelated.beam")
    File.write!(unrelated_beam, "not-cure")

    File.write!(Path.join(src_dir, "math.cure"), """
    mod MixCureFixture.Math
      use Std.Option

      fn safe_div(a: Int, b: Int) -> Option(Int) =
        pickup
          b == 0 -> None()
          else -> Some(a / b)
    """)

    config =
      Keyword.merge(
        [
          cure_paths: ["cure_lib"],
          cure_deps: [],
          cure_build_dir: build_dir
        ],
        extra_config
      )

    assert {:ok, []} =
             CureCompiler.compile_project(config, compile_path, project_dir: root)

    beam_path = Path.join(compile_path, "Cure.MixCureFixture.Math.beam")
    assert File.regular?(beam_path)
    assert File.regular?(Path.join(compile_path, Backend.manifest_filename()))

    # Load the freshly staged BEAM and invoke it from Elixir.
    assert :ok = MixCure.ensure_stdlib(extra_config)

    {:module, mod} =
      :code.load_binary(
        :"Cure.MixCureFixture.Math",
        String.to_charlist(beam_path),
        File.read!(beam_path)
      )

    assert mod.safe_div(10, 2) == {:some, 5}
    assert mod.safe_div(10, 0) == :none

    # Second run with no changes is a :noop.
    assert {:noop, []} =
             CureCompiler.compile_project(config, compile_path, project_dir: root)

    # --force rebuilds and returns :ok.
    assert {:ok, []} =
             CureCompiler.compile_project(config, compile_path,
               project_dir: root,
               force: true
             )

    # clean_project removes Cure BEAMs & manifest but leaves Elixir BEAMs intact.
    assert :ok = CureCompiler.clean_project(config, compile_path)
    refute File.exists?(beam_path)
    refute File.exists?(Path.join(compile_path, Backend.manifest_filename()))
    refute File.exists?(build_dir)
    assert File.regular?(unrelated_beam)
  end

  defp assert_cure_dep_and_consumer(root, extra_config) do
    dep_dir = Path.join(root, "deps/tiny_math")
    dep_lib = Path.join(dep_dir, "lib")
    app_lib = Path.join(root, "cure_lib")
    compile_path = Path.join(root, "ebin")
    build_dir = Path.join(root, "_build/cure_mix")

    File.mkdir_p!(dep_lib)
    File.mkdir_p!(app_lib)

    File.write!(Path.join(dep_dir, "Cure.toml"), """
    [project]
    name = "tiny_math"
    version = "0.1.0"
    edition = "2026"
    """)

    File.write!(Path.join(dep_lib, "arith.cure"), """
    mod TinyMath.Arith
      fn triple(x: Int) -> Int = x * 3
    """)

    File.write!(Path.join(app_lib, "caller.cure"), """
    mod MixCureFixture.Caller
      use TinyMath.Arith

      fn triple_plus_one(x: Int) -> Int = triple(x) + 1
    """)

    config =
      Keyword.merge(
        [
          cure_paths: ["cure_lib"],
          cure_deps: [dep_dir],
          cure_build_dir: build_dir
        ],
        extra_config
      )

    assert {:ok, []} =
             CureCompiler.compile_project(config, compile_path, project_dir: root)

    dep_beam = Path.join(compile_path, "Cure.TinyMath.Arith.beam")
    caller_beam = Path.join(compile_path, "Cure.MixCureFixture.Caller.beam")
    assert File.regular?(dep_beam)
    assert File.regular?(caller_beam)

    {:module, _} =
      :code.load_binary(
        :"Cure.TinyMath.Arith",
        String.to_charlist(dep_beam),
        File.read!(dep_beam)
      )

    {:module, caller} =
      :code.load_binary(
        :"Cure.MixCureFixture.Caller",
        String.to_charlist(caller_beam),
        File.read!(caller_beam)
      )

    assert caller.triple_plus_one(4) == 13
  end

  defp assert_type_error_diagnostic(root, extra_config) do
    src_dir = Path.join(root, "cure_lib")
    compile_path = Path.join(root, "ebin")
    build_dir = Path.join(root, "_build/cure_mix")

    File.mkdir_p!(src_dir)

    File.write!(Path.join(src_dir, "broken.cure"), """
    mod MixCureFixture.Broken
      fn bad(x: Int) -> String = x + 1
    """)

    config =
      Keyword.merge(
        [
          cure_paths: ["cure_lib"],
          cure_deps: [],
          cure_build_dir: build_dir
        ],
        extra_config
      )

    assert {:error, [%Diagnostic{compiler_name: "cure", severity: :error} = diag | _]} =
             CureCompiler.compile_project(config, compile_path, project_dir: root)

    assert is_binary(diag.message) and byte_size(diag.message) > 0
  end

  defp restore_env(var, nil), do: System.delete_env(var)
  defp restore_env(var, value), do: System.put_env(var, value)
end
