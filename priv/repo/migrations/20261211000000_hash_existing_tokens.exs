defmodule Console.Repo.Migrations.HashExistingTokens do
  use Ecto.Migration

  @moduledoc """
  Backfills `sha256:{hex digest}` hashes for every access token, refresh token, bootstrap token and deploy token (both
  the `deploy_tokens` rotation table and `clusters.deploy_token`) still stored in plaintext, matching
  `Console.Schema.TokenHash.hash/1`.  Clients keep presenting the same plaintext tokens, which are hashed on lookup.

  This is one-way: the plaintext can't be recovered, so `down` is a no-op.  Rows already holding a hash are skipped, so
  it is safe to re-run.
  """

  @columns [
    {"access_tokens", "token"},
    {"refresh_tokens", "token"},
    {"bootstrap_tokens", "token"},
    {"deploy_tokens", "token"},
    {"clusters", "deploy_token"}
  ]

  def up do
    for {table, column} <- @columns do
      execute """
      UPDATE #{table}
      SET #{column} = 'sha256:' || encode(sha256(convert_to(#{column}, 'UTF8')), 'hex')
      WHERE #{column} IS NOT NULL AND #{column} NOT LIKE 'sha256:%'
      """
    end
  end

  def down, do: :ok
end
