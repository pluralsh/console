defmodule Console.Repo.Migrations.AddFederatedCredentialKubernetes do
  use Ecto.Migration

  def change do
    alter table(:federated_credentials) do
      # the service account of a cluster the credential is for, whose keys the console reads through KAS
      add :kubernetes, :map
    end
  end
end
