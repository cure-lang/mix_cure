<img src="https://raw.githubusercontent.com/cure-lang/mix_cure/main/stuff/img/logo-256x256.png" alt="MixCure" width="128" align="right">

# MixCure

**Mix compiler and runtime bridge for using [Cure](https://github.com/cure-lang/cure-lang) libraries in `mix.exs`-driven Elixir projects**

[![CI](https://github.com/cure-lang/mix_cure/actions/workflows/ci.yml/badge.svg)](https://github.com/cure-lang/mix_cure/actions/workflows/ci.yml)
[![Hex.pm](https://img.shields.io/hexpm/v/mix_cure.svg)](https://hex.pm/packages/mix_cure)
[![HexDocs](https://img.shields.io/badge/hex-docs-purple.svg)](https://hexdocs.pm/mix_cure)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

`MixCure` lets any standard Elixir/Mix project compile local `.cure` modules
and pure `Cure.toml` dependencies into `_build/<env>/lib/<app>/ebin/`, load
the Cure standard library at boot, and call dependently-typed Cure code
directly on the BEAM with zero serialization overhead.

## Architecture

```mermaid
flowchart LR
  A["Cure.toml deps (cure_deps)"] --> C["Mix.Tasks.Compile.Cure"]
  B["Local .cure sources (cure_paths)"] --> C
  C -->|"Cure.Project.compile_project / Artifacts.sweep"| D["Verified artifact generations"]
  D -->|"copy_verified_flat / merge_verified_flat"| E["_build/<env>/lib/<app>/ebin/Cure.*.beam"]
  E --> F["Mix :elixir & :app compilers"]
  F --> G["iex -S mix / mix test / mix release"]
```

## Installation

Add `mix_cure` to your dependencies and register `:cure` **before**
`Mix.compilers()` in `mix.exs`:

```elixir
defmodule MyApp.MixProject do
  use Mix.Project

  def project do
    [
      app: :my_app,
      version: "0.1.0",
      elixir: "~> 1.18",
      compilers: [:cure] ++ Mix.compilers(),
      cure_paths: ["lib"],
      cure_deps: [
        # Optional: pure Cure.toml libraries fetched with `app: false, compile: false`
        # "deps/acme_money"
      ],
      deps: deps()
    ]
  end

  defp deps do
    [
      {:mix_cure, "~> 0.1"}
    ]
  end
end
```

Preload the Cure standard library once when your application boots (and in
`test/test_helper.exs` if your tests invoke Cure modules directly):

```elixir
defmodule MyApp.Application do
  use Application

  @impl true
  def start(_type, _args) do
    MixCure.ensure_stdlib!()

    children = [
      # your supervisors and workers
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: MyApp.Supervisor)
  end
end
```

## Configuration Options

All options are configured in `project/0` inside `mix.exs`:

| Option | Default | Description |
|---|---|---|
| `:cure_paths` | `["lib"]` (plus `"proofs"` if present) | Directories containing `.cure` source files for this Mix project. |
| `:cure_deps` | `[]` | Paths to external `Cure.toml` libraries (for example Git or path deps declared with `app: false, compile: false`). |
| `:cure_edition` | inferred from `Cure.toml` or Cure default | Explicit Cure edition string (e.g. `"2026"`) for local `.cure` sources when no `Cure.toml` exists at the project root. |
| `:cure_build_dir` | `Path.join(Mix.Project.build_path(), "cure_mix")` | Scratch directory for Cure's content-addressed generations and interface cache. |

## Calling Cure from Elixir

A Cure module declared as `mod Acme.Math` emits the **plain BEAM atom**
`:"Cure.Acme.Math"` (not the Elixir alias `Cure.Acme.Math`):

```elixir
# Direct BEAM call:
:"Cure.Acme.Math".safe_div(10, 2)
# => {:some, 5}

# Via MixCure helpers:
MixCure.module("Acme.Math")
# => :"Cure.Acme.Math"

MixCure.call("Acme.Math", :safe_div, [10, 0])
# => :none
```

### BEAM Data-Type Mapping

| Cure type / constructor | Elixir / BEAM value |
|---|---|
| `Int`, `Float`, `Bool`, `String`, `Atom`, `List`, `Map`, `Tuple` | Native BEAM terms |
| `Option(T)`: `Some(v)` / `None()` | `{:some, v}` / `:none` |
| `Result(T, E)`: `Ok(v)` / `Error(e)` | `{:ok, v}` / `{:error, e}` |
| Nullary ADT constructor (`Red`) | Bare PascalCase atom (`:Red`) |
| Payload ADT constructor (`Circle(r)`) | Tagged tuple (`{:Circle, r}`) |
| Record (`rec Point { x: Int, y: Int }`) | Tagged tuple (`{:Point, x, y}`) |
| Erased / proof parameter (quantity `0`) | Omitted at runtime |

## Dialyzer & OTP Releases

- **Dialyzer:** Cure-emitted BEAMs do not include Erlang `debug_info` chunks.
  Exclude them in `mix.exs`:

  ```elixir
  dialyzer: [
    exclude_files: ["/Cure\\..*\\.beam"],
    plt_ignore_apps: [:cure]
  ]
  ```

- **OTP Releases (`mix release`):** Because `:cure` runs before `:app` in
  `compilers:`, staged `Cure.*.beam` files are automatically included in
  `<app>.app` and packaged into releases. The `:cure` dependency ships its
  precompiled stdlib under `priv/ebin/`, which `MixCure.ensure_stdlib!()`
  verifies and loads at release boot.

## Full Guide

Read the step-by-step [Mix Integration Guide](guides/mix_integration.md) for
consuming dual-manifest and pure `Cure.toml` libraries, writing Elixir facades,
calling Elixir from Cure via `@extern`, Dialyzer, OTP releases, and
troubleshooting.

## Development & Quality Checks

```bash
mix deps.get
mix test
mix coveralls
mix quality        # format, credo --strict, dialyzer
mix docs           # build ExDoc HTML + EPUB documentation
```

## License

MIT — see [LICENSE](LICENSE).
