defmodule Console.Repo.Migrations.MgmtCredentialPerUser do
  use Ecto.Migration

  # the console controller can act as more than one user (a NamespaceCredentials names the user its namespaces are
  # reconciled as), so a console has one management cluster credential per user instead of one
  def change do
    drop_if_exists index(:federated_credentials, [:mgmt], name: :federated_credentials_mgmt_index)
    create unique_index(:federated_credentials, [:user_id], where: "mgmt", name: :federated_credentials_mgmt_user_index)
  end
end
