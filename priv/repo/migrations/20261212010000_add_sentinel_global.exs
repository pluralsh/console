defmodule Console.Repo.Migrations.AddSentinelGlobal do
  use Ecto.Migration

  def up do
    alter table(:sentinels) do
      add :global, :boolean, default: false
    end

    flush()

    # Until now a sentinel could target any cluster, in any project.  Keep every existing sentinel working as it did,
    # and have new ones be confined to their own project unless they're explicitly marked global.
    execute "UPDATE sentinels SET global = true"
  end

  def down do
    alter table(:sentinels) do
      remove :global
    end
  end
end
