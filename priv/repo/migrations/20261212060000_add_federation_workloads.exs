defmodule Console.Repo.Migrations.AddFederationWorkloads do
  use Ecto.Migration

  def change do
    alter table(:cluster_federations) do
      add :workloads, :map, default: %{}
    end
  end
end
