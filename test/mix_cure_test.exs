defmodule MixCureTest do
  use ExUnit.Case, async: true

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

  describe "stdlib helpers" do
    test "ensure_stdlib/1 and ensure_stdlib!/1 load Cure stdlib modules" do
      assert :ok == MixCure.ensure_stdlib(kind: :option)
      assert :ok == MixCure.ensure_stdlib!(kind: :option)
      assert MixCure.loaded?("Std.Option")
    end

    test "call/3 invokes exported Cure stdlib functions" do
      assert MixCure.call("Std.Option", :is_some, [{:some, 42}]) == true
      assert MixCure.call("Std.Option", :is_none, [:none]) == true
      assert MixCure.call("Std.Option", :unwrap, [:none, 99]) == 99
    end
  end
end
