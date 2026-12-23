defmodule Console.Repo.Migrations.AddDevboxReviewIndexes do
  use Ecto.Migration

  # the awaiting review panel lists a user's live instances that need review (`DevboxInstance.needing_review/1`),
  # and nothing indexed an instance's owner. Each instance's waiting-thread check is already an index lookup, by
  # the leading instance_id of devbox_instance_sessions' (instance_id, acp_session_id) index
  def change do
    create_if_not_exists index(:devbox_instances, [:user_id])
  end
end
