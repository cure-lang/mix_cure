defmodule MixCure.Backend do
  @moduledoc """
  Selects the compilation and stdlib-loading backend used by `MixCure`.

  Two backends are supported:

    * `MixCure.Backend.CLI` (`:cli`, **default**) — shells out to the
      standalone `cure` executable and loads stdlib BEAMs from disk, requiring
      zero runtime dependencies.
    * `MixCure.Backend.Library` (`:library`) — calls the `:cure` Elixir
      application directly in-process when `USE_CURE_RELEASE=false` (or `"0"`).

  Backend selection priority:

    1. Explicit `:cure_backend` option (`:cli` or `:library`) in `mix.exs`
       project config or passed in `opts`.
    2. `USE_CURE_RELEASE` environment variable — defaults to release mode
       (`:cli`); set `USE_CURE_RELEASE=false` (or `"0"`) to include `:cure` as
       a Mix dependency and use `:library`.
    3. Automatic fallback — `:cli` whenever `:cure` is not compiled and loaded.
  """

  alias MixCure.Backend.{CLI, Library}

  @manifest_filename ".cure_manifest"

  @doc """
  Return the Cure build manifest filename (`#{inspect(@manifest_filename)}`).
  """
  @spec manifest_filename() :: String.t()
  def manifest_filename, do: @manifest_filename

  @doc """
  Return `true` when release/CLI mode is active (the default unless
  `USE_CURE_RELEASE` is set to `"false"` or `"0"`).
  """
  @spec release_mode?() :: boolean()
  def release_mode? do
    System.get_env("USE_CURE_RELEASE") not in ["false", "0"]
  end

  @doc """
  Resolve the backend module to use for the given project `config` (or option
  keyword list).
  """
  @spec resolve(keyword()) :: module()
  def resolve(config \\ []) when is_list(config) do
    case Keyword.get(config, :cure_backend) do
      :cli ->
        CLI

      :library ->
        Library

      nil ->
        cond do
          release_mode?() -> CLI
          Library.available?() -> Library
          true -> CLI
        end

      other ->
        raise ArgumentError,
              "invalid :cure_backend #{inspect(other)}, expected :library or :cli"
    end
  end
end
