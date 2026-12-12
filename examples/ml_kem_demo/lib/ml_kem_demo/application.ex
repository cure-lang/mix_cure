defmodule MlKemDemo.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    MixCure.ensure_stdlib!()

    children = []

    Supervisor.start_link(children, strategy: :one_for_one, name: MlKemDemo.Supervisor)
  end
end
