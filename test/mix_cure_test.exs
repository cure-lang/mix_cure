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

    test "call/3 invokes exported Cure stdlib functions" do
      assert :ok == MixCure.ensure_stdlib(kind: :option)
      assert MixCure.call("Std.Option", :is_some, [{:some, 42}]) == true
      assert MixCure.call("Std.Option", :is_none, [:none]) == true
      assert MixCure.call("Std.Option", :unwrap, [:none, 99]) == 99
    end
  end
end
