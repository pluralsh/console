defmodule Console.Repo.Migrations.AddTemporaryCredentials do
  use Ecto.Migration

  # Groups named `plrl:jit:*` are only ever carried by a temporary credential's jwt, so kubernetes rbac bound to them
  # stays inert until one is issued.  The db refuses to give them members, whatever path tries: oidc group sync, the
  # api, bulk inserts for global groups.
  def up do
    alter table(:groups) do
      add :jit, :boolean, default: false, null: false
    end

    flush()

    execute "UPDATE groups SET jit = true, global = false WHERE left(name, 9) = 'plrl:jit:'"
    execute "DELETE FROM group_members m USING groups g WHERE m.group_id = g.id AND g.jit"

    create constraint(:groups, :groups_jit_name, check: "jit = (left(name, 9) = 'plrl:jit:')")
    create constraint(:groups, :groups_jit_not_global, check: "NOT (jit AND coalesce(global, false))")

    execute """
    CREATE OR REPLACE FUNCTION group_members_refuse_jit() RETURNS trigger AS $$
    BEGIN
      IF EXISTS (SELECT 1 FROM groups WHERE id = NEW.group_id AND jit) THEN
        RAISE EXCEPTION 'temporary credential groups cannot have members'
          USING ERRCODE = 'check_violation', CONSTRAINT = 'group_members_no_jit_groups';
      END IF;
      RETURN NEW;
    END;
    $$ LANGUAGE plpgsql
    """

    execute """
    CREATE TRIGGER group_members_refuse_jit BEFORE INSERT OR UPDATE ON group_members
      FOR EACH ROW EXECUTE FUNCTION group_members_refuse_jit()
    """

    execute """
    CREATE OR REPLACE FUNCTION groups_refuse_jit_members() RETURNS trigger AS $$
    BEGIN
      IF NEW.jit AND NOT OLD.jit AND EXISTS (SELECT 1 FROM group_members WHERE group_id = NEW.id) THEN
        RAISE EXCEPTION 'a group with members cannot become a temporary credential group'
          USING ERRCODE = 'check_violation', CONSTRAINT = 'groups_jit_without_members';
      END IF;
      RETURN NEW;
    END;
    $$ LANGUAGE plpgsql
    """

    execute """
    CREATE TRIGGER groups_refuse_jit_members BEFORE UPDATE ON groups
      FOR EACH ROW EXECUTE FUNCTION groups_refuse_jit_members()
    """

    create table(:temporary_credentials, primary_key: false) do
      add :id,                        :uuid, primary_key: true
      add :name,                      :string, null: false
      add :description,               :text
      add :group_name,                :string, null: false
      add :duration,                  :string, null: false
      add :approvals_required,        :integer, default: 1, null: false
      add :allow_admin_self_approval, :boolean, default: false, null: false
      add :request_policy_id,         :uuid
      add :approve_policy_id,         :uuid

      timestamps()
    end

    create unique_index(:temporary_credentials, [:name])
    create index(:temporary_credentials, [:request_policy_id])
    create index(:temporary_credentials, [:approve_policy_id])

    create table(:temporary_credential_clusters, primary_key: false) do
      add :id,            :uuid, primary_key: true
      add :credential_id, references(:temporary_credentials, type: :uuid, on_delete: :delete_all), null: false
      add :cluster_id,    references(:clusters, type: :uuid, on_delete: :delete_all), null: false

      timestamps()
    end

    create unique_index(:temporary_credential_clusters, [:credential_id, :cluster_id])
    create index(:temporary_credential_clusters, [:cluster_id])

    create table(:temporary_credential_requests, primary_key: false) do
      add :id,                  :uuid, primary_key: true
      add :external_id,         :string, null: false
      add :credential_id,       references(:temporary_credentials, type: :uuid, on_delete: :delete_all), null: false
      add :user_id,             references(:watchman_users, type: :uuid, on_delete: :delete_all), null: false
      add :cluster_id,          references(:clusters, type: :uuid, on_delete: :delete_all), null: false
      add :reason,              :text
      add :status,              :integer, default: 0, null: false
      add :group_name,          :string, null: false
      add :duration,            :string, null: false
      add :approvals_required,  :integer, null: false
      add :pending_expires_at,  :utc_datetime_usec
      add :approved_at,         :utc_datetime_usec
      add :approval_expires_at, :utc_datetime_usec
      add :fulfilled_at,        :utc_datetime_usec
      add :expires_at,          :utc_datetime_usec

      timestamps()
    end

    create unique_index(:temporary_credential_requests, [:external_id])
    create index(:temporary_credential_requests, [:credential_id, :status])
    create index(:temporary_credential_requests, [:user_id])
    create index(:temporary_credential_requests, [:cluster_id])

    create table(:temporary_credential_approvals, primary_key: false) do
      add :id,         :uuid, primary_key: true
      add :request_id, references(:temporary_credential_requests, type: :uuid, on_delete: :delete_all), null: false
      add :user_id,    references(:watchman_users, type: :uuid, on_delete: :delete_all), null: false
      add :decision,   :integer, default: 0, null: false

      timestamps()
    end

    create unique_index(:temporary_credential_approvals, [:request_id, :user_id])
    create index(:temporary_credential_approvals, [:user_id])
  end

  def down do
    drop table(:temporary_credential_approvals)
    drop table(:temporary_credential_requests)
    drop table(:temporary_credential_clusters)
    drop table(:temporary_credentials)

    execute "DROP TRIGGER IF EXISTS groups_refuse_jit_members ON groups"
    execute "DROP FUNCTION IF EXISTS groups_refuse_jit_members()"
    execute "DROP TRIGGER IF EXISTS group_members_refuse_jit ON group_members"
    execute "DROP FUNCTION IF EXISTS group_members_refuse_jit()"

    drop constraint(:groups, :groups_jit_not_global)
    drop constraint(:groups, :groups_jit_name)

    alter table(:groups) do
      remove :jit
    end
  end
end
