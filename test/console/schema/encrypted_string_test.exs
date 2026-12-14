defmodule Console.Schema.EncryptedStringTest do
  use Console.DataCase, async: false
  alias Console.Schema.{EncryptedString, DeploymentSettings, Service, ServiceContext, WorkbenchTool, HelmRepository}
  alias Console.Schema.EncryptedString.Backfill

  defp raw(table, col, id) do
    %{rows: [[raw]]} = Ecto.Adapters.SQL.query!(Console.Repo, "select #{col}::text from #{table} where id = $1", [Ecto.UUID.dump!(id)])
    raw
  end

  # the stored value under an embed key, via jsonb so it's exactly what's at rest
  defp stored(table, col, id, path) do
    %{rows: [[val]]} = Ecto.Adapters.SQL.query!(Console.Repo, "select #{col} #> $2 from #{table} where id = $1", [Ecto.UUID.dump!(id), path])
    val
  end

  describe "schema configuration" do
    test "no schema field uses the non-embed-safe piazza type" do
      {:ok, mods} = :application.get_key(:console, :modules)
      raw_type = Piazza.Ecto.EncryptedString

      # mid-migration to new encrypted fields (see Service.Helm and ServiceContext.Secret), read only legacy storage
      legacy = [{Service.Helm, :values}, {Service.Helm.HelmValue, :value}, {ServiceContext.Secret, :value}]

      offenders =
        for m <- mods, Code.ensure_loaded?(m), function_exported?(m, :__schema__, 1),
            f <- m.__schema__(:fields),
            m.__schema__(:type, f) == raw_type,
            {m, f} not in legacy,
            do: {m, f}

      assert offenders == [],
             "use Console.Schema.EncryptedString, Piazza.Ecto.EncryptedString is stored in plaintext inside embeds: #{inspect(offenders)}"
    end

    test "the backfill discovers embedded secrets across schemas" do
      targets = Map.new(Backfill.targets(Backfill.schemas()), fn {s, cols} -> {s, Enum.map(cols, &elem(&1, 0))} end)

      assert :logging in targets[DeploymentSettings]
      assert :siem in targets[DeploymentSettings]
      assert targets[Service] == [:helm]
      assert Enum.sort(targets[WorkbenchTool]) == [:configuration, :oauth]
      assert targets[HelmRepository] == [:auth]
    end
  end

  describe "adaptive reads" do
    test "plaintext and encrypted values both load" do
      {:ok, enc} = EncryptedString.dump("secret")
      assert EncryptedString.encrypted?(enc)
      assert {:ok, "secret"} = EncryptedString.load(enc)
      assert {:ok, "plain"} = EncryptedString.load("plain")
    end
  end

  describe "writes" do
    test "embedded secrets are encrypted on write" do
      settings = insert(:deployment_settings)

      {:ok, _} =
        settings
        |> DeploymentSettings.changeset(%{logging: %{enabled: true, driver: :loki, loki: %{host: "http://l", password: "lokipw"}}})
        |> Console.Repo.update()

      refute raw("deployment_settings", "logging", settings.id) =~ "lokipw"
      assert Console.Repo.get!(DeploymentSettings, settings.id).logging.loki.password == "lokipw"
    end
  end

  describe "Backfill" do
    test "it encrypts plaintext embedded secrets, leaves values intact and is idempotent" do
      settings = insert(:deployment_settings)

      plain =
        %{
          id: Ecto.UUID.generate(),
          enabled: true,
          driver: "loki",
          loki: %{id: Ecto.UUID.generate(), host: "http://l", password: "lokipw"}
        }

      Ecto.Adapters.SQL.query!(Console.Repo, "update deployment_settings set logging = $1 where id = $2", [plain, Ecto.UUID.dump!(settings.id)])

      assert raw("deployment_settings", "logging", settings.id) =~ "lokipw"
      # plaintext still reads fine
      assert Console.Repo.get!(DeploymentSettings, settings.id).logging.loki.password == "lokipw"

      result = Backfill.run(schemas: [DeploymentSettings])
      assert result[DeploymentSettings] == 1

      refute raw("deployment_settings", "logging", settings.id) =~ "lokipw"
      assert Console.Repo.get!(DeploymentSettings, settings.id).logging.loki.password == "lokipw"

      assert Backfill.run(schemas: [DeploymentSettings])[DeploymentSettings] == 0
    end
  end
  describe "Backfill across shapes" do
    defp set_raw(table, col, id, value),
      do: Ecto.Adapters.SQL.query!(Console.Repo, "update #{table} set #{col} = $1 where id = $2", [value, Ecto.UUID.dump!(id)])

    defp plain_secrets(vals),
      do: Enum.map(vals, fn {name, v} -> %{id: Ecto.UUID.generate(), name: name, value: v} end)

    test "embeds_many, across multiple batches, skipping encrypted rows and nil embeds" do
      stale = for _ <- 1..5, do: insert(:service_context)
      untouched = insert(:service_context)
      nil_embed = insert(:service_context)

      Enum.each(stale, fn ctx -> set_raw("service_contexts", "secrets", ctx.id, plain_secrets([{"a", "pw-#{ctx.name}"}, {"b", "other"}])) end)
      {:ok, _} = untouched |> ServiceContext.changeset(%{secrets: [%{name: "x", value: "already"}]}) |> Console.Repo.update()
      before = raw("service_contexts", "secrets", untouched.id)

      result = Backfill.run(schemas: [ServiceContext], batch_size: 2)
      assert result[ServiceContext] == 5

      Enum.each(stale, fn ctx ->
        assert [%{"encrypted_value" => enc, "value" => legacy}, _] = stored("service_contexts", "secrets", ctx.id, [])
        assert EncryptedString.encrypted?(enc) and enc != "pw-#{ctx.name}"
        assert legacy == "pw-#{ctx.name}"
        # the effective value is unchanged, but now lives in the new field
        assert [first, second] = Console.Repo.get!(ServiceContext, ctx.id).secrets
        assert ServiceContext.Secret.value(first) == "pw-#{ctx.name}"
        assert ServiceContext.Secret.value(second) == "other"
        assert first.value == "pw-#{ctx.name}" and first.encrypted_value == "pw-#{ctx.name}"
      end)

      # rows that were already encrypted, or have no embed, were never rewritten
      assert raw("service_contexts", "secrets", untouched.id) == before
      assert Console.Repo.get!(ServiceContext, nil_embed.id).secrets == []
    end

    test "service helm values move to the new encrypted field without changing the effective value" do
      svc = insert(:service)
      set_raw("services", "helm", svc.id, %{id: Ecto.UUID.generate(), chart: "c", values: "top-secret-values", set: plain_secrets([{"k", "set-val"}])})

      before = Console.Repo.get!(Service, svc.id).helm
      assert Service.Helm.values(before) == "top-secret-values"
      assert before.values == "top-secret-values" and before.encrypted_values == nil

      assert Backfill.run(schemas: [Service])[Service] == 1

      # copied into the new field, encrypted at rest, while the legacy field is left for older nodes
      enc = stored("services", "helm", svc.id, ["encrypted_values"])
      assert EncryptedString.encrypted?(enc) and enc != "top-secret-values"
      assert stored("services", "helm", svc.id, ["values"]) == "top-secret-values"

      helm = Console.Repo.get!(Service, svc.id).helm
      assert Service.Helm.values(helm) == Service.Helm.values(before)
      assert helm.encrypted_values == "top-secret-values" and helm.values == "top-secret-values"
      # set values are intentionally untouched for now
      assert [%{name: "k", value: "set-val"}] = helm.set
      assert raw("services", "helm", svc.id) =~ "set-val"

      assert Backfill.run(schemas: [Service])[Service] == 0
    end

    test "revisions and service templates are covered by the same helm migration" do
      targets = Map.new(Backfill.targets(Backfill.schemas()), fn {s, cols} -> {s, Enum.map(cols, &elem(&1, 0))} end)
      assert :helm in targets[Console.Schema.Revision]
      assert :helm in targets[Console.Schema.ServiceTemplate]
    end

    test "a row already re-written through the schema is left alone" do
      ctx = insert(:service_context)
      set_raw("service_contexts", "secrets", ctx.id, plain_secrets([{"a", "old"}]))
      # the row is already encrypted by someone else by the time the backfill gets to it, so it must be left alone
      {:ok, _} = ctx |> Console.Repo.reload!() |> ServiceContext.changeset(%{secrets: [%{name: "a", value: "edited"}]}) |> Console.Repo.update()
      after_edit = raw("service_contexts", "secrets", ctx.id)

      assert Backfill.run(schemas: [ServiceContext])[ServiceContext] == 0
      assert raw("service_contexts", "secrets", ctx.id) == after_edit
      assert [secret] = Console.Repo.get!(ServiceContext, ctx.id).secrets
      assert ServiceContext.Secret.value(secret) == "edited"
    end

    test "workbench tools: every secret in oauth and configuration is encrypted with a single write per row" do
      tool = insert(:workbench_tool)
      other = insert(:workbench_tool)

      set_raw("workbench_tools", "oauth", tool.id, %{id: Ecto.UUID.generate(), client_id: "cid", client_secret: "oauth-secret"})
      set_raw("workbench_tools", "configuration", tool.id, %{
        id: Ecto.UUID.generate(),
        github: %{id: Ecto.UUID.generate(), access_token: "gh-token", private_key: "gh-key"},
        splunk: %{id: Ecto.UUID.generate(), token: "splunk-token", password: "splunk-pw"},
        prometheus: %{id: Ecto.UUID.generate(), password: "prom-pw"},
        docker: %{id: Ecto.UUID.generate(), url: "x", auth: %{id: Ecto.UUID.generate(), basic: %{id: Ecto.UUID.generate(), username: "u", password: "docker-pw"}}}
      })

      test = self()
      handler = "backfill-writes-#{System.unique_integer()}"
      :telemetry.attach(handler, [:console, :repo, :query], fn _, _, meta, _ ->
        if String.starts_with?(meta.query, ~s(UPDATE "workbench_tools")), do: send(test, :tool_update)
      end, nil)

      on_exit(fn -> :telemetry.detach(handler) end)

      assert Backfill.run(schemas: [WorkbenchTool])[WorkbenchTool] == 1

      # two stale columns on the same row are one UPDATE, and the untouched row isn't written
      assert_received :tool_update
      refute_received :tool_update

      for secret <- ~w(oauth-secret gh-token gh-key splunk-token splunk-pw prom-pw docker-pw) do
        refute raw("workbench_tools", "oauth", tool.id) =~ secret
        refute raw("workbench_tools", "configuration", tool.id) =~ secret
      end

      tool = Console.Repo.get!(WorkbenchTool, tool.id)
      assert tool.oauth.client_secret == "oauth-secret"
      assert tool.configuration.github.access_token == "gh-token"
      assert tool.configuration.github.private_key == "gh-key"
      assert tool.configuration.splunk.token == "splunk-token"
      assert tool.configuration.splunk.password == "splunk-pw"
      assert tool.configuration.prometheus.password == "prom-pw"
      assert tool.configuration.docker.auth.basic.password == "docker-pw"
      assert Console.Repo.get!(WorkbenchTool, other.id).configuration == nil

      assert Backfill.run(schemas: [WorkbenchTool])[WorkbenchTool] == 0
    end

    test "helm repositories: basic, bearer and aws credentials are encrypted" do
      repo = insert(:helm_repository)

      set_raw("helm_repositories", "auth", repo.id, %{
        id: Ecto.UUID.generate(),
        basic: %{id: Ecto.UUID.generate(), username: "u", password: "helm-pw"},
        bearer: %{id: Ecto.UUID.generate(), token: "helm-token"},
        aws: %{id: Ecto.UUID.generate(), access_key: "ak", secret_access_key: "aws-secret"}
      })

      assert Backfill.run(schemas: [HelmRepository])[HelmRepository] == 1

      raw = raw("helm_repositories", "auth", repo.id)
      for secret <- ~w(helm-pw helm-token aws-secret), do: refute(raw =~ secret)
      assert raw =~ "\"u\"" and raw =~ "\"ak\"", "non secret fields are preserved"

      auth = Console.Repo.get!(HelmRepository, repo.id).auth
      assert auth.basic.password == "helm-pw"
      assert auth.bearer.token == "helm-token"
      assert auth.aws.secret_access_key == "aws-secret"
    end
  end

  describe "Service.Helm values" do
    alias Console.Schema.Service.Helm

    defp cs(model, attrs), do: Helm.changeset(model, attrs)

    test "new values are dual written to the encrypted and legacy fields" do
      cs = cs(%Helm{values: "old"}, %{values: "new"})
      assert Ecto.Changeset.get_field(cs, :encrypted_values) == "new"
      assert Ecto.Changeset.get_field(cs, :values) == "new"
      assert Helm.values(Ecto.Changeset.apply_changes(cs)) == "new"
    end

    test "unchanged values never produce a change, in either storage" do
      assert cs(%Helm{values: "same"}, %{values: "same"}).changes == %{}
      assert cs(%Helm{encrypted_values: "same"}, %{values: "same"}).changes == %{}
      assert cs(%Helm{encrypted_values: "same"}, %{"values" => "same"}).changes == %{}
    end

    test "values can be cleared, including on a migrated row" do
      cleared = cs(%Helm{values: "x", encrypted_values: "x"}, %{values: nil})
      assert Ecto.Changeset.get_field(cleared, :encrypted_values) == nil
      assert Ecto.Changeset.get_field(cleared, :values) == nil
      assert Helm.values(Ecto.Changeset.apply_changes(cs(%Helm{values: "x"}, %{values: nil}))) == nil
    end

    test "attrs copied from another record: new values beat a merged in encrypted_values" do
      attrs = %{values: "from-user", encrypted_values: "from-base"}
      assert Helm.values(Ecto.Changeset.apply_changes(cs(%Helm{}, attrs))) == "from-user"
      # and with no values given, the copied encrypted_values stands in
      assert Helm.values(Ecto.Changeset.apply_changes(cs(%Helm{}, %{values: nil, encrypted_values: "from-base"}))) == "from-base"
    end

    test "string keyed attrs stay string keyed" do
      cs = cs(%Helm{}, %{"values" => "x", "chart" => "c", "version" => "1"})
      assert cs.valid?
      assert Helm.values(Ecto.Changeset.apply_changes(cs)) == "x"
    end

    test "values persist to the new key encrypted, and to the legacy one for older nodes" do
      svc = insert(:service)
      {:ok, _} = svc |> Service.changeset(%{helm: %{values: "persisted-secret", chart: "c", version: "1"}}) |> Console.Repo.update()

      enc = stored("services", "helm", svc.id, ["encrypted_values"])
      assert EncryptedString.encrypted?(enc) and enc != "persisted-secret"
      assert stored("services", "helm", svc.id, ["values"]) == "persisted-secret"

      helm = Console.Repo.get!(Service, svc.id).helm
      assert helm.values == "persisted-secret"
      assert Helm.values(helm) == "persisted-secret"
    end
  end

  describe "ServiceContext secrets" do
    alias Console.Schema.ServiceContext.Secret

    test "values are written to the new field encrypted, and to the legacy one for older nodes" do
      ctx = insert(:service_context)
      {:ok, _} = ctx |> ServiceContext.changeset(%{secrets: [%{name: "tok", value: "ctx-secret"}]}) |> Console.Repo.update()

      assert [%{"encrypted_value" => enc, "value" => "ctx-secret"}] = stored("service_contexts", "secrets", ctx.id, [])
      assert EncryptedString.encrypted?(enc) and enc != "ctx-secret"

      assert [secret] = Console.Repo.get!(ServiceContext, ctx.id).secrets
      assert secret.value == "ctx-secret"
      assert Secret.value(secret) == "ctx-secret"
    end

    test "a secret needs a name and a value" do
      refute ServiceContext.changeset(%ServiceContext{}, %{name: "c", secrets: [%{name: "a"}]}).valid?
      refute ServiceContext.changeset(%ServiceContext{}, %{name: "c", secrets: [%{value: "v"}]}).valid?
      assert ServiceContext.changeset(%ServiceContext{}, %{name: "c", secrets: [%{name: "a", value: "v"}]}).valid?
    end

    test "legacy rows keep reading, and the graphql object resolves the effective value" do
      ctx = insert(:service_context)
      set_raw("service_contexts", "secrets", ctx.id, plain_secrets([{"a", "legacy"}]))

      loaded = Console.Repo.get!(ServiceContext, ctx.id)
      assert [%{value: "legacy"} = secret] = loaded.secrets
      assert Secret.value(secret) == "legacy"
    end
  end
end
