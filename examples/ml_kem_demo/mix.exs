defmodule MlKemDemo.MixProject do
  use Mix.Project

  @cure_ml_kem_path "../../../cure-ml-kem"

  def project do
    [
      app: :ml_kem_demo,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      compilers: [:cure] ++ Mix.compilers(),
      cure_deps: [@cure_ml_kem_path],
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:logger, :crypto],
      mod: {MlKemDemo.Application, []}
    ]
  end

  defp deps do
    [
      {:mix_cure, path: "../.."},
      {:cure_ml_kem, path: @cure_ml_kem_path, app: false, compile: false}
    ]
  end
end
