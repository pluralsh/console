defmodule Console.Repo.Migrations.RecordDevboxSnapshotRepositoryScope do
  use Ecto.Migration

  def change do
    alter table(:devbox_snapshots) do
      add :repository_scope, :text
    end
  end
end
