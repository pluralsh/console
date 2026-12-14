defmodule Console.Schema.DevboxAgentRunTurn do
  use Console.Schema.Base
  alias Console.Schema.AgentRun
  alias Console.Repo

  schema "agent_run_devbox_turns" do
    field :key,   :string
    field :prompt, :string
    field :state, :string, default: "pending"
    field :error, :string
    belongs_to :agent_run, AgentRun
    timestamps()
  end

  def changeset(turn, attrs) do
    turn
    |> cast(attrs, ~w(agent_run_id key prompt)a)
    |> validate_required(~w(agent_run_id key prompt)a)
    |> validate_length(:key, max: 255)
    |> unique_constraint([:agent_run_id, :key])
  end

  # Ingest only settles the exact prompt for the instance and root thread the run owns.
  # Retries, ordinary devbox prompts, and unrelated threads have no effect.
  def settle(instance_id, thread_id, prompt_id, state, error) when state in [:successful, :failed, :cancelled] do
    with {:ok, id} <- Ecto.UUID.cast(prompt_id),
         {:ok, instance_id} <- Ecto.UUID.cast(instance_id),
         {:ok, thread_id} <- Ecto.UUID.cast(thread_id) do
      from(t in __MODULE__,
        join: r in assoc(t, :agent_run),
        where: t.id == ^id and r.devbox_instance_id == ^instance_id and r.devbox_instance_session_id == ^thread_id,
        where: t.state in ["pending", "running"]
      )
      |> Repo.update_all(set: [state: Atom.to_string(state), error: error, updated_at: DateTime.utc_now()])
    end
    :ok
  end

  def active_for_run(run_id) do
    from(t in __MODULE__, where: t.agent_run_id == ^run_id and t.state in ["pending", "running"], limit: 1)
  end

  # A revert loses the running prompt. A pending prompt may still be waking the instance for delivery.
  def fail_running(run_id, reason) do
    from(t in __MODULE__, where: t.agent_run_id == ^run_id and t.state == "running")
    |> Repo.update_all(set: [state: "failed", error: reason, updated_at: DateTime.utc_now()])
  end

  def finish(%__MODULE__{id: id} = turn, state, error \\ nil) do
    from(t in __MODULE__, where: t.id == ^id and t.state in ["pending", "running"])
    |> Repo.update_all(set: [state: state, error: error, updated_at: DateTime.utc_now()])
    Repo.reload!(turn)
  end

  def mark_running(%__MODULE__{id: id} = turn) do
    from(t in __MODULE__, where: t.id == ^id and t.state == "pending")
    |> Repo.update_all(set: [state: "running", updated_at: DateTime.utc_now()])
    Repo.reload!(turn)
  end
end
