defmodule MlKemDemoTest do
  use ExUnit.Case, async: true

  describe "FIPS 203 parameter sizes" do
    test "reports exact key and ciphertext byte sizes for all variants" do
      assert MlKemDemo.sizes(:ml_kem_512) == %{ek: 800, dk: 1632, ct: 768}
      assert MlKemDemo.sizes(:ml_kem_768) == %{ek: 1184, dk: 2400, ct: 1088}
      assert MlKemDemo.sizes(:ml_kem_1024) == %{ek: 1568, dk: 3168, ct: 1568}
    end
  end

  describe "deterministic roundtrip" do
    test "keygen_from -> encapsulate_from -> decapsulate recovers the shared secret" do
      d = for i <- 0..31, into: <<>>, do: <<rem(7 + i * 13, 256)>>
      z = for i <- 0..31, into: <<>>, do: <<rem(14 + i * 13, 256)>>
      m = for i <- 0..31, into: <<>>, do: <<rem(21 + i * 13, 256)>>

      {ek, dk} = MlKemDemo.keygen_from(d, z, :ml_kem_512)
      assert byte_size(ek) == 800
      assert byte_size(dk) == 1632

      {shared_sender, ct} = MlKemDemo.encapsulate_from(ek, m, :ml_kem_512)
      assert byte_size(shared_sender) == 32
      assert byte_size(ct) == 768

      shared_receiver = MlKemDemo.decapsulate(dk, ct, :ml_kem_512)
      assert shared_receiver == shared_sender
    end
  end

  describe "randomized roundtrip" do
    test "ML-KEM-768 key exchange succeeds" do
      result = MlKemDemo.roundtrip(:ml_kem_768)

      assert result.variant == :ml_kem_768
      assert result.match? == true
      assert byte_size(result.shared_secret) == 32
      assert result.sizes == %{ek: 1184, dk: 2400, ct: 1088}
    end
  end

  describe "implicit rejection (IND-CCA2)" do
    test "a single flipped ciphertext bit produces a different 32-byte key" do
      {ek, dk} = MlKemDemo.keygen(:ml_kem_512)
      {honest_secret, <<first_byte, rest::binary>> = ct} = MlKemDemo.encapsulate(ek, :ml_kem_512)
      tampered_ct = <<Bitwise.bxor(first_byte, 1), rest::binary>>

      assert MlKemDemo.decapsulate(dk, ct, :ml_kem_512) == honest_secret

      rejected_secret = MlKemDemo.decapsulate(dk, tampered_ct, :ml_kem_512)
      assert byte_size(rejected_secret) == 32
      refute rejected_secret == honest_secret
    end
  end
end
