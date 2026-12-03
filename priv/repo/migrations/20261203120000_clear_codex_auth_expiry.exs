defmodule Console.Repo.Migrations.ClearCodexAuthExpiry do
  use Ecto.Migration

  # Codex auth.json credentials took their expiry from the hour-long id_token; their refresh token outlives it,
  # so clear it, and revive the ones the expiry job marked expired because of it.
  def up do
    execute """
    UPDATE agent_credentials SET expires_at = NULL, warned_at = NULL, status = 0
    WHERE kind = 1 AND status IN (0, 2)
    """
  end

  def down, do: :ok
end
