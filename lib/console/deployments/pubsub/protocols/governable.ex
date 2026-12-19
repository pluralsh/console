defprotocol Console.Deployments.PubSub.Governable do
  @fallback_to_any true

  @doc """
  Handles an event for a governance workflow
  """
  @spec reconcile(term) :: :ok | {:error, any}
  def reconcile(event)
end

defimpl Console.Deployments.PubSub.Governable, for: Any do
  def reconcile(_), do: :ok
end

defimpl Console.Deployments.PubSub.Governable, for: Console.PubSub.PullRequestCreated do
  alias Console.Repo
  alias Console.Schema.PullRequest
  alias Console.Deployments.Pr.Governance.Provider

  def reconcile(%@for{item: %PullRequest{governance_id: id} = pr}) when is_binary(id) do
    with %PullRequest{} = pr = Repo.preload(pr, [:governance]),
         {:ok, result} <- Provider.open(pr),
         {:ok, _} <- add_state(pr, result) do
      :ok
    end
  end
  def reconcile(_), do: :ok

  def add_state(%PullRequest{} = pr, state) do
    pr
    |> PullRequest.changeset(%{governance_state: state})
    |> Repo.update()
  end
end


defimpl Console.Deployments.PubSub.Governable, for: Console.PubSub.PullRequestUpdated do
  alias Console.Repo
  alias Console.Schema.PullRequest
  alias Console.Deployments.Pr.Governance.Provider

  def reconcile(%@for{item: %PullRequest{governance_changed: true, governance_id: id} = pr}) when is_binary(id) do
    with %PullRequest{} = pr = Repo.preload(pr, [:governance]),
         {:ok, result} <- Provider.open(pr),
         {:ok, _} <- add_state(pr, result) do
      :ok
    end
  end

  def reconcile(%@for{item: %PullRequest{governance_id: id, status: status} = pr}) when is_binary(id) and status in [:merged, :closed] do
    with %PullRequest{} = pr = Repo.preload(pr, [:governance]),
         {:ok, _} <- Provider.close(pr) do
      :ok
    end
  end
  def reconcile(_), do: :ok

  def add_state(%PullRequest{} = pr, state) do
    pr
    |> PullRequest.changeset(%{governance_state: state})
    |> Repo.update()
  end
end

defimpl Console.Deployments.PubSub.Governable, for: Console.PubSub.PullRequestMergeCronSet do
  alias Console.Schema.{PullRequest, ScmConnection}
  alias Console.Deployments.Git
  alias Console.Deployments.Pr.Dispatcher

  def reconcile(%@for{item: %PullRequest{merge_cron: cron, status: :open} = pr}) when is_binary(cron) do
    with %ScmConnection{} = conn <- Git.default_scm_connection(),
         {:ok, _} <- Dispatcher.review(conn, %{pr | comment_id: nil}, message(pr)) do
      :ok
    else
      nil -> {:error, "no default scm connection to comment with"}
      err -> err
    end
  end
  def reconcile(_), do: :ok

  defp message(%PullRequest{merge_cron: cron, merge_attempt_at: at}) do
    """
    :eyes: **Plural is watching this pull request** on the merge cron `#{cron}`, and will merge it automatically once it's approved.
    #{next_attempt(at)}
    """
  end

  defp next_attempt(%DateTime{} = at), do: "\nThe next merge attempt is at #{DateTime.to_iso8601(at)}."
  defp next_attempt(_), do: ""
end
