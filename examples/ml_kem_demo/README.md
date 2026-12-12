# MlKemDemo

Example Elixir/Mix project consuming the local [`cure-ml-kem`](../../../cure-ml-kem)
(FIPS 203 ML-KEM) Cure library via [`mix_cure`](../..).

Both dependencies are configured with local `path:` references in `mix.exs`:

- `:mix_cure` -> `../..`
- `:cure_ml_kem` -> `../../../cure-ml-kem` (dual-manifest Cure + Mix library,
  compiled automatically as a normal Mix dependency via `mix_cure`)

## Running

```bash
cd examples/ml_kem_demo
mix deps.get
mix test
```

Try an interactive roundtrip in IEx or via `mix run`:

```bash
mix run -e 'IO.inspect(MlKemDemo.roundtrip(:ml_kem_768))'
```

By default, `mix_cure` compiles Cure sources using the standalone `cure` CLI
executable on `PATH` (or `CURE_BIN` / `CURE_HOME`). To compile in-process using
the `:cure` Elixir package instead, pass `USE_CURE_RELEASE=false`:

```bash
USE_CURE_RELEASE=false mix deps.get
USE_CURE_RELEASE=false mix test
```
