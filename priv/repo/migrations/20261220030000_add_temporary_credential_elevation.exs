defmodule Console.Repo.Migrations.AddTemporaryCredentialElevation do
  use Ecto.Migration

  # A live temporary credential also elevates its requester's console permissions: its `plrl:jit:*` group counts in
  # console rbac while it lasts, and workbench jobs they start can opt into running under it.
  def up do
    # a request names a cluster only when its jwt is needed on one
    execute "ALTER TABLE temporary_credential_requests ALTER COLUMN cluster_id DROP NOT NULL"

    alter table(:workbench_jobs) do
      add :elevation_id, references(:temporary_credential_requests, type: :uuid, on_delete: :nilify_all)
    end

    create index(:workbench_jobs, [:elevation_id])

    # a jit group bound to a global role would let any approver mint a temporary admin, see AddJitGroupConstraints
    execute "DELETE FROM role_bindings b USING groups g WHERE b.group_id = g.id AND g.jit"
  end

  def down do
    alter table(:workbench_jobs) do
      remove :elevation_id
    end

  end
end
