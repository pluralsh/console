defmodule Console.Repo.Migrations.AddTemporaryCredentialSelectors do
  use Ecto.Migration

  # Temporary credentials can also be scoped by project and cluster tags, each narrowing the clusters they apply to.
  def change do
    alter table(:temporary_credentials) do
      # deleting a project must delete credentials scoped to it, never leave them unscoped
      add :project_id, references(:projects, type: :uuid, on_delete: :delete_all)
      add :tags,       :map
    end

    create index(:temporary_credentials, [:project_id])
  end
end
