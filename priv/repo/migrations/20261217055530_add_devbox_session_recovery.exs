defmodule Console.Repo.Migrations.AddDevboxSessionRecovery do
  use Ecto.Migration

  def change do
    alter table(:devbox_instance_sessions) do
      add :recovery, :map
    end
  end
end
