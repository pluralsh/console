defmodule Console.Repo.Migrations.AddDevboxSummaryScheduling do
  use Ecto.Migration

  # These were first added to AddDevboxInstanceSummary and AddDevboxLateAnswerPending after those had already run in
  # some databases, so they're added only where missing.
  def up do
    alter table(:devbox_instances) do
      add_if_not_exists :short_summary,   :string
      add_if_not_exists :next_summary_at, :utc_datetime_usec
    end

    alter table(:devbox_instance_sessions) do
      add_if_not_exists :summary_changed_at, :utc_datetime_usec
    end

    alter table(:devbox_instance_interactions) do
      add_if_not_exists :late_answer_prompt_id, :string
    end

    create_if_not_exists index(:devbox_instances, [:next_summary_at], where: "next_summary_at IS NOT NULL")
    create_if_not_exists index(:devbox_instance_sessions, [:instance_id, :summary_changed_at])

    # Summaries are scheduled when a thread's summary changes, so boxes that already have titled threads would wait
    # for the next rename or close: count their titled threads as changed, and schedule the boxes that haven't ended,
    # spread over the next half hour rather than all at once. Ended boxes are left unsummarized.
    execute """
    UPDATE devbox_instance_sessions
    SET summary_changed_at = coalesce(last_activity_at, updated_at)
    WHERE kind = 0 AND status <> 3 AND (title IS NOT NULL OR user_title IS NOT NULL) AND summary_changed_at IS NULL
    """

    execute """
    UPDATE devbox_instances i
    SET next_summary_at = now() + random() * interval '30 minutes'
    WHERE i.status NOT IN (5, 6, 7)
      AND i.next_summary_at IS NULL
      AND EXISTS (SELECT 1 FROM devbox_instance_sessions s WHERE s.instance_id = i.id AND s.summary_changed_at IS NOT NULL)
    """
  end

  def down do
    drop_if_exists index(:devbox_instance_sessions, [:instance_id, :summary_changed_at])
    drop_if_exists index(:devbox_instances, [:next_summary_at])

    alter table(:devbox_instance_interactions) do
      remove_if_exists :late_answer_prompt_id, :string
    end

    alter table(:devbox_instance_sessions) do
      remove_if_exists :summary_changed_at, :utc_datetime_usec
    end

    alter table(:devbox_instances) do
      remove_if_exists :next_summary_at, :utc_datetime_usec
      remove_if_exists :short_summary,   :string
    end
  end
end
