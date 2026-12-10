# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Zero-dependency Cure release mode as the default: `mix_cure` now has zero
  runtime dependencies by default and shells out to the standalone `cure`
  executable via `MixCure.Backend.CLI`. Set `USE_CURE_RELEASE=false` (or `"0"`)
  to pull in the `:cure` Elixir dependency and compile in-process.
- Pluggable backend architecture (`MixCure.Backend`, `MixCure.Backend.Library`,
  `MixCure.Backend.CLI`) with `:cure_backend` (`:library | :cli`), `:cure_bin`,
  `CURE_BIN`, and `CURE_LIB` / `CURE_HOME` stdlib resolution.
- `MixCure.release_mode?/0` and `MixCure.backend/1` helpers.

## [0.1.0] - 2026-12-10

### Added

- `Mix.Tasks.Compile.Cure` (`Mix.Task.Compiler`) wrapping
  `Cure.Compiler.Artifacts.sweep/1` and `Cure.Project.compile_project/2`,
  staging verified BEAM artifacts flat into `Mix.Project.compile_path()` via
  `copy_verified_flat/2` and `merge_verified_flat/3`.
- Support for `:cure_paths`, `:cure_deps`, `:cure_edition`, and
  `:cure_build_dir` configuration options in `mix.exs`.
- Incremental `:noop` detection, `--force` rebuilds, `manifests/0`, `clean/0`,
  and structured `Mix.Task.Compiler.Diagnostic` reporting.
- `MixCure` runtime helpers (`ensure_stdlib/1`, `ensure_stdlib!/1`,
  `module/1`, `call/3`, `loaded?/1`).
- ExDoc, ExCoveralls, Credo, Dialyzer, and GitHub Actions CI/Release
  workflows.
