---
name: console-migrations
description: Write Ecto migrations in the Console repo that run on any postgres-compatible database. Use when adding or reviewing a migration in priv/repo/migrations, or when tempted to enforce an invariant or keep data in sync with a trigger, stored function, plpgsql, or `execute` of raw DDL.
---

# Console Migrations

Console runs on postgres and on postgres-compatible databases that don't support plpgsql. A migration that needs it
locks those installs out entirely, so this repo bans it.

## Banned

- `LANGUAGE plpgsql`, `CREATE FUNCTION` / `CREATE OR REPLACE FUNCTION`, `CREATE PROCEDURE`, `DO $$ ... $$` blocks.
- `CREATE TRIGGER`, `CREATE RULE`, event triggers.
- Anything else that runs server-side code in the database: other procedural languages, extensions that add them.

Check before you finish:

```bash
grep -rniE "plpgsql|create (or replace )?(function|procedure|trigger|rule)|do \\$\\$" priv/repo/migrations
```

The only allowed hits are migrations that *drop* such objects (see below).

## What to do instead

Pick the first that fits:

1. **Plain constraints**, which every postgres-compatible database supports:
   - `check` constraints for single-row rules (`create constraint(:groups, :groups_jit_not_global, check: "...")`).
   - unique indexes, including partial and multi-column ones.
   - **Composite foreign keys** for cross-table rules. Add a denormalized column the referencing table pins with a
     check, and reference the parent by `(id, that_column)` over a unique index on the parent. Example, from
     `AddJitGroupConstraints`: `group_members.group_jit` is always false (a check) and references
     `groups (id, jit)`, so a jit group can never gain members, and a group with members can't become jit (no action
     on update).
2. **Application code in the same transaction as the write.** Do it in the service function that makes the write (an
   `add_operation` in its `start_transaction()` pipeline), with a guarded write that fails the transaction when the
   invariant doesn't hold, e.g. `UPDATE ... WHERE id = ^id AND (col IS NULL OR col = ^val)` and checking it touched one
   row. Example: `Console.Devboxes.AgentRuns.bind_instance/1`.
   - Map constraint errors to changeset errors (`check_constraint/3`, `foreign_key_constraint/3`,
     `unique_constraint/3`) and refuse early in the service for a readable message.
   - Tests that insert rows straight from factories bypass the service, so give them a helper that runs the same
     code path (e.g. `insert_devbox_run/1`).
3. **Backfills** are plain `UPDATE ... FROM ...` statements in the migration. Don't rely on a trigger to keep older
   replicas consistent during a rolling upgrade: re-run the backfill in a follow-up migration instead.

## Removing an existing trigger or function

Unreleased migrations can be edited to stop creating them. Environments that already ran them still have them, so
add a migration that drops them only where they exist (`DROP ... IF EXISTS` isn't safe everywhere either):

```elixir
def up do
  if exists?("SELECT 1 FROM pg_trigger WHERE tgname = $1", ["my_trigger"]),
    do: execute("DROP TRIGGER my_trigger ON my_table")
  if exists?("SELECT 1 FROM pg_proc WHERE proname = $1", ["my_function"]),
    do: execute("DROP FUNCTION my_function()")
end

defp exists?(sql, params) do
  flush()
  %{num_rows: n} = repo().query!(sql, params, log: false)
  n > 0
end
```

Then re-run any backfill the trigger used to maintain. See `DropDevboxRunBindingTrigger`.
