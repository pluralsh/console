defmodule Console.Repo.Migrations.EncryptEmbeddedSecrets do
  use Ecto.Migration
  @disable_ddl_transaction true

  # secrets nested in embedded schemas were stored in plaintext, this re-writes them through the encrypting type (and
  # copies service helm values and context secrets into their new encrypted fields).
  # Idempotent, and reads handle both encrypted and plaintext values, so it's safe to re-run.
  def up do
    Console.Schema.EncryptedString.Backfill.run()
  end

  def down, do: :ok
end
