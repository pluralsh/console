defmodule Console.Repo.Migrations.AddJitGroupConstraints do
  use Ecto.Migration

  # `plrl:jit:*` groups never have members or role bindings, enforced with plain constraints any postgres-compatible
  # db supports, no triggers or plpgsql:
  #
  #   * group_members and role_bindings carry `group_jit`, always false (a check), and reference their group by
  #     (group_id, group_jit) -> groups (id, jit).  A row for a jit group would need group_jit true, which the check
  #     refuses, and a group with rows can't become jit, since its rows would no longer match (no action on update).
  #
  # Earlier versions of these migrations used triggers, dropped here wherever they were created.
  @triggers [
    {"group_members_refuse_jit", "group_members", "group_members_refuse_jit"},
    {"groups_refuse_jit_members", "groups", "groups_refuse_jit_members"},
    {"role_bindings_refuse_jit", "role_bindings", "role_bindings_refuse_jit"}
  ]

  def up do
    for {trigger, table, function} <- @triggers do
      if exists?("SELECT 1 FROM pg_trigger WHERE tgname = $1", [trigger]),
        do: execute("DROP TRIGGER #{trigger} ON #{table}")
      if exists?("SELECT 1 FROM pg_proc WHERE proname = $1", [function]),
        do: execute("DROP FUNCTION #{function}()")
    end

    execute "DELETE FROM group_members m USING groups g WHERE m.group_id = g.id AND g.jit"
    execute "DELETE FROM role_bindings b USING groups g WHERE b.group_id = g.id AND g.jit"

    create unique_index(:groups, [:id, :jit], name: :groups_id_jit_index)

    for table <- [:group_members, :role_bindings] do
      alter table(table) do
        add :group_jit, :boolean, default: false, null: false
      end

      create constraint(table, :"#{table}_group_not_jit", check: "NOT group_jit")

      execute """
      ALTER TABLE #{table} ADD CONSTRAINT #{table}_group_jit_fkey
        FOREIGN KEY (group_id, group_jit) REFERENCES groups (id, jit) ON DELETE CASCADE
      """
    end
  end

  def down do
    for table <- [:group_members, :role_bindings] do
      execute "ALTER TABLE #{table} DROP CONSTRAINT #{table}_group_jit_fkey"
      drop constraint(table, :"#{table}_group_not_jit")

      alter table(table) do
        remove :group_jit
      end
    end

    drop index(:groups, [:id, :jit], name: :groups_id_jit_index)
  end

  defp exists?(sql, params) do
    flush()
    %{num_rows: n} = repo().query!(sql, params, log: false)
    n > 0
  end
end
