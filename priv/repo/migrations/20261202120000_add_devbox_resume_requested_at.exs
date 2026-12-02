defmodule Console.Repo.Migrations.AddDevboxResumeRequestedAt do
  use Ecto.Migration

  def change do
    alter table(:devbox_instances) do
      add :resume_requested_at, :utc_datetime_usec
    end
  end
end
