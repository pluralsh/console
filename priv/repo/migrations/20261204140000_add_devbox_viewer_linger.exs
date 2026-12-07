defmodule Console.Repo.Migrations.AddDevboxViewerLinger do
  use Ecto.Migration

  def change do
    alter table(:devbox_instances) do
      add :viewer_linger_until, :utc_datetime_usec
    end
  end
end
