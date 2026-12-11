defmodule Console.Repo.Migrations.EncryptEmbeddedSecrets do
  use Ecto.Migration
  @disable_ddl_transaction true
  @disable_migration_lock true

  # secrets nested in embedded schemas were stored in plaintext, this re-writes them through the encrypting type.
  # Idempotent, and reads handle both encrypted and plaintext values, so it's safe to re-run.
  def up do
    Console.Schema.EncryptedString.Backfill.run()
  end

  def down, do: :ok
end
