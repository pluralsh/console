defmodule Console.Repo.Migrations.AddDevboxInstanceSummary do
  use Ecto.Migration

  def change do
    alter table(:devbox_instances) do
      add :summary,       :text
      add :summarized_at, :utc_datetime_usec
    end
  end
end
