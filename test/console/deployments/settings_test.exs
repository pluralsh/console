defmodule Console.Deployments.SettingsTest do
  # inserts the console bot and the global deployment settings, unique rows other modules in this group insert in the
  # other order: run at once, two of them deadlock, each holding the row the other waits on
  use Console.DataCase, async: true, group: :console_bot_and_deployment_settings
  use Mimic
  alias Console.AI.Provider
  alias Console.PubSub
  alias Console.Deployments.Settings

  describe "#enable/1" do
    test "it will call the install command" do
      user = admin_user()
      insert(:deployment_settings)
      bot("console")
      %{deploy_token: old} = cluster = insert(:cluster, self: true)
      # tokens are hashed at rest, so a fresh one is minted to install with
      expect(Console.Commands.Plural, :install_cd, fn _, "deploy-" <> _ = token ->
        refute token == old
        %{id: id} = Console.Deployments.Clusters.get_by_deploy_token(token)
        ^id = cluster.id
        {:ok, ""}
      end)

      {:ok, updated} = Settings.enable(user)

      assert updated.enabled
    end
  end

  describe "#available_models/0" do
    test "it returns normalized models for configured providers" do
      deployment_settings(
        ai: %{
          enabled: true,
          openai: %{
            access_token: "key",
            model: "gpt-custom",
            tool_model: "gpt-tool",
            embedding_model: "embedding-custom",
            proxy_models: ["gpt-proxy", "gpt-tool", ""]
          },
          bedrock: %{
            region: "us-east-1",
            model_id: "anthropic.custom",
            endpoint: :mantle,
            proxy_models: ["anthropic.proxy"]
          }
        }
      )

      assert Settings.fetch_consistent().ai.bedrock.endpoint == :mantle

      assert Enum.map(Settings.available_models(), &Map.take(&1, [:provider, :model])) == [
               %{provider: :openai, model: "gpt-custom"},
               %{provider: :openai, model: "gpt-tool"},
               %{provider: :openai, model: "gpt-proxy"},
               %{provider: :bedrock, model: "anthropic.custom"},
               %{provider: :bedrock, model: "anthropic.claude-sonnet-5-5"},
               %{provider: :bedrock, model: "anthropic.proxy"}
             ]
    end

    test "it only returns models when ai is enabled and a provider is configured" do
      deployment_settings(ai: %{enabled: true})

      assert Settings.available_models() == []

      Console.Cache.flush()

      update_record(Settings.fetch_consistent(),
        ai: %{enabled: false, openai: %{access_token: "key"}}
      )

      assert Settings.available_models() == []
    end

    test "it falls back to defaults for partially configured providers" do
      openai_defaults = Provider.defaults(:openai)

      deployment_settings(
        ai: %{
          enabled: true,
          openai: %{access_token: "key"},
          anthropic: %{access_token: "anthropic-key"},
          azure: %{access_token: "azure-key", endpoint: "https://example.com/openai/deployments"},
          vertex: %{project: "project", location: "us-central1"},
          bedrock: %{region: "us-east-1"}
        }
      )

      assert model_fields() == [
               %{provider: :openai, model: openai_defaults[:model]},
               %{provider: :openai, model: openai_defaults[:tool_model]},
               %{provider: :openai, model: Enum.at(openai_defaults[:proxy_models], 0)},
               %{provider: :openai, model: Enum.at(openai_defaults[:proxy_models], 1)},
               %{provider: :anthropic, model: "claude-haiku-5-5"},
               %{provider: :anthropic, model: "claude-sonnet-5-5"},
               %{provider: :vertex, model: "claude-haiku-5-5"},
               %{provider: :vertex, model: "claude-sonnet-5-5"},
               %{provider: :bedrock, model: "anthropic.claude-haiku-5-5"},
               %{provider: :bedrock, model: "anthropic.claude-sonnet-5-5"},
               %{provider: :azure, model: "gpt-5.4-mini"},
               %{provider: :azure, model: "gpt-5.4"}
             ]
    end

    test "it ignores selected providers that are not configured" do
      openai_defaults = Provider.defaults(:openai)

      deployment_settings(
        ai: %{
          enabled: true,
          provider: :azure,
          tool_provider: :bedrock,
          embedding_provider: :vertex,
          openai: %{access_token: "key"}
        }
      )

      assert model_fields() == [
               %{provider: :openai, model: openai_defaults[:model]},
               %{provider: :openai, model: openai_defaults[:tool_model]},
               %{provider: :openai, model: Enum.at(openai_defaults[:proxy_models], 0)},
               %{provider: :openai, model: Enum.at(openai_defaults[:proxy_models], 1)}
             ]
    end

    test "it supports custom, proxy-only, and duplicate model configuration" do
      deployment_settings(
        ai: %{
          enabled: true,
          openai_compatible: %{
            base_url: "https://openai-compatible.example.com",
            model: "custom-default",
            proxy_models: ["custom-proxy", "custom-default", nil, "  "]
          },
          xai: %{
            model: "grok-custom",
            proxy_models: ["grok-proxy", "grok-custom"]
          },
          azure: %{
            access_token: "azure-key",
            endpoint: "https://example.com/openai/deployments",
            tool_model: "azure-tool",
            proxy_models: ["azure-proxy", "azure-tool"]
          }
        }
      )

      assert model_fields() == [
               %{provider: :openai_compatible, model: "custom-default"},
               %{provider: :openai_compatible, model: Provider.defaults(:openai)[:tool_model]},
               %{provider: :openai_compatible, model: "custom-proxy"},
               %{provider: :xai, model: "grok-custom"},
               %{provider: :xai, model: "grok-4.5"},
               %{provider: :xai, model: "grok-proxy"},
               %{provider: :azure, model: "gpt-5.4-mini"},
               %{provider: :azure, model: "azure-tool"},
               %{provider: :azure, model: "azure-proxy"}
             ]
    end
  end

  describe "#update/2" do
    test "admins can update global settings" do
      admin = admin_user()
      user = insert(:user)
      insert(:deployment_settings)

      {:ok, updated} = Settings.update(%{write_bindings: [%{user_id: user.id}]}, admin)

      %{write_bindings: [binding]} = Repo.preload(updated, [:write_bindings])
      assert binding.user_id == user.id
    end

    test "it cannot write escalate" do
      user = insert(:user)
      insert(:deployment_settings)

      {:error, _} = Settings.update(%{write_bindings: [%{user_id: user.id}]}, user)
    end

    test "it can create a migration if helm values were modified" do
      admin = admin_user()
      insert(:deployment_settings)

      {:ok, updated} = Settings.update(%{agent_helm_values: "bogus: values"}, admin)

      assert updated.agent_helm_values == "bogus: values"
      [%{id: id} = migration] = Console.Repo.all(Console.Schema.AgentMigration)
      assert migration.helm_values == "bogus: values"

      assert_receive {:event, %PubSub.DeploymentSettingsUpdated{item: ^updated}}
      assert_receive {:event, %PubSub.AgentMigrationCreated{item: %{id: ^id}}}
    end

    test "it announces the migration only after the settings commit" do
      admin = admin_user()
      insert(:deployment_settings)
      template = "{% if cluster.handle == \"mgmt\" %}\nimage:\n  tag: test\n{% endif %}\n"

      stub(PubSub.Broadcaster, :notify, fn
        %PubSub.AgentMigrationCreated{} = event ->
          refute Console.Repo.in_transaction?()
          assert Settings.fetch_consistent().agent_helm_values_templateable
          call_original(PubSub.Broadcaster, :notify, [event])

        event ->
          call_original(PubSub.Broadcaster, :notify, [event])
      end)

      {:ok, updated} = Settings.update(%{agent_helm_values: template, agent_helm_values_templateable: true}, admin)

      assert updated.agent_helm_values_templateable
      [%{id: id}] = Console.Repo.all(Console.Schema.AgentMigration)
      assert_receive {:event, %PubSub.AgentMigrationCreated{item: %{id: ^id}}}
    end

    test "it doesn't announce a migration if the update fails" do
      insert(:deployment_settings)
      reject(PubSub.Broadcaster, :notify, 1)

      {:error, _} = Settings.update(%{agent_helm_values: "bogus: values"}, insert(:user))

      assert Console.Repo.all(Console.Schema.AgentMigration) == []
    end

    test "non admins cannot update" do
      user = insert(:user)
      insert(:deployment_settings)

      {:error, _} = Settings.update(%{write_bindings: [%{user_id: user.id}]}, insert(:user))
    end
  end

  describe "#migrate_agents/0" do
    test "it will set agent deployment settings globally" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      insert(:deployment_settings)

      {:ok, update} = Settings.migrate_agents()

      assert update.agent_version

      [migration] = Console.Repo.all(Console.Schema.AgentMigration)
      assert migration.ref == update.agent_version
    end

    test "it announces the migration only after the agent version commits" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      insert(:deployment_settings)

      expect(PubSub.Broadcaster, :notify, fn %PubSub.AgentMigrationCreated{} = event ->
        refute Console.Repo.in_transaction?()
        call_original(PubSub.Broadcaster, :notify, [event])
      end)

      {:ok, update} = Settings.migrate_agents()

      assert_receive {:event, %PubSub.AgentMigrationCreated{item: %{ref: ref}}}
      assert ref == update.agent_version
    end

    test "if the agent has already been migrated, it won't go again" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      insert(:deployment_settings, agent_version: Settings.agent_ref())

      {:ok, _} = Settings.migrate_agents()

      [] = Console.Repo.all(Console.Schema.AgentMigration)
    end

    test "only the elected node can generate agent migrations" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      settings = insert(:deployment_settings)
      expect(Console.ClusterRing, :node, fn :agent_migrations -> :other_node end)

      {:error, _} = Settings.migrate_agents()

      assert refetch(settings).agent_version == settings.agent_version
      assert Console.Repo.all(Console.Schema.AgentMigration) == []
    end

    test "it will ignore if managing agents is not set" do
      insert(:user, bot_name: "console", roles: %{admin: true})
      insert(:deployment_settings, manage_agents: false)

      {:error, _} = Settings.migrate_agents()
    end
  end

  describe "#create_project/2" do
    test "admins can create a new project" do
      {:ok, proj} = Settings.create_project(%{name: "test"}, admin_user())

      assert proj.name == "test"
    end

    test "nonadmins cannot create projects" do
      user = insert(:user)

      {:error, _} =
        Settings.create_project(
          %{
            name: "test",
            write_bindings: [%{user_id: user.id}]
          },
          user
        )
    end
  end

  describe "#update_project/3" do
    test "admins can update a new project" do
      proj = insert(:project)

      {:ok, updated} =
        Settings.update_project(
          %{
            name: "test",
            write_bindings: [%{user_id: insert(:user).id}]
          },
          proj.id,
          admin_user()
        )

      assert updated.id == proj.id
      assert updated.name == "test"
    end

    test "nonadmins cannot update projects" do
      proj = insert(:project)
      user = insert(:user)

      {:error, _} =
        Settings.update_project(
          %{
            name: "test",
            write_bindings: [%{user_id: user.id}]
          },
          proj.id,
          user
        )
    end

    test "only admins can allow agents in a project" do
      user = insert(:user)
      proj = insert(:project, write_bindings: [%{user_id: user.id}])

      {:error, "only admins can configure agent workloads"} =
        Settings.update_project(%{name: "test", allow_agents: true}, proj.id, user)

      {:ok, updated} = Settings.update_project(%{name: "test", allow_agents: false}, proj.id, user)
      assert updated.name == "test"

      {:ok, updated} = Settings.update_project(%{name: "test", allow_agents: true}, proj.id, admin_user())
      assert updated.allow_agents

      {:error, "only admins can configure agent workloads"} =
        Settings.update_project(%{allow_agents: nil}, proj.id, user)
    end

    test "project writers can clear an unset agent workloads setting" do
      user = insert(:user)
      proj = insert(:project, write_bindings: [%{user_id: user.id}])

      {:ok, updated} = Settings.update_project(%{allow_agents: nil}, proj.id, user)
      refute updated.allow_agents
    end
  end

  describe "#delete_project/2" do
    test "admins can delete a new project" do
      proj = insert(:project)
      {:ok, deleted} = Settings.delete_project(proj.id, admin_user())

      assert deleted.id == proj.id
      assert deleted.name == proj.name
    end

    test "you cannot delete a nonempty project" do
      proj = insert(:project)
      insert(:cluster, project: proj)
      {:error, _} = Settings.delete_project(proj.id, admin_user())
    end

    test "nonadmins cannot delete projects" do
      proj = insert(:project)
      {:error, _} = Settings.delete_project(proj.id, insert(:user))
    end
  end

  describe "#upsert_cloud_connection/2" do
    test "admins can create a cloud connection" do
      {:ok, updated} =
        Settings.upsert_cloud_connection(
          %{
            provider: :aws,
            name: "test",
            configuration: %{
              aws: %{
                access_key_id: "access-key-id",
                secret_access_key: "secret-access-key",
                region: "us-east-1"
              }
            }
          },
          admin_user()
        )

      assert updated.name == "test"
      assert updated.provider == :aws
      assert updated.configuration.aws.access_key_id == "access-key-id"
      assert updated.configuration.aws.secret_access_key == "secret-access-key"
      assert updated.configuration.aws.region == "us-east-1"
    end

    test "admins can update a cloud connection" do
      conn = insert(:cloud_connection)

      {:ok, updated} =
        Settings.upsert_cloud_connection(
          %{
            name: conn.name,
            configuration: %{
              aws: %{
                access_key_id: "access-key-id",
                secret_access_key: "new-secret-access-key",
                region: "us-east-1"
              }
            }
          },
          admin_user()
        )

      assert updated.id == conn.id
      assert updated.name == conn.name
      assert updated.provider == :aws
      assert updated.configuration.aws.access_key_id == "access-key-id"
      assert updated.configuration.aws.secret_access_key == "new-secret-access-key"
      assert updated.configuration.aws.region == "us-east-1"
    end

    test "nonadmins cannot upsert cloud connections" do
      conn = insert(:cloud_connection)

      {:error, _} =
        Settings.upsert_cloud_connection(
          %{
            id: conn.id,
            name: "test",
            configuration: %{
              aws: %{
                access_key_id: "access-key-id",
                secret_access_key: "new-secret-access-key",
                region: "us-east-1"
              }
            }
          },
          insert(:user)
        )
    end
  end

  describe "#update_cloud_connection/3" do
    test "admins can update a cloud connection by id" do
      conn = insert(:cloud_connection)

      {:ok, updated} =
        Settings.update_cloud_connection(
          %{
            name: "updated-cloud-connection",
            configuration: %{
              aws: %{
                access_key_id: "access-key-id",
                secret_access_key: "new-secret-access-key",
                region: "us-east-1"
              }
            }
          },
          conn.id,
          admin_user()
        )

      assert updated.id == conn.id
      assert updated.name == "updated-cloud-connection"
      assert updated.provider == :aws
      assert updated.configuration.aws.access_key_id == "access-key-id"
      assert updated.configuration.aws.secret_access_key == "new-secret-access-key"
      assert updated.configuration.aws.region == "us-east-1"
    end

    test "admins cannot rename a cloud connection to an existing name" do
      conn = insert(:cloud_connection)
      existing = insert(:cloud_connection)

      {:error, changeset} =
        Settings.update_cloud_connection(
          %{
            name: existing.name,
            configuration: %{
              aws: %{
                access_key_id: "access-key-id",
                secret_access_key: "new-secret-access-key",
                region: "us-east-1"
              }
            }
          },
          conn.id,
          admin_user()
        )

      assert %{name: [_ | _]} = errors_on(changeset)
    end

    test "nonadmins cannot update cloud connections" do
      conn = insert(:cloud_connection)

      {:error, _} =
        Settings.update_cloud_connection(
          %{
            name: "test",
            configuration: %{
              aws: %{
                access_key_id: "access-key-id",
                secret_access_key: "new-secret-access-key",
                region: "us-east-1"
              }
            }
          },
          conn.id,
          insert(:user)
        )
    end
  end

  describe "#delete_cloud_connection/2" do
    test "admins can delete a cloud connection" do
      conn = insert(:cloud_connection)

      {:ok, deleted} = Settings.delete_cloud_connection(conn.id, admin_user())

      assert deleted.id == conn.id
      assert deleted.name == conn.name

      refute refetch(deleted)
    end

    test "nonadmins cannot delete cloud connections" do
      conn = insert(:cloud_connection)

      {:error, _} = Settings.delete_cloud_connection(conn.id, insert(:user))
    end
  end

  describe "#create_federated_credential/2" do
    test "admins can create a federated credential" do
      user = insert(:user)

      {:ok, updated} =
        Settings.create_federated_credential(
          %{
            issuer: "https://oidc.plural.sh",
            claims_like: %{"sub" => ".*@example.com"},
            scopes: ["createPullRequest"],
            user_id: user.id
          },
          admin_user()
        )

      assert updated.issuer == "https://oidc.plural.sh"
      assert updated.claims_like == %{"sub" => ".*@example.com"}
      assert updated.scopes == ["createPullRequest"]
      assert updated.user_id == user.id
    end

    test "nonadmins cannot create federated credentials" do
      {:error, _} =
        Settings.create_federated_credential(
          %{
            issuer: "https://oidc.plural.sh",
            claims_like: %{"sub" => ".*@example.com"},
            scopes: ["createPullRequest"]
          },
          insert(:user)
        )
    end
  end

  describe "#update_federated_credential/3" do
    test "admins can update a federated credential" do
      credential = insert(:federated_credential)

      {:ok, updated} =
        Settings.update_federated_credential(
          %{
            claims_like: %{"sub" => ".*@plural.sh"},
            scopes: ["createPullRequest"]
          },
          credential.id,
          admin_user()
        )

      assert updated.id == credential.id
      assert updated.claims_like == %{"sub" => ".*@plural.sh"}
    end

    test "nonadmins cannot create federated credentials" do
      {:error, _} =
        Settings.create_federated_credential(
          %{
            issuer: "https://oidc.plural.sh",
            claims_like: %{"sub" => ".*@example.com"},
            scopes: ["createPullRequest"]
          },
          insert(:user)
        )
    end
  end

  describe "#delete_federated_credential/2" do
    test "admins can delete a federated credential" do
      credential = insert(:federated_credential)
      {:ok, _} = Settings.delete_federated_credential(credential.id, admin_user())
    end

    test "nonadmins cannot delete federated credentials" do
      credential = insert(:federated_credential)
      {:error, _} = Settings.delete_federated_credential(credential.id, insert(:user))
    end
  end

  describe "#exchange_token/2" do
    test "it will exchange a token for a user" do
      user = insert(:user)

      insert(:federated_credential,
        issuer: "https://oidc.plural.sh",
        user: user,
        claims_like: %{"sub" => user.email}
      )

      signer = Joken.Signer.create("HS256", "secret")

      {:ok, token, _} =
        Console.TestToken.generate_and_sign(
          %{
            "iss" => "https://oidc.plural.sh",
            "sub" => user.email
          },
          signer
        )

      expect(Oidcc.Token, :validate_jwt, fn _, _, _ -> {:ok, %{"sub" => user.email}} end)

      {:ok, token} = Settings.exchange_token(token, user.email)

      assert is_binary(token)
    end

    test "it will fail if no federated credential is found" do
      user = insert(:user)

      insert(:federated_credential,
        issuer: "https://oidc.plural.sh",
        user: user,
        claims_like: %{"sub" => "ignore-me"}
      )

      signer = Joken.Signer.create("HS256", "secret")

      {:ok, token, _} =
        Console.TestToken.generate_and_sign(
          %{
            "iss" => "https://oidc.plural.sh",
            "sub" => user.email
          },
          signer
        )

      expect(Oidcc.Token, :validate_jwt, fn _, _, _ -> {:ok, %{"sub" => user.email}} end)

      {:error, "no federated credential" <> _} = Settings.exchange_token(token, user.email)
    end

    test "it does not fetch an issuer with no credential for the user" do
      user = insert(:user)

      insert(:federated_credential,
        issuer: "https://oidc.plural.sh",
        user: user,
        claims_like: %{"sub" => user.email}
      )

      signer = Joken.Signer.create("HS256", "secret")

      {:ok, token, _} =
        Console.TestToken.generate_and_sign(%{"iss" => "https://evil.example", "aud" => "plural"}, signer)

      reject(&Console.OIDC.ProviderConfiguration.fetch/2)

      {:error, "no federated credential" <> _} = Settings.exchange_token(token, user.email)
    end

    test "an unknown email looks like a credential miss and does not fetch the issuer" do
      signer = Joken.Signer.create("HS256", "secret")

      {:ok, token, _} =
        Console.TestToken.generate_and_sign(
          %{"iss" => "https://evil.example", "aud" => "plural"},
          signer
        )

      reject(&Console.OIDC.ProviderConfiguration.fetch/2)

      {:error, "no federated credential" <> _} =
        Settings.exchange_token(token, "missing@example.com")
    end

    test "it rejects a token minted for a different audience without fetching the issuer" do
      user = insert(:user)

      insert(:federated_credential,
        issuer: "https://oidc.plural.sh",
        user: user,
        aud: "https://console.plural.sh",
        claims_like: %{"sub" => user.email}
      )

      signer = Joken.Signer.create("HS256", "secret")

      {:ok, token, _} =
        Console.TestToken.generate_and_sign(
          %{"iss" => "https://oidc.plural.sh", "sub" => user.email, "aud" => ["vault"]},
          signer
        )

      reject(&Console.OIDC.ProviderConfiguration.fetch/2)
      reject(&Oidcc.Token.validate_jwt/3)

      {:error, "no federated credential" <> _} = Settings.exchange_token(token, user.email)
    end

    test "it exchanges a token when the credential audience matches" do
      user = insert(:user)
      issuer = "https://oidc.eks.us-east-1.amazonaws.com/id/EXAMPLE"
      audience = "https://console.plural.sh"

      insert(:federated_credential,
        issuer: issuer,
        user: user,
        aud: audience,
        claims_like: %{"sub" => user.email}
      )

      signer = Joken.Signer.create("HS256", "secret")

      {:ok, token, _} =
        Console.TestToken.generate_and_sign(
          %{"iss" => issuer, "sub" => user.email, "aud" => [audience]},
          signer
        )

      {:ok, conf} =
        Oidcc.ProviderConfiguration.decode_configuration(k8s_discovery(issuer), Settings.issuer_quirks())

      expect(Console.OIDC.ProviderConfiguration, :fetch, fn ^issuer, _ ->
        {:ok, {conf, JOSE.JWK.generate_key({:oct, 16})}}
      end)

      expect(Oidcc.Token, :validate_jwt, fn _, %{client_id: ^audience}, _ ->
        {:ok, %{"iss" => issuer, "sub" => user.email, "aud" => [audience]}}
      end)

      {:ok, token} = Settings.exchange_token(token, user.email)

      assert is_binary(token)
    end

    test "it still exchanges a token when the credential has no audience" do
      user = insert(:user)

      insert(:federated_credential,
        issuer: "https://oidc.plural.sh",
        user: user,
        claims_like: %{"sub" => user.email}
      )

      signer = Joken.Signer.create("HS256", "secret")

      {:ok, token, _} =
        Console.TestToken.generate_and_sign(
          %{"iss" => "https://oidc.plural.sh", "sub" => user.email, "aud" => "vault"},
          signer
        )

      issuer = "https://oidc.plural.sh"

      {:ok, conf} =
        Oidcc.ProviderConfiguration.decode_configuration(k8s_discovery(issuer), Settings.issuer_quirks())

      expect(Console.OIDC.ProviderConfiguration, :fetch, fn ^issuer, _ ->
        {:ok, {conf, JOSE.JWK.generate_key({:oct, 16})}}
      end)

      expect(Oidcc.Token, :validate_jwt, fn _, %{client_id: "vault"}, _ ->
        {:ok, %{"sub" => user.email, "aud" => "vault"}}
      end)

      {:ok, token} = Settings.exchange_token(token, user.email)

      assert is_binary(token)
    end

    test "it will exchange a kubernetes service account token" do
      user = insert(:user)
      issuer = "https://oidc.eks.us-east-1.amazonaws.com/id/EXAMPLE"
      sub = "system:serviceaccount:crossplane-system:provider-plural"

      insert(:federated_credential,
        issuer: issuer,
        user: user,
        claims_like: %{"sub" => "^#{sub}$", "aud" => "^plural$"}
      )

      signer = Joken.Signer.create("HS256", "secret")

      {:ok, token, _} =
        Console.TestToken.generate_and_sign(%{"iss" => issuer, "sub" => sub, "aud" => ["plural"]}, signer)

      {:ok, conf} =
        Oidcc.ProviderConfiguration.decode_configuration(k8s_discovery(issuer), Settings.issuer_quirks())

      expect(Console.OIDC.ProviderConfiguration, :fetch, fn ^issuer, _ ->
        {:ok, {conf, JOSE.JWK.generate_key({:oct, 16})}}
      end)

      expect(Oidcc.Token, :validate_jwt, fn _, %{client_id: "plural"}, _ ->
        {:ok, %{"iss" => issuer, "sub" => sub, "aud" => ["plural"]}}
      end)

      {:ok, token} = Settings.exchange_token(token, user.email)

      assert is_binary(token)
    end
  end

  describe "#issuer_quirks/0" do
    test "it lets kubernetes discovery documents, which omit scopes_supported, decode" do
      issuer = "https://kubernetes.default.svc.cluster.local"

      {:error, _} = Oidcc.ProviderConfiguration.decode_configuration(k8s_discovery(issuer), %{})

      {:ok, conf} =
        Oidcc.ProviderConfiguration.decode_configuration(k8s_discovery(issuer), Settings.issuer_quirks())

      assert conf.jwks_uri == "#{issuer}/openid/v1/jwks"
    end
  end

  # what the kubernetes apiserver serves at /.well-known/openid-configuration
  defp k8s_discovery(issuer) do
    %{
      "issuer" => issuer,
      "jwks_uri" => "#{issuer}/openid/v1/jwks",
      "response_types_supported" => ["id_token"],
      "subject_types_supported" => ["public"],
      "id_token_signing_alg_values_supported" => ["RS256"]
    }
  end

  defp model_fields(),
    do: Enum.map(Settings.available_models(), &Map.take(&1, [:provider, :model]))
end
