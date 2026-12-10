# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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
