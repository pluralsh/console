defmodule Console.Deployments.Pr.Dispatcher do
  import Console.Deployments.Pr.Git
  import Console.Deployments.Pr.Utils
  alias Console.Repo
  alias Console.Deployments.{Pr.Config, Pr.File, Pr.Review, Git.Discovery, Tar, Settings}
  alias Console.Commands.{Plural}
  alias Console.Deployments.Pr.Impl.{Github, Gitlab, BitBucket, BitBucketDatacenter, Azure}
  alias Console.Schema.{PrAutomation, PullRequest, ScmConnection, ScmWebhook, GitRepository, DeploymentSettings}

  @type pr_attrs :: %{title: binary, body: binary, branch: binary}
  @type pr_resp :: {:ok, pr_attrs} | Console.error
  @type commit_status_attrs :: %{sha: binary, url: binary, name: binary, description: binary}
  @type commit_status :: :queued | :pending | :running | :failed | :successful | :cancelled

  @doc """
  Create a pull request for the given SCM, and return the title + url of the pr if successful
  """
  @callback create(pr :: PrAutomation.t, branch :: binary, context :: map) :: pr_resp
  @callback create(pr :: PrAutomation.t, branch :: binary, context :: map, labels :: [binary]) :: pr_resp

  @doc """
  Creates a webhook using the credentials in this connection
  """
  @callback webhook(conn :: ScmConnection.t, hook :: ScmWebhook.t) :: :ok | Console.error

  @doc """
  Gets updates to perform in response to a pr webhook event
  """
  @callback pr(msg :: map) :: {:ok, binary, map} | :ignore

  @doc """
  Creates a review on a given pr
  """
  @callback review(conn :: ScmConnection.t, pr :: PullRequest.t, message :: binary) :: {:ok, binary} | Console.error

  @doc """
  Creates or updates an agent review and adds its inline comments.
  """
  @callback agent_review(conn :: ScmConnection.t, pr :: PullRequest.t, review :: Review.t()) ::
              {:ok, binary} | Console.error

  @callback approve(conn :: ScmConnection.t, pr :: PullRequest.t, message :: binary) :: {:ok, binary} | Console.error

  @callback files(conn :: ScmConnection.t, url :: binary) :: {:ok, [File.t]} | Console.error

  @callback commit_status(conn :: ScmConnection.t, pr :: PullRequest.t, id :: binary | nil, status :: commit_status, attrs :: commit_status_attrs) :: :ok | Console.error

  @callback merge(conn :: ScmConnection.t, pr :: PullRequest.t) :: :ok | Console.error

  @callback pr_info(url :: binary) :: {:ok, %{atom => binary}} | Console.error

  @callback pr_details(conn :: ScmConnection.t, url :: binary) ::
              {:ok, %{title: binary, body: binary}} | Console.error

  @callback slug(url :: binary) :: {:ok, binary} | Console.error

  @doc """
  Fully creates a pr against the working dispatcher implementation
  """
  @spec create(PrAutomation.t, binary, map) :: pr_resp
  def create(%PrAutomation{} = pr, branch, ctx) when is_binary(branch) do
    %PrAutomation{connection: conn} = pr = Repo.preload(pr, [:connection, :repository])
    pr = put_in(pr.identifier, resolve_repo(pr.identifier))
    with {:ok, conn} <- setup(%{conn | branch: template_branch(pr.branch, ctx)}, pr.identifier, branch),
         {:ok, f} <- Config.config(pr, branch, ctx),
         {:ok, ext} <- external_git(pr),
         {:ok, _} <- Plural.template(f, conn.dir, ext, PrAutomation.proxy_env(pr)),
         {:ok, pr} <- ai_edit(pr, conn.dir, ctx),
         {:ok, msg} <- maybe_render_message(pr, ctx),
         {:ok, _} <- commit(conn, msg),
      do: handle_create(pr, conn, branch, ctx)
  end
  def create(_, _, _), do: {:error, "no branch specified for this pr"}

  defp handle_create(%PrAutomation{patch: true} = pr, conn, branch, ctx) do
    with {:ok, title, body} <- description(pr, ctx),
         {:ok, patch} <- commit_patch(conn),
      do: {:ok, %{title: title, body: body, branch: branch, url: "<patch>", patch: patch}}
  end

  defp handle_create(%PrAutomation{} = pr, conn, branch, ctx) do
    impl = dispatcher(conn)
    with {:ok, _} <- push(conn, branch),
      do: impl.create(%{pr | branch: conn.branch, connection: conn}, branch, ctx, pr.labels || [])
  end

  def pr(%ScmConnection{} = conn, title, body, url, base, head, opts \\ []) do
    impl = dispatcher(conn)
    with {:ok, slug} <- impl.slug(url) do
      impl.create(%PrAutomation{
        ignore_templates: true,
        title: title,
        connection_id: conn.id,
        connection: conn,
        message: body,
        branch: base,
        identifier: slug,
        draft: Keyword.get(opts, :draft, false),
        adopt_existing: Keyword.get(opts, :adopt_existing, false)
      }, head, %{}, Keyword.get(opts, :labels) || [])
    end
  end

  def webhook(%ScmConnection{} = conn, %ScmWebhook{} = hook) do
    impl = dispatcher(conn)
    impl.webhook(conn, hook)
  end

  def pr_data(%ScmWebhook{} = hook, body) do
    impl = dispatcher(hook)
    impl.pr(body)
  end

  def review(%ScmConnection{} = conn, %PullRequest{} = pr, body) do
    impl = dispatcher(conn)
    impl.review(conn, pr, body)
  end

  def agent_review(%ScmConnection{} = conn, %PullRequest{} = pr, %Review{} = review) do
    impl = dispatcher(conn)
    impl.agent_review(conn, pr, review)
  end

  def approve(%ScmConnection{} = conn, %PullRequest{} = pr, body) do
    impl = dispatcher(conn)
    impl.approve(conn, pr, body)
  end

  def merge(%ScmConnection{} = conn, %PullRequest{} = pr) do
    impl = dispatcher(conn)
    impl.merge(conn, pr)
  end

  def commit_status(%ScmConnection{} = conn, %PullRequest{} = pr, sha, status, attrs) do
    impl = dispatcher(conn)
    impl.commit_status(conn, pr, sha, status, attrs)
  end

  def files(%ScmConnection{} = conn, url) do
    impl = dispatcher(conn)
    impl.files(conn, url)
  end

  def pr_info(%ScmConnection{} = conn, url) do
    impl = dispatcher(conn)
    impl.pr_info(url)
  end

  def pr_details(%ScmConnection{} = conn, url) do
    impl = dispatcher(conn)
    impl.pr_details(conn, url)
  end

  defp external_git(%PrAutomation{repository: %GitRepository{} = git, git: %{ref: _, folder: _} = ref1, creates: %{git: %{ref: _, folder: _} = ref2}}),
    do: external_git(git, [ref1, ref2])
  defp external_git(%PrAutomation{repository: %GitRepository{} = git, git: %{ref: _, folder: _} = ref}),
    do: external_git(git, ref)
  defp external_git(%PrAutomation{repository: %GitRepository{} = git, creates: %{git: %{ref: _, folder: _} = ref}}),
    do: external_git(git, ref)
  defp external_git(_), do: {:ok, nil}

  defp external_git(%GitRepository{} = git, ref) when is_map(ref) or is_list(ref) do
    with {:ok, dir} <- Briefly.create(directory: true),
         {:ok, contents} <- git_contents(git, ref),
         :ok <- Console.dump_folder(dir, contents),
      do: {:ok, dir}
  end
  defp external_git(_, _), do: {:ok, nil}

  defp maybe_render_message(%PrAutomation{ignore_templates: true, message: msg}, _),
    do: {:ok, msg}
  defp maybe_render_message(%PrAutomation{} = pr, ctx),
    do: render_solid(pr.message, ctx)

  defp git_contents(%GitRepository{} = git, [_ | _] = refs) do
    Enum.reduce_while(refs, %{}, fn ref, acc ->
      with {:ok, f} <- Discovery.fetch(git, ref),
           {:ok, contents} <- Tar.tar_stream(f) do
        {:cont, Map.merge(acc, Map.new(contents))}
      else
        {:error, _} = err -> {:halt, err}
      end
    end)
    |> case do
      %{} = contents -> {:ok, contents}
      {:error, _} = err -> err
    end
  end

  defp git_contents(%GitRepository{} = git, %{ref: _, folder: _} = ref) do
    with {:ok, f} <- Discovery.fetch(git, ref),
      do: Tar.tar_stream(f)
  end

  defp resolve_repo("mgmt") do
    case Settings.cached() do
      %DeploymentSettings{mgmt_repo: r} when is_binary(r) -> r
      _ -> "mgmt"
    end
  end
  defp resolve_repo(identifier), do: identifier

  defp template_branch(branch, %{} = ctx) when is_binary(branch) do
    case render_solid(branch, ctx) do
      {:ok, branch} -> branch
      _ -> branch
    end
  end
  defp template_branch(branch, _), do: branch

  def dispatcher(%{type: :github}), do: Github
  def dispatcher(%{type: :gitlab}), do: Gitlab
  def dispatcher(%{type: :bitbucket}), do: BitBucket
  def dispatcher(%{type: :bitbucket_datacenter}), do: BitBucketDatacenter
  def dispatcher(%{type: :azure_devops}), do: Azure
end
