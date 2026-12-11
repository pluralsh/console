defmodule Console.Repo.Migrations.AddJwtSalts do
  use Ecto.Migration

  def change do
    create table(:jwt_salts, primary_key: false) do
      add :id,   :uuid, primary_key: true
      add :name, :string, null: false
      add :salt, :binary, null: false

      timestamps()
    end

    create unique_index(:jwt_salts, [:name])
  end
end
