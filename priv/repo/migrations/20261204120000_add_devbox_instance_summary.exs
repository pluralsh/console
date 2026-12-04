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

    # Summaries are scheduled when a thread's summary changes, so boxes that already have titled threads would wait
    # for the next rename or close: count their titled threads as changed, and schedule the boxes that haven't ended,
    # spread over the next half hour rather than all at once. Ended boxes are left unsummarized.
    execute(
      """
      UPDATE devbox_instance_sessions
      SET summary_changed_at = coalesce(last_activity_at, updated_at)
      WHERE kind = 0 AND status <> 3 AND (title IS NOT NULL OR user_title IS NOT NULL)
      """,
      "SELECT 1"
    )
    execute(
      """
      UPDATE devbox_instances i
      SET next_summary_at = now() + random() * interval '30 minutes'
      WHERE i.status NOT IN (5, 6, 7)
        AND EXISTS (SELECT 1 FROM devbox_instance_sessions s WHERE s.instance_id = i.id AND s.summary_changed_at IS NOT NULL)
      """,
      "SELECT 1"
    )
  end
end
