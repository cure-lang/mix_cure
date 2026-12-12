defmodule MlKemDemo do
  @moduledoc """
  Example Elixir facade over the `cure-ml-kem` (FIPS 203 ML-KEM) Cure library,
  compiled and loaded via `MixCure`.
  """

  @ml_kem :"Cure.MlKem"

  @type variant :: :ml_kem_512 | :ml_kem_768 | :ml_kem_1024

  @doc """
  Return the Cure `MlKem.Kpke.Params` record for the given ML-KEM parameter set.
  """
  @spec params(variant()) :: tuple()
  def params(:ml_kem_512), do: @ml_kem.params512()
  def params(:ml_kem_768), do: @ml_kem.params768()
  def params(:ml_kem_1024), do: @ml_kem.params1024()

  @doc """
  Return the expected byte sizes of the encapsulation key (`:ek`),
  decapsulation key (`:dk`), and ciphertext (`:ct`) for `variant`.
  """
  @spec sizes(variant()) :: %{ek: pos_integer(), dk: pos_integer(), ct: pos_integer()}
  def sizes(variant \\ :ml_kem_768) do
    p = params(variant)

    %{
      ek: @ml_kem.ek_bytes(p),
      dk: @ml_kem.dk_bytes(p),
      ct: @ml_kem.ct_bytes(p)
    }
  end

  @doc """
  Generate a fresh `{encapsulation_key, decapsulation_key}` pair using the
  BEAM's CSPRNG (`ML-KEM.KeyGen`).
  """
  @spec keygen(variant()) :: {binary(), binary()}
  def keygen(variant \\ :ml_kem_768) do
    @ml_kem.keygen(params(variant))
  end

  @doc """
  Deterministically derive `{encapsulation_key, decapsulation_key}` from two
  32-byte seeds `d` and `z` (`ML-KEM.KeyGen_internal`).
  """
  @spec keygen_from(binary(), binary(), variant()) :: {binary(), binary()}
  def keygen_from(<<_::binary-size(32)>> = d, <<_::binary-size(32)>> = z, variant \\ :ml_kem_768) do
    @ml_kem.keygen_from(d, z, params(variant))
  end

  @doc """
  Encapsulate a fresh 32-byte shared secret under `ek`, returning
  `{shared_secret, ciphertext}` (`ML-KEM.Encaps`).
  """
  @spec encapsulate(binary(), variant()) :: {binary(), binary()}
  def encapsulate(ek, variant \\ :ml_kem_768) when is_binary(ek) do
    @ml_kem.encapsulate(ek, params(variant))
  end

  @doc """
  Deterministically encapsulate from a 32-byte message `m`, returning
  `{shared_secret, ciphertext}` (`ML-KEM.Encaps_internal`).
  """
  @spec encapsulate_from(binary(), binary(), variant()) :: {binary(), binary()}
  def encapsulate_from(ek, <<_::binary-size(32)>> = m, variant \\ :ml_kem_768)
      when is_binary(ek) do
    @ml_kem.encapsulate_from(ek, m, params(variant))
  end

  @doc """
  Decapsulate `ciphertext` with `dk`, returning a 32-byte shared secret
  (`ML-KEM.Decaps`). On tampered ciphertexts, ML-KEM performs implicit
  rejection and returns a pseudorandom key derived from the secret seed `z`.
  """
  @spec decapsulate(binary(), binary(), variant()) :: binary()
  def decapsulate(dk, ciphertext, variant \\ :ml_kem_768)
      when is_binary(dk) and is_binary(ciphertext) do
    @ml_kem.decapsulate(dk, ciphertext, params(variant))
  end

  @doc """
  Run a complete keygen -> encapsulate -> decapsulate exchange and return a
  summary map showing both parties agreed on the same 32-byte shared secret.
  """
  @spec roundtrip(variant()) :: %{
          variant: variant(),
          shared_secret: binary(),
          match?: boolean(),
          sizes: %{ek: non_neg_integer(), dk: non_neg_integer(), ct: non_neg_integer()}
        }
  def roundtrip(variant \\ :ml_kem_768) do
    {ek, dk} = keygen(variant)
    {sender_secret, ciphertext} = encapsulate(ek, variant)
    receiver_secret = decapsulate(dk, ciphertext, variant)

    %{
      variant: variant,
      shared_secret: receiver_secret,
      match?: sender_secret == receiver_secret,
      sizes: %{
        ek: byte_size(ek),
        dk: byte_size(dk),
        ct: byte_size(ciphertext)
      }
    }
  end
end
