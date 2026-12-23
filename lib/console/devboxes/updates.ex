defmodule Console.Devboxes.Updates do
  @moduledoc """
  Moves instances to their box's current template revision.  A box rolls a new revision when its environment image
  or its devbox-daemon changes (the deployment operator delivers the daemon, so an operator upgrade is enough); an
  instance behind it is outdated, and updating it restarts it on the new revision with its home volume and threads.

  The devbox-gateway owns updates: it applies the runner's `spec.instanceUpdatePolicy` (onResume, onIdle and
  forceAfter) to its own instances, and reports each move's outcome, and the deadline of a forced one, with the
  instance's status (`Console.Devboxes.Ingest`).  Console schedules nothing; it only passes on an owner's request to
  update their instance now.
  """
  use Console.Services.Base
  import Console.Deployments.Policies
  alias Console.Devboxes
  alias Console.Devboxes.Control
  alias Console.Schema.{DevboxInstance, User}

  @type instance_resp :: {:ok, DevboxInstance.t} | Console.error

  @doc """
  Updates one instance now, for its owner or anyone who can manage it.  A running instance restarts.  The gateway
  accepts the move and reports its progress and outcome with the instance's status.
  """
  @spec rebase_instance(binary, User.t) :: instance_resp
  def rebase_instance(id, %User{} = user) do
    with {:ok, inst} <- allow(Devboxes.get_instance!(id), user, :cancel),
         {:ok, inst} <- Devboxes.ensure_status(inst, [:running, :suspended]),
         {:ok, inst} <- ensure_outdated(Repo.preload(inst, [:devbox])) do
      Control.rebase_instance(inst, %{reason: "requested by #{user.email}", principal: user})
      |> Devboxes.control_result(inst)
    end
  end

  defp ensure_outdated(%DevboxInstance{} = inst) do
    case DevboxInstance.outdated?(inst) do
      true -> {:ok, inst}
      false -> {:error, "this devbox instance is already on its box's current revision"}
    end
  end

  @doc "How many live instances of a box are behind its current revision"
  @spec outdated_count(binary) :: integer
  def outdated_count(devbox_id) do
    DevboxInstance.for_devbox(devbox_id)
    |> DevboxInstance.live()
    |> DevboxInstance.outdated()
    |> Repo.aggregate(:count)
  end
end
