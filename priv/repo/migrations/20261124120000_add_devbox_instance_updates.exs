defmodule Console.Repo.Migrations.AddDevboxInstanceUpdates do
  use Ecto.Migration

  def change do
    alter table(:devboxes) do
      add :revision,       :integer
      add :update_mode,    :integer, default: 0
      add :runtime_image,  :string
      add :daemon_version, :string
      add :update_force_after, :integer
    end

    alter table(:devbox_instances) do
      add :daemon_version,     :string
      add :rebase_state,       :integer
      add :rebase_error,       :string, size: 2000
      add :rebase_revision,    :string
      add :last_rebased_at,    :utc_datetime_usec
      add :update_deadline_at, :utc_datetime_usec
    end
  end
end
