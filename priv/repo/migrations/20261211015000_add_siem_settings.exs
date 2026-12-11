defmodule Console.Repo.Migrations.AddSiemSettings do
  use Ecto.Migration

  def change do
    alter table(:deployment_settings) do
      add_if_not_exists :siem, :map
    end
  end
end
