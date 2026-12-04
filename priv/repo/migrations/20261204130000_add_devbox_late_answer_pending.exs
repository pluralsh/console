defmodule Console.Repo.Migrations.AddDevboxLateAnswerPending do
  use Ecto.Migration

  def change do
    alter table(:devbox_instance_interactions) do
      add :late_answer_pending_at, :utc_datetime_usec
      add :late_answer_prompt_id,  :string
    end

    create index(:devbox_instance_interactions, [:late_answer_pending_at], where: "late_answer_pending_at IS NOT NULL")
  end
end
