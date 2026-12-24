defmodule Console.Devboxes.AgyTest do
  use Console.DataCase, async: true
  use Mimic
  alias Console.Devboxes
  alias Console.Devboxes.{AgentCredentials, Billing, Ingest, ProxyModels}
  alias Console.Schema.{AgentCredential, DevboxInstance, DevboxInstanceSession, User, Workbench}
  alias Console.Schema.{DeploymentSettings, Devbox}

  setup do
    vertex = %DeploymentSettings.AI.Vertex{model: "gemini-a", tool_model: "gemini-b", proxy_models: ["gemini-c"]}
    settings = %DeploymentSettings{ai: %DeploymentSettings.AI{enabled: true, provider: :vertex, vertex: vertex}}
    stub(Console.Deployments.Settings, :fetch, fn -> settings end)
    agent = %Devbox.Agent{type: :agy, probe_status: :ok, default_model: "gemini-a", allowed_models: ["gemini-a", "vertex/gemini-b"]}
    box = %Devbox{agents: [agent], autonomy: %Devbox.AutonomyPolicy{default: :full, max: :full}}
    {:ok, box: box, agent: agent}
  end

  test "start requires a successful probe, full autonomy and an allowed model", %{box: box, agent: agent} do
    assert {:ok, %{agent: :agy, model: "vertex/gemini-a"}} = Devboxes.resolve_catalog(box, %{agent: :agy})
    assert {:error, _} = Devboxes.resolve_catalog(box, %{agent: :agy, model: "vertex/gemini-c"})
    assert {:error, _} = Devboxes.check_agent(box, %{agent | probe_status: :missing})
    assert {:error, _} = Devboxes.check_agent(%{box | autonomy: nil}, agent)
    assert {:error, _} = Devboxes.check_agent(box, %{agent | allowed_models: ["gemini-unknown"]})
  end

  test "a stale session cannot request a removed model or restricted autonomy", %{box: box} do
    for value <- ~w(gemini-b vertex/gemini-b) do
      opts = %{"model" => value, "autonomy" => "full"}
      assert {:ok, ^opts} = Devboxes.check_agent_options(box, :agy, opts, [])
    end
    for opts <- [%{"model" => "gemini-c"}, %{"autonomy" => "manual"}, %{"autonomy" => "auto"}] do
      assert {:error, _} = Devboxes.check_agent_options(box, :agy, opts, [])
    end
    assert {:error, _} = Devboxes.check_agent_options(%{box | agents: []}, :agy, %{}, [])
    catalog = [%{category: "model", config_id: "agent-model"}]
    assert {:error, _} = Devboxes.check_agent_options(box, :agy, %{"agent-model" => "gemini-c"}, catalog)
    for mode <- ~w(subscription api_key) do
      assert {:error, _} = Devboxes.resolve_catalog(box, %{agent: :agy, model: "gemini-c"}, %{"agy" => mode})
    end
  end

  test "personal modes use native runner IDs and require an explicit list", %{box: box, agent: agent} do
    for mode <- [:subscription, :api_key] do
      billing = %{"agy" => %{"billing" => to_string(mode)}}
      assert Devboxes.offered_models(agent, mode) == ["gemini-a"]
      proxy_only = %{agent | allowed_models: ["vertex/gemini-3.5-flash"]}
      assert {:error, _} = Devboxes.check_agent(box, proxy_only, mode)
      legacy = %{agent | allowed_models: ["gemini-3.1-pro-low", "gemini-4-neon-xhigh"]}
      assert {:error, _} = Devboxes.check_agent(box, legacy, mode)
      assert {:error, _} = Devboxes.resolve_catalog(box, %{agent: :agy, model: "gemini-b"}, billing)
      assert {:ok, %{model: "gemini-a"}} = Devboxes.resolve_catalog(box, %{agent: :agy}, billing)
      assert {:error, _} = Devboxes.check_agent(box, %{agent | allowed_models: []}, mode)
      assert {:error, _} = Devboxes.check_agent_options(box, :agy, %{"model" => "vertex/gemini-b"}, [], mode)
    end
  end

  test "personal billing protects all agents, terminals and snapshots, including after a policy change" do
    owner = insert(:user)
    other = insert(:user)
    wb = insert(:workbench, write_bindings: [%{user_id: other.id}],
      configuration: %Workbench.Configuration{devbox: %Workbench.Configuration.Devbox{allow_subscription_credentials: true}})
    for mode <- [:subscription, :api_key] do
      inst = insert(:devbox_instance, user: owner, workbench: wb, agent_billing: %{"agy" => %{"billing" => to_string(mode)}})
      assert {:ok, ^inst} = Billing.check(inst, :agy, owner)
      assert {:error, _} = Billing.check(inst, :agy, other)
      assert {:error, _} = Billing.check(inst, :claude, other)
      refute Console.Deployments.Policies.Rbac.evaluate(inst, other, :read)
      assert {:error, _} = Console.Deployments.Policies.can?(other, inst, :write)
      assert :pass = Console.Deployments.Policies.can?(other, inst, :cancel)
      admin = %{other | roles: %User.Roles{admin: true}}
      assert {:error, _} = Console.Deployments.Policies.can?(admin, inst, :read)
      assert {:error, _} = Console.Deployments.Policies.can?(admin, inst, :write)
      assert :pass = Console.Deployments.Policies.can?(admin, inst, :cancel)
      assert :pass = Console.Deployments.Policies.can?(%{owner | roles: admin.roles}, inst, :read)
      assert {:error, _} = Billing.check(%{inst | workbench: %Workbench{}}, :agy, owner)
      assert {:error, _} = Billing.snapshot_allowed(inst)
      topics = Console.GraphQl.Topic.infer(%{inst | id: "box", workbench_id: "wb"}, nil) |> Keyword.values()
      assert "workbenches:wb:devbox_instances:#{owner.id}" in topics
      refute "workbenches:wb:devbox_instances" in topics
      assert "devbox_instances:box" in topics
      assert {:error, _} = Billing.update(inst, %{agent: :agy, billing: :proxy}, owner)
    end
  end

  test "the key is write-only, bound to Google's header and cannot be made a default" do
    key = "test." <> String.duplicate("x", 35)
    assert {:ok, %{}} = AgentCredentials.shape(:gemini_api_key, key)
    assert {:error, _} = AgentCredentials.shape(:gemini_api_key, key <> "\nheader")
    assert {:error, _} = AgentCredentials.set_default_billing(:agy, true, %User{})
    cred = %AgentCredential{kind: :gemini_api_key, provider: :agy, secret: key}
    refute inspect(cred) =~ key
    assert AgentCredentials.usable?(cred)
    refute AgentCredentials.usable?(%{cred | expires_at: DateTime.add(DateTime.utc_now(), -1)})
    assert %{token: ^key, host: "generativelanguage.googleapis.com", header_name: "x-goog-api-key", header_format: "%s"} =
      AgentCredentials.credential(cred, %DevboxInstance{})
  end

  test "native workspace paths fit the thread record without rewriting nested checkouts to another repository" do
    for {listed, stored} <- [{"/home/dev", "~"}, {"/home/dev/checkout", "~/checkout"}, {"/home/dev/checkout/src", nil}] do
      thread = %DevboxInstanceSession{instance_id: Ecto.UUID.generate(), kind: :thread, status: :active}
      changeset = DevboxInstanceSession.changeset(thread, %{agent: :agy, imported: true, cwd: Ingest.relative_cwd(listed)})
      assert changeset.valid?
      assert Ecto.Changeset.get_field(changeset, :cwd) == stored
    end
  end

  test "Antigravity only offers proxy models explicitly permitted by the runner" do
    agent = %Devbox.Agent{type: :agy}
    proxy = %{models: ~w(vertex/gemini-3.5-flash vertex/gemini-4-neon)}
    assert ProxyModels.narrow(agent, ["offline"], nil) == []
    assert ProxyModels.narrow(agent, [], proxy) == proxy.models
    assert ProxyModels.narrow(agent, [], %{models: ["vertex/gemini-a?b", "vertex/gemini-", "other/gemini-a"]}) == []
    assert Devboxes.offered_models(agent, :subscription) == []
    assert ProxyModels.narrow(%{agent | allowed_models: ["other"]}, [], proxy) == []
    for id <- ~w(vertex/gemini-4-neon gemini-4-neon) do
      assert ProxyModels.narrow(%{agent | default_model: id}, [], proxy) == Enum.reverse(proxy.models)
      assert ProxyModels.narrow(%{agent | allowed_models: [id]}, [], proxy) == ["vertex/gemini-4-neon"]
    end
  end
end
