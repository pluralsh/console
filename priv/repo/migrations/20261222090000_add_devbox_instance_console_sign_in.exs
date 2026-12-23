defmodule Console.Repo.Migrations.AddDevboxInstanceConsoleSignIn do
  use Ecto.Migration

  def change do
    alter table(:devbox_instances) do
      # the owner's opt-in to signing in to console from inside the box (see Console.Devboxes.set_console_sign_in/3)
      add :console_sign_in, :boolean, default: false, null: false
    end
  end
end
