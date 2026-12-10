defmodule Console.Schema.AgentPrompt do
  use Console.Schema.Base
  alias Console.Schema.AgentRun

  schema "agent_prompts" do
    field :prompt, :binary
    field :seq,    :integer

    belongs_to :agent_run, AgentRun

    has_many :attachments, Console.Schema.Attachment

    timestamps()
  end

  def for_run(query \\ __MODULE__, run_id) do
    from(ap in query, where: ap.agent_run_id == ^run_id)
  end

  # create_prompt and the harness's final status update serialize on the run row.
  def without_finished_turn(query) do
    from(p in query,
      left_join: t in Console.Schema.DevboxAgentRunTurn,
      on: t.agent_run_id == p.agent_run_id and t.key == fragment("'user:' || ?::text", p.seq) and t.state in ["successful", "cancelled", "failed"],
      where: is_nil(t.id)
    )
  end

  def ordered(query \\ __MODULE__, order \\ [asc: :seq]) do
    from(ap in query, order_by: ^order)
  end

  @valid ~w(agent_run_id prompt)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> validate_required(@valid)
  end
end
