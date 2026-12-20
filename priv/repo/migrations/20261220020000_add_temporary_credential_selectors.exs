defmodule Console.Repo.Migrations.AddTemporaryCredentialSelectors do
  use Ecto.Migration

  # Temporary credentials can also be scoped by project and cluster tags, each narrowing the clusters they apply to.
  def change do
    alter table(:temporary_credentials) do
      # deleting a project must delete credentials scoped to it, never leave them unscoped
      add :project_id, references(:projects, type: :uuid, on_delete: :delete_all)
      add :tags,       :map
      # whether explicit clusters limit the credential, kept apart from its cluster rows so deleting the last of them
      # leaves it applying to nothing, not lifting the limit
      add :cluster_limited, :boolean, default: false, null: false
    end

    create index(:temporary_credentials, [:project_id])

    # every credential before this was limited to its explicit clusters
    execute "UPDATE temporary_credentials SET cluster_limited = true", ""
  end
end
