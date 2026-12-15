defmodule Console.Repo.Migrations.MoveWorkloadIdentitiesOntoRuns do
  use Ecto.Migration

  # the identity the operator registers for a workload now lives on the run it describes, instead of a table of its own
  def change do
    drop_if_exists table(:workload_identities)

    alter table(:stack_runs), do: add(:pod_identity, :map)
    alter table(:sentinel_run_jobs), do: add(:pod_identity, :map)
    alter table(:agent_runs), do: add(:pod_identity, :map)
  end
end
