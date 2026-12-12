defmodule MixCureTest do
  use ExUnit.Case, async: false

  alias MixCure.Backend.{CLI, Library}

  describe "module/1" do
    test "prefixes bare Cure module names with Cure." do
      assert MixCure.module("Acme.Money") == :"Cure.Acme.Money"
      assert MixCure.module(:"Acme.Money") == :"Cure.Acme.Money"
    end

    test "does not double-prefix names already starting with Cure." do
      assert MixCure.module("Cure.Std.Option") == :"Cure.Std.Option"
      assert MixCure.module(:"Cure.Std.Option") == :"Cure.Std.Option"
    end
  end

  describe "backend resolution" do
    test "honours explicit :cure_backend option" do
      assert MixCure.backend(cure_backend: :cli) == CLI
      assert MixCure.backend(cure_backend: :library) == Library

      assert_raise ArgumentError, ~r/invalid :cure_backend/, fn ->
        MixCure.backend(cure_backend: :unknown)
      end
    end

    test "defaults to CLI release mode and switches to Library when USE_CURE_RELEASE=false" do
      previous = System.get_env("USE_CURE_RELEASE")

      on_exit(fn ->
        if previous,
          do: System.put_env("USE_CURE_RELEASE", previous),
          else: System.delete_env("USE_CURE_RELEASE")
      end)

      System.delete_env("USE_CURE_RELEASE")
      assert MixCure.release_mode?()
      assert MixCure.backend() == CLI

      System.put_env("USE_CURE_RELEASE", "true")
      assert MixCure.release_mode?()
      assert MixCure.backend() == CLI

      System.put_env("USE_CURE_RELEASE", "false")
      refute MixCure.release_mode?()

      expected =
        if Library.available?(),
          do: Library,
          else: CLI

      assert MixCure.backend() == expected

      System.put_env("USE_CURE_RELEASE", "0")
      refute MixCure.release_mode?()
    end
  end

  describe "stdlib helpers" do
    test "ensure_stdlib/1 and ensure_stdlib!/1 load Cure stdlib modules" do
      assert :ok == MixCure.ensure_stdlib(kind: :option)
      assert :ok == MixCure.ensure_stdlib!(kind: :option)
      assert MixCure.loaded?("Std.Option")
    end

    test "ensure_stdlib/1 works via CLI backend" do
      assert :ok == MixCure.ensure_stdlib(cure_backend: :cli, force: true)
      assert MixCure.loaded?("Std.Option")
      assert match?({:file, _}, :code.is_loaded(:cure_std_nat))
      assert :cure_std_nat.of_int(32) == 32
    end

    test "ensure_stdlib/1 falls back to bundled Cure.*.beam entries inside a standalone escript" do
      tmp = Path.join(System.tmp_dir!(), "mix_cure_escript_#{System.unique_integer([:positive])}")
      File.mkdir_p!(tmp)
      on_exit(fn -> File.rm_rf!(tmp) end)

      mod = :"Cure.Std.EscriptFallbackProbe"

      {:module, ^mod, beam, _} =
        defmodule :"Cure.Std.EscriptFallbackProbe" do
          def ping, do: :pong
        end

      :code.purge(mod)
      :code.delete(mod)

      escript_path = Path.join(tmp, "cure")

      :ok =
        :escript.create(String.to_charlist(escript_path), [
          {:shebang, :default},
          {:archive, [{~c"cure/priv/ebin/Cure.Std.EscriptFallbackProbe.beam", beam}], []}
        ])

      File.chmod!(escript_path, 0o755)

      prev_home = System.get_env("CURE_HOME")
      prev_lib = System.get_env("CURE_LIB")

      on_exit(fn ->
        if prev_home,
          do: System.put_env("CURE_HOME", prev_home),
          else: System.delete_env("CURE_HOME")

        if prev_lib, do: System.put_env("CURE_LIB", prev_lib), else: System.delete_env("CURE_LIB")
        :code.purge(mod)
        :code.delete(mod)
      end)

      System.delete_env("CURE_HOME")
      System.delete_env("CURE_LIB")

      File.cd!(tmp, fn ->
        assert :ok ==
                 MixCure.ensure_stdlib(cure_backend: :cli, cure_bin: escript_path, force: true)

        assert MixCure.loaded?("Std.EscriptFallbackProbe")
        assert MixCure.call("Std.EscriptFallbackProbe", :ping, []) == :pong
      end)
    end

    test "call/3 invokes exported Cure stdlib functions" do
      assert :ok == MixCure.ensure_stdlib(kind: :option)
      assert MixCure.call("Std.Option", :is_some, [{:some, 42}]) == true
      assert MixCure.call("Std.Option", :is_none, [:none]) == true
      assert MixCure.call("Std.Option", :unwrap, [:none, 99]) == 99
    end
  end
end
