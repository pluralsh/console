defmodule Console.Schema.AgentRuntimeScmConnection do
  @moduledoc """
  An scm connection an agent runtime can use beyond its own, for runs against repositories its own connection doesn't
  serve. They're searched in `position` order, after the runtime's own connection.
  """
  use Console.Schema.Base
  alias Console.Schema.{AgentRuntime, ScmConnection}

  schema "agent_runtime_scm_connections" do
    field :position, :integer

    belongs_to :runtime,    AgentRuntime
    belongs_to :connection, ScmConnection

    timestamps()
  end

  @valid ~w(connection_id position)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> validate_required(@valid)
    |> foreign_key_constraint(:runtime_id)
    |> foreign_key_constraint(:connection_id)
  end
end
