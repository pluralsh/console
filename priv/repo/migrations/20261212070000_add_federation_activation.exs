defmodule Console.Repo.Migrations.AddFederationActivation do
  use Ecto.Migration

  def change do
    alter table(:cluster_federations) do
      add :activated_at, :utc_datetime_usec
    end
  end
end
