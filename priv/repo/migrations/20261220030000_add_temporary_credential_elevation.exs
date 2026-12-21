defmodule Console.Repo.Migrations.AddTemporaryCredentialElevation do
  use Ecto.Migration

  # Temporary credentials can also elevate a user's console permissions: a live one puts its `plrl:jit:*` group in
  # the user's groups for console rbac, and workbench jobs the user starts can opt into running under it.
  def up do
    alter table(:temporary_credentials) do
      add :targets, {:array, :string}, default: fragment("'{kubernetes}'"), null: false
    end

    # a console only credential's requests aren't for a cluster
    execute "ALTER TABLE temporary_credential_requests ALTER COLUMN cluster_id DROP NOT NULL"

    alter table(:workbench_jobs) do
      add :elevation_id, references(:temporary_credential_requests, type: :uuid, on_delete: :nilify_all)
    end

    create index(:workbench_jobs, [:elevation_id])

    # a jit group bound to a global role would let any approver mint a temporary admin
    execute """
    CREATE OR REPLACE FUNCTION role_bindings_refuse_jit() RETURNS trigger AS $$
    BEGIN
      IF NEW.group_id IS NOT NULL AND EXISTS (SELECT 1 FROM groups WHERE id = NEW.group_id AND jit) THEN
        RAISE EXCEPTION 'temporary credential groups cannot be bound to roles'
          USING ERRCODE = 'check_violation', CONSTRAINT = 'role_bindings_no_jit_groups';
      END IF;
      RETURN NEW;
    END;
    $$ LANGUAGE plpgsql
    """

    execute """
    CREATE TRIGGER role_bindings_refuse_jit BEFORE INSERT OR UPDATE ON role_bindings
      FOR EACH ROW EXECUTE FUNCTION role_bindings_refuse_jit()
    """

    execute "DELETE FROM role_bindings b USING groups g WHERE b.group_id = g.id AND g.jit"
  end

  def down do
    execute "DROP TRIGGER IF EXISTS role_bindings_refuse_jit ON role_bindings"
    execute "DROP FUNCTION IF EXISTS role_bindings_refuse_jit()"

    alter table(:workbench_jobs) do
      remove :elevation_id
    end

    alter table(:temporary_credentials) do
      remove :targets
    end
  end
end
