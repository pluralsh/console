defmodule Console.Repo.Migrations.AddDevboxInstanceCrash do
  use Ecto.Migration

  def change do
    alter table(:devbox_instances) do
      add :crashed_at,   :utc_datetime_usec
      add :crash_reason, :string
    end
  end
end
