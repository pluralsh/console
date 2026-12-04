defmodule Console.Repo.Migrations.AddDevboxInstanceSummary do
  use Ecto.Migration

  def change do
    alter table(:devbox_instances) do
      add :summary,         :text
      add :short_summary,   :string
      add :summarized_at,   :utc_datetime_usec
      add :next_summary_at, :utc_datetime_usec
    end

    alter table(:devbox_instance_sessions) do
      add :summary_changed_at, :utc_datetime_usec
    end

    create index(:devbox_instances, [:next_summary_at], where: "next_summary_at IS NOT NULL")
    create index(:devbox_instance_sessions, [:instance_id, :summary_changed_at])
  end
end
