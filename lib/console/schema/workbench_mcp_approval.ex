defmodule Console.Schema.WorkbenchMcpApproval do
  @moduledoc """
  A human approval gating one edit tool call on the workbench MCP server, and the call's eventual outcome.

  Created pending when an edit tool is called, and decided only by a user acting through console: the approval page,
  the console-owned devbox interaction it raises on a devbox thread, or, for MCP clients that aren't devboxes, the
  user's own reply to an elicitation (see `Console.AI.Workbench.MCP.Approvals`).

  Once approved, console runs the call itself and records its `result` or `error`.  `delivery` says who hands that
  outcome back: the MCP call still waiting on it (`inline`), or a prompt to the devbox thread once that call has given
  up waiting (`async`).  `delivered_at` is claimed by whichever does, so it's delivered once.  A thread delivery that
  fails is retried a bounded number of times (`delivery_attempts`), and not at all once the thread or its box is
  gone; `delivery_error` says why it didn't land.  An expired approval is never delivered.
  """
  use Console.Schema.Base
  alias Console.Schema.{DevboxInstance, DevboxInstanceSession, User, Workbench, WorkbenchTool}

  defenum Status, pending: 0, approved: 1, denied: 2, expired: 3
  defenum Delivery, inline: 0, async: 1

  schema "workbench_mcp_approvals" do
    field :tool,           :string
    field :arguments,      :map
    field :explanation,    :string
    field :mcp_session_id, :string
    field :status,         Status, default: :pending
    field :delivery,       Delivery, default: :inline
    field :result,         :string
    field :error,          :string
    field :decided_at,     :utc_datetime_usec
    field :expires_at,     :utc_datetime_usec
    field :executed_at,    :utc_datetime_usec
    field :delivered_at,   :utc_datetime_usec
    field :delivery_attempts, :integer, default: 0
    field :delivery_error, :string

    belongs_to :workbench, Workbench
    belongs_to :user,      User
    belongs_to :instance,  DevboxInstance
    belongs_to :session,   DevboxInstanceSession
    belongs_to :approver,  User
    # the function a function tool call was approved for, so a replacement under the same name can't inherit it
    belongs_to :workbench_tool, WorkbenchTool

    timestamps()
  end

  def for_workbench(query \\ __MODULE__, workbench_id) do
    from(a in query, where: a.workbench_id == ^workbench_id)
  end

  def pending(query \\ __MODULE__) do
    from(a in query, where: a.status == ^:pending)
  end

  def expired(query \\ __MODULE__) do
    now = DateTime.utc_now()
    from(a in query, where: a.status == ^:pending and a.expires_at < ^now)
  end

  def ordered(query \\ __MODULE__, order \\ [desc: :inserted_at]) do
    from(a in query, order_by: ^order)
  end

  @valid ~w(workbench_id user_id instance_id session_id mcp_session_id workbench_tool_id tool arguments explanation expires_at)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> validate_required(~w(workbench_id user_id tool expires_at)a)
    |> foreign_key_constraint(:workbench_id)
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:instance_id)
    |> foreign_key_constraint(:session_id)
  end

  def decision_changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, ~w(status approver_id decided_at)a)
    |> validate_required(~w(status decided_at)a)
    |> validate_inclusion(:status, ~w(approved denied expired)a)
  end

  def outcome_changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, ~w(result error executed_at)a)
    |> validate_required(~w(executed_at)a)
  end

  def delivery_changeset(model, attrs \\ %{}) do
    cast(model, attrs, ~w(delivery delivered_at delivery_attempts delivery_error)a)
  end
end
