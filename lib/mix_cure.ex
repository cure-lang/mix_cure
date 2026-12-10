defmodule MixCure do
  @moduledoc """
  Runtime helpers for Elixir applications that call Cure libraries.

  Add `:cure` to your Mix compilers in `mix.exs`:

      def project do
        [
          app: :my_app,
          compilers: [:cure] ++ Mix.compilers(),
          deps: [
            {:mix_cure, "~> 0.1"}
          ]
        ]
      end

  And preload the Cure standard library when your application boots:

      def start(_type, _args) do
        MixCure.ensure_stdlib!()
        ...
      end

  ## Backends (Release CLI vs. `:cure` Elixir dependency)

  By default `mix_cure` has **zero runtime dependencies** and shells out to a
  standalone `cure` release executable (`MixCure.Backend.CLI`). Set
  `USE_CURE_RELEASE=false` (or `"0"`) to depend on the `:cure` Elixir package
  and invoke its compiler API in-process (`MixCure.Backend.Library`).
  """

  alias MixCure.Backend

  @doc """
  Return `true` when release/CLI mode is active (the default unless
  `USE_CURE_RELEASE` is set to `"false"` or `"0"`).
  """
  @spec release_mode?() :: boolean()
  def release_mode?, do: Backend.release_mode?()

  @doc """
  Return the active backend module (`MixCure.Backend.Library` or
  `MixCure.Backend.CLI`) for the given project config or options.
  """
  @spec backend(keyword()) :: module()
  def backend(config \\ []), do: Backend.resolve(config)

  @doc """
  Verify and load the Cure standard library BEAM modules into the running VM.

  In library mode, accepts the same options as `Cure.Stdlib.Preload.preload/1`,
  defaulting to `kind: :all`. In CLI/release mode, loads precompiled
  `Cure.Std.*.beam` modules from disk (optionally configured via `:stdlib_dir`,
  `CURE_LIB`, `CURE_HOME`, or next to the `cure` binary).

  Returns `:ok` or `{:error, reason}`.
  """
  @spec ensure_stdlib(keyword()) :: :ok | {:error, term()}
  def ensure_stdlib(opts \\ [kind: :all]) when is_list(opts) do
    Backend.resolve(opts).ensure_stdlib(opts)
  end

  @doc """
  Same as `ensure_stdlib/1`, but raises on failure.

  Call this from your `Application.start/2` callback and in
  `test/test_helper.exs` when tests invoke Cure modules directly.
  """
  @spec ensure_stdlib!(keyword()) :: :ok
  def ensure_stdlib!(opts \\ [kind: :all]) when is_list(opts) do
    case ensure_stdlib(opts) do
      :ok ->
        :ok

      {:error, reason} ->
        raise "MixCure failed to load Cure stdlib: #{inspect(reason)}"
    end
  end

  @doc """
  Convert a Cure module name (such as `"Acme.Money"`) into its BEAM module atom
  (`:"Cure.Acme.Money"`).

  If the name already begins with `"Cure."`, it is not prefixed a second time.
  """
  @spec module(String.t() | atom()) :: module()
  def module(name) when is_atom(name) do
    name |> Atom.to_string() |> module()
  end

  def module("Cure." <> _ = full_name), do: String.to_atom(full_name)
  def module(name) when is_binary(name), do: String.to_atom("Cure." <> name)

  @doc """
  Invoke `fun` with `args` on a Cure module identified by its Cure name
  (for example `"Acme.Money"`) or BEAM module atom (`:"Cure.Acme.Money"`).
  """
  @spec call(String.t() | atom(), atom(), list()) :: term()
  def call(mod, fun, args) when is_atom(fun) and is_list(args) do
    apply(module(mod), fun, args)
  end

  @doc """
  Return `true` when the given Cure module is loaded in the current VM.
  """
  @spec loaded?(String.t() | atom()) :: boolean()
  def loaded?(mod) do
    case :code.is_loaded(module(mod)) do
      {:file, _} -> true
      false -> false
    end
  end
end
