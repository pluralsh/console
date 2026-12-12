defmodule Console.Repo.Migrations.AddSecuritySettings do
  use Ecto.Migration

  def change do
    alter table(:deployment_settings) do
      add_if_not_exists :security, :map
    end
  end
end
