defmodule Console.Repo.Migrations.AddAgentRunPendingPromptId do
  use Ecto.Migration

  def change do
    alter table(:agent_runs) do
      add :pending_prompt_id, :uuid
    end
  end
end
