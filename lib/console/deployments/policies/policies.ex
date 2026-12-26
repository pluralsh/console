defmodule Console.Deployments.Policies do
  use Console.Policies.Base
  import Console.Deployments.Policies.Rbac, only: [rbac: 3]
  alias Console.Repo
  alias Console.Deployments.{Services, Clusters, Global, BootstrapPolicies, Workbenches, Settings}
  alias Console.Schema.{
    User,
    Cluster,
    Service,
    PipelineGate,
    ClusterBackup,
    ClusterRestore,
    ManagedNamespace,
    StackRun,
    RunStep,
    RunLog,
    Stack,
    TerraformState,
    AiInsight,
    ServiceImport,
    BootstrapToken,
    AgentRuntime,
    AgentRun,
    SentinelRunJob,
    WorkbenchJob,
    Flow,
    FlowWorkbench,
    WorkbenchJobActivity,
    Devbox,
    DevboxInstance,
    DevboxInstanceSession,
    DevboxInstanceInteraction,
    DevboxSnapshot,
    WorkbenchDevbox
  }

  @binding_fields ~w(read_bindings write_bindings create_bindings git_bindings assume_bindings notification_bindings request_bindings approve_bindings)a

  def can?(%User{bootstrap: %BootstrapToken{}} = user, res, action), do: BootstrapPolicies.can?(user, res, action)
  def can?(user, res, :token), do: can?(user, res, :write)

  def can?(%User{scopes: [_ | _] = scopes, api: api} = user, res, action) do
    case Console.Users.AccessTokens.scopes_match?(scopes, api, Map.get(resource(res), :id)) do
      true -> can?(%{user | scopes: nil}, res, action)
      false -> {:error, "token scopes not satisfied"}
    end
  end

  def can?(%Cluster{scopes: [_ | _]} = cluster, %Ecto.Changeset{} = cs, action),
    do: changeset_check(cluster, cs, action)

  # a scoped workload reaches steps and logs through the run it is bound to
  def can?(%Cluster{scopes: [_ | _]} = cluster, %RunStep{} = step, action) do
    %{run: run} = Repo.preload(step, [:run])
    can?(cluster, run, action)
  end

  def can?(%Cluster{scopes: [_ | _]} = cluster, %RunLog{} = log, action) do
    %{step: step} = Repo.preload(log, [step: :run])
    can?(cluster, step, action)
  end

  # and a stack's terraform state through the stack, whose id the scope has, not the state's own.  Once the scope is
  # satisfied the state is held to its own rules as any cluster is, a lock included
  def can?(%Cluster{scopes: [_ | _]} = cluster, %TerraformState{} = state, action) do
    %{stack: stack} = Repo.preload(state, [:stack])

    case can?(cluster, stack, action) do
      :pass -> can?(%{cluster | scopes: nil, api: nil}, state, action)
      err -> err
    end
  end

  def can?(%Cluster{scopes: [_ | _] = scopes, api: api} = cluster, res, action) do
    res = resource(res)
    case Console.Users.AccessTokens.scopes_match?(scopes, api, Map.get(res, :id)) do
      true -> can?(%{cluster | scopes: nil}, res, action)
      false -> {:error, "token scopes not satisfied"}
    end
  end

  def can?(user, %AiInsight{} = insight, action) do
    case Repo.preload(insight, [:stack, :service]) do
      %{stack: %Stack{} = stack} -> can?(user, stack, action)
      %{service: %Service{} = svc} -> can?(user, svc, action)
      _ -> {:error, "forbidden"}
    end
  end

  def can?(user, %Ecto.Changeset{} = cs, action),
    do: changeset_check(user, cs, action)

  # a record that hasn't been saved can't grant its creator anything: its own bindings are cleared whatever ones it
  # sets, so the check falls through to its parent.  This holds for every action, since creates check :write as often
  # as :create
  def can?(user, %{__meta__: %Ecto.Schema.Metadata{state: :built}, read_bindings: r, write_bindings: w} = resource, action)
      when r != [] or w != [] or (is_map_key(resource, :create_bindings) and resource.create_bindings != []),
      do: can?(user, clear_bindings(resource), action)
  def can?(user, %{read_bindings: r, write_bindings: w} = resource, :create) when r != [] and w != [],
      do: can?(user, Map.merge(resource, %{read_bindings: [], write_bindings: []}), :create)


  def can?(%User{id: id}, %WorkbenchJob{user_id: id}, :edit), do: :pass
  def can?(%User{} = user, %WorkbenchJob{flow_id: fid, workbench_id: wid} = job, :read) when is_binary(fid) do
    with %FlowWorkbench{} <- Workbenches.flow_association(fid, wid),
         %{flow: %Flow{} = flow} <- Repo.preload(job, [:flow]) do
      cascade(user, [
        {flow, :read},
        {%{job | flow_id: nil}, :read}
      ])
    else
      _ -> {:error, "this flow is not associated with the workbench"}
    end
  end
  def can?(%User{} = user, %WorkbenchJob{} = job, :edit), do: can?(user, job, :write)
  def can?(%User{} = user, %WorkbenchJob{} = job, :prompt), do: can?(user, job, :read)
  def can?(%Cluster{id: id}, %SentinelRunJob{cluster_id: id}, _), do: :pass
  def can?(%Cluster{id: id}, %AgentRuntime{cluster_id: id}, _), do: :pass

  def can?(%User{} = user, %WorkbenchJobActivity{status: :needs_approval} = a, :approve),
    do: can?(user, a, :read)
  def can?(%User{}, %WorkbenchJobActivity{}, :approve),
    do: {:error, "activity must be in needs approval status to be approved"}

  # A terminal reprompt sets followup even before the first PR. Both devbox entry points
  # check for an existing target in PullRequests.managed_run/4 after authorizing the owner.
  def can?(%User{id: id}, %AgentRun{user_id: id, runner_type: :devbox, followup: true, followup_pr_url: nil,
                                    devbox_instance_id: iid, devbox_instance_session_id: sid}, :pr)
    when is_binary(iid) and is_binary(sid), do: :pass
  def can?(%User{}, %AgentRun{followup: true}, :pr),
    do: {:error, "follow up agent runs cannot create additional pull requests"}
  def can?(%Cluster{id: id}, %AgentRun{} = run, _) do
    case Repo.preload(run, [:runtime]) do
      %AgentRun{runtime: %AgentRuntime{cluster_id: ^id}} -> :pass
      _ -> {:error, "forbidden"}
    end
  end

  def can?(%User{id: id}, %AgentRun{user_id: id}, _), do: :pass

  def can?(%Cluster{id: id}, %Devbox{cluster_id: id}, _), do: :pass
  def can?(%Cluster{id: id}, %DevboxInstance{} = inst, _) do
    case Repo.preload(inst, [:devbox]) do
      %DevboxInstance{devbox: %Devbox{cluster_id: ^id}} -> :pass
      _ -> {:error, "clusters can only access instances of their own devboxes"}
    end
  end
  def can?(%Cluster{}, %Devbox{}, _), do: {:error, "clusters can only access their own devboxes"}
  # New instances are authorized against the workbench before a run can bind them.
  def can?(user, %DevboxInstance{} = inst, :create), do: can?(user, inst, :read)
  def can?(%User{} = user, %DevboxInstance{} = inst, action) when action in [:pr, :prompt, :keep_awake, :cancel, :write] do
    with :pass <- ordinary_instance_action(user, inst, action), do: managed_mutation(user, inst.id, inst)
  end
  def can?(user, %DevboxSnapshot{} = snap, :create), do: can?(user, snap, :read)
  def can?(%User{id: id}, %DevboxSnapshot{user_id: id}, :delete), do: :pass
  def can?(%User{} = user, %DevboxInstanceSession{} = thread, action) when action in [:create, :prompt, :delete] do
    with :pass <- ordinary_thread_action(user, thread, action), do: managed_mutation(user, thread.instance_id, thread)
  end
  def can?(%User{} = user, %DevboxInstanceInteraction{} = interaction, :respond) do
    with :pass <- can?(user, interaction, :read), do: managed_mutation(user, interaction.instance_id, interaction)
  end
  # Keep the managed-run checks above, and enforce personal billing before the general admin grant.
  def can?(%User{roles: %{admin: true}} = user, %DevboxInstance{} = inst, _) do
    with :ok <- Console.Devboxes.Billing.check_personal_access(inst, user), do: :pass
  end
  def can?(%User{roles: %{admin: true}} = user, %type{} = resource, action)
      when type in [DevboxInstanceSession, DevboxInstanceInteraction],
      do: can?(user, Repo.preload(resource, :instance).instance, action)
  def can?(user, %struct{} = res, :delete)
    when struct in [Devbox, DevboxInstanceSession, DevboxInstanceInteraction, DevboxSnapshot, WorkbenchDevbox],
    do: can?(user, res, :write)

  def can?(%Cluster{id: id}, %ClusterRestore{} = restore, :read) do
    case Repo.preload(restore, [:backup]) do
      %ClusterRestore{backup: %ClusterBackup{cluster_id: ^id}} -> :pass
      _ -> {:error,  "forbidden"}
    end
  end

  def can?(%User{}, %ManagedNamespace{}, :read), do: :pass
  def can?(%Cluster{} = cluster, %ManagedNamespace{} = ns, :read) do
    cluster = Repo.preload(cluster, [:tags])
    case Global.match?(ns, cluster) do
      true -> :pass
      _ -> {:error, "this namespace is not bound to the cluster"}
    end
  end

  def can?(%Cluster{id: id}, %Stack{cluster_id: id}, :state), do: :pass


  def can?(user, %TerraformState{lock_id: lock_id, lock: %{id: lock_id}} = state, :state),
    do: can?(user, %{state | lock_id: nil}, :state)

  def can?(_, %TerraformState{lock_id: id, lock: lock}, :state) when is_binary(id),
    do: {:error, {:locked, lock || %{}}}
  def can?(%User{} = user, %Stack{} = stack, :state), do: can?(user, stack, :write)

  def can?(%Cluster{id: id}, %StackRun{cluster_id: id}, _), do: :pass

  def can?(%Cluster{} = cluster, %RunStep{} = step, action) do
    %{run: run} = Repo.preload(step, [:run])
    can?(cluster, run, action)
  end

  def can?(%Cluster{} = cluster, %RunLog{} = step, action) do
    %{step: step} = Repo.preload(step, [step: :run])
    can?(cluster, step, action)
  end

  def can?(%Cluster{id: id}, %PipelineGate{cluster_id: id}, :read),
    do: :pass

  def can?(%Cluster{id: id}, %PipelineGate{cluster_id: id}, :update),
    do: :pass
  def can?(_, %PipelineGate{}, :update), do: {:error, "forbidden"}

  def can?(%Cluster{}, %PipelineGate{}, _), do: {:error, "forbidden"}

  def can?(%User{} = user, %PipelineGate{type: :approval} = g, :approve),
    do: can?(user, g, :write)
  def can?(_, %PipelineGate{}, :approve), do: {:error, "only approval gates can be approved"}

  def can?(%User{} = user, %Service{} = svc, :secrets),
    do: can?(user, %{svc | deleted_at: nil}, :write)
  def can?(%Cluster{id: id}, %Service{cluster_id: id}, :secrets), do: :pass
  def can?(%Cluster{id: id}, %Service{cluster_id: id}, :read), do: :pass

  def can?(actor, %TerraformState{} = state, :state) do
    %{stack: stack} = Repo.preload(state, [:stack])
    can?(actor, stack, :state)
  end

  def can?(%User{} = user, %ClusterBackup{cluster: %Cluster{} = cluster}, action),
    do: can?(user, cluster, action)

  def can?(%User{} = user, %Cluster{} = cluster, :view) do
    case can?(user, cluster, :read) do
      {:error, _} = err -> if Clusters.accessible_service?(cluster, user), do: :pass, else: err
      _ -> :pass
    end
  end

  def can?(%User{} = user, %ServiceImport{stack: %Stack{} = stack}, action), do: can?(user, stack, action)

  def can?(_, %Cluster{self: true}, :delete), do: {:error, "cannot delete the management cluster"}
  def can?(_, %Cluster{protect: true}, :delete), do: {:error, "this cluster has deletion protection enabled"}
  def can?(_, %Service{protect: true}, :delete), do: {:error, "this service has deletion protection enabled"}
  def can?(_, %Service{name: "deploy-operator"}, :delete),
    do: {:error, "cannot delete the deploy operator"}
  def can?(user, %Service{} = service, :delete) do
    case Services.referenced?(service.id) do
      true -> {:error, "cannot delete a cluster or provider service"}
      _ -> can?(user, %{service | deleted_at: nil}, :write)
    end
  end
  def can?(u, resource, :delete), do: can?(u, %{resource | deleted_at: nil}, :write)
  def can?(_, %ManagedNamespace{deleted_at: del}, :write) when not is_nil(del),
    do: {:error, "namespace deleting"}
  def can?(_, %Cluster{deleted_at: del}, :write) when not is_nil(del),
    do: {:error, "cluster deleting"}
  def can?(_, %Service{deleted_at: del}, :write) when not is_nil(del),
    do: {:error, "service deleting"}

  def can?(%User{roles: %{admin: true}}, _, _), do: :pass

  def can?(%User{id: id} = user, %Stack{actor_id: id, actor_changed: true} = stack, action),
    do: can?(user, %{stack | actor_changed: false}, action)

  def can?(_, %Stack{actor_changed: true}, :write),
    do: {:error, "you can only set yourself as actor unless you're an admin"}

  def can?(%User{} = user, %Stack{} = stack, :create) do
    %{cluster: %Cluster{} = cluster} = Repo.preload(stack, [:cluster])

    # rbac/3 answers :pass or an error tuple, both truthy, so the two checks must chain rather than `&&`
    with :pass <- rbac(stack, user, :write),
      do: can?(user, cluster, :write)
  end

  def can?(%User{} = user, %User{service_account: true} = sa, :assume), do: rbac(sa, user, :assume)

  def can?(%User{} = user, resource, action),
    do: rbac(resource, user, action)


  def can?(_, _, _), do: {:error, :forbidden}

  # A change to a saved record needs access to it both as it is and as it would be: as it is, so it can't be taken over
  # from wherever it lives (an upsert moving someone else's record into your project), and as it would be, so it can't
  # be moved somewhere you can't write.  rbac answers :pass, :continue or an error, so only an error stops the chain
  defp changeset_check(actor, %Ecto.Changeset{data: %{__meta__: %Ecto.Schema.Metadata{state: :loaded}} = data} = cs, action) do
    [
      fn -> can?(actor, data, action) end,
      fn -> moved_to(actor, cs) end,
      fn -> can?(actor, resource(cs), action) end
    ]
    |> Enum.reduce_while(:pass, fn check, _ ->
      case check.() do
        {:error, _} = err -> {:halt, err}
        res -> {:cont, res}
      end
    end)
  end
  defp changeset_check(actor, cs, action), do: can?(actor, resource(cs), action)

  # the record's own bindings (which a change is checked against) would let its writers move it anywhere, so moving it
  # to another project needs write on that project itself, and clearing its project write on the settings it then
  # falls back to
  defp moved_to(%User{} = user, %Ecto.Changeset{data: %{project_id: _}} = cs) do
    case Ecto.Changeset.fetch_change(cs, :project_id) do
      {:ok, id} when is_binary(id) -> can?(user, Settings.get_project!(id), :write)
      {:ok, nil} -> can?(user, Settings.fetch(), :write)
      :error -> :pass
    end
  end
  defp moved_to(_, _), do: :pass

  # a change to a saved record is checked against the bindings it already has, never ones the change would give it,
  # or anyone could grant themselves access to an existing record by sending their own binding along (as upserts do).
  # Its other changes (a new project, say) are what's checked, so moving it is held to where it goes
  defp resource(%Ecto.Changeset{data: %{__meta__: %Ecto.Schema.Metadata{state: :loaded}} = data} = cs),
    do: Map.merge(apply_changes(cs), Map.take(data, @binding_fields))
  defp resource(%Ecto.Changeset{} = cs), do: apply_changes(cs)
  defp resource(res), do: res

  defp managed_mutation(user, instance_id, resource) do
    case DevboxInstance.run_binding(instance_id) do
      {:ok, nil} -> :pass
      {:ok, run} ->
        with :pass <- can?(user, run, :update), do: can?(user, resource, :read)
      err -> err
    end
  end

  defp ordinary_instance_action(%User{id: uid}, %{user_id: uid}, :cancel), do: :pass
  # Workbench writers can stop a private box without opening it.
  defp ordinary_instance_action(user, inst, :cancel), do: can?(user, Repo.preload(inst, :workbench).workbench, :write)
  defp ordinary_instance_action(%User{roles: %{admin: true}} = user, inst, :write), do: can?(user, inst, :read)
  defp ordinary_instance_action(user, inst, :write), do: rbac(inst, user, :write)
  defp ordinary_instance_action(user, inst, _), do: can?(user, inst, :read)

  defp ordinary_thread_action(user, thread, action) when action in [:create, :prompt], do: can?(user, thread, :read)
  defp ordinary_thread_action(%User{id: uid}, %{user_id: uid}, :delete), do: :pass
  defp ordinary_thread_action(user, thread, :delete), do: can?(user, thread, :write)

  @doc """
  The actor as it should be checked against another resource a request references (a bound context, a source service,
  a linked workbench): a scoped token's api becomes that resource's own scopes, as `Console.GraphQl.Middleware.Scope`
  would set them for a direct request, so a grant on the referenced resource (restricted to its id, say) is what
  matches, rather than one on the resource the request is for.
  """
  @spec scoped_to(User.t | Cluster.t, atom | binary, :read | :write) :: User.t | Cluster.t
  def scoped_to(%User{scopes: [_ | _]} = user, resource, action), do: %{user | api: reference_scopes(resource, action)}
  def scoped_to(actor, _, _), do: actor

  defp reference_scopes(resource, :write), do: ["#{resource}.write"]
  defp reference_scopes(resource, :read), do: ["#{resource}.read", "#{resource}.write"]

  defp clear_bindings(resource) do
    Map.take(%{read_bindings: [], write_bindings: [], create_bindings: []}, Map.keys(resource))
    |> then(&Map.merge(resource, &1))
  end
end
