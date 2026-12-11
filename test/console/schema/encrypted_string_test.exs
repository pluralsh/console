defmodule Console.Schema.EncryptedStringTest do
  use Console.DataCase, async: false
  alias Console.Schema.{EncryptedString, DeploymentSettings, Service, ServiceContext}
  alias Console.Schema.EncryptedString.Backfill

  defp raw(table, col, id) do
    %{rows: [[raw]]} = Ecto.Adapters.SQL.query!(Console.Repo, "select #{col}::text from #{table} where id = $1", [Ecto.UUID.dump!(id)])
    raw
  end

  describe "schema configuration" do
    test "no schema field uses the non-embed-safe piazza type" do
      {:ok, mods} = :application.get_key(:console, :modules)
      raw_type = Piazza.Ecto.EncryptedString

      offenders =
        for m <- mods, Code.ensure_loaded?(m), function_exported?(m, :__schema__, 1),
            f <- m.__schema__(:fields),
            m.__schema__(:type, f) == raw_type,
            do: {m, f}

      assert offenders == [],
             "use Console.Schema.EncryptedString, Piazza.Ecto.EncryptedString is stored in plaintext inside embeds: #{inspect(offenders)}"
    end

    test "the backfill discovers embedded secrets across schemas" do
      targets = Backfill.targets(Backfill.schemas()) |> Enum.map(fn {s, c, _} -> {s, c} end)

      assert {DeploymentSettings, :logging} in targets
      assert {DeploymentSettings, :siem} in targets
      assert {Service, :helm} in targets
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
      assert result[{DeploymentSettings, :logging}] == 1

      refute raw("deployment_settings", "logging", settings.id) =~ "lokipw"
      assert Console.Repo.get!(DeploymentSettings, settings.id).logging.loki.password == "lokipw"

      assert Backfill.run(schemas: [DeploymentSettings])[{DeploymentSettings, :logging}] == 0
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
      refute before =~ "already"

      result = Backfill.run(schemas: [ServiceContext], batch_size: 2)
      assert result[{ServiceContext, :secrets}] == 5

      Enum.each(stale, fn ctx ->
        refute raw("service_contexts", "secrets", ctx.id) =~ "pw-#{ctx.name}"
        assert [%{value: v1}, %{value: "other"}] = Console.Repo.get!(ServiceContext, ctx.id).secrets
        assert v1 == "pw-#{ctx.name}"
      end)

      # rows that were already encrypted, or have no embed, were never rewritten
      assert raw("service_contexts", "secrets", untouched.id) == before
      assert Console.Repo.get!(ServiceContext, nil_embed.id).secrets == []
    end

    test "nested embeds (embeds_many inside an embeds_one) are found and encrypted" do
      svc = insert(:service)
      set_raw("services", "helm", svc.id, %{id: Ecto.UUID.generate(), chart: "c", values: "top-secret-values", set: plain_secrets([{"k", "set-secret"}])})

      assert Backfill.run(schemas: [Service])[{Service, :helm}] >= 1

      raw = raw("services", "helm", svc.id)
      refute raw =~ "top-secret-values"
      refute raw =~ "set-secret"
      helm = Console.Repo.get!(Service, svc.id).helm
      assert helm.values == "top-secret-values"
      assert [%{name: "k", value: "set-secret"}] = helm.set
    end

    test "a row already re-written through the schema is left alone" do
      ctx = insert(:service_context)
      set_raw("service_contexts", "secrets", ctx.id, plain_secrets([{"a", "old"}]))
      [target] = Backfill.targets([ServiceContext])

      # the row is already encrypted by someone else by the time the backfill gets to it, so it must be left alone
      {:ok, _} = ctx |> Console.Repo.reload!() |> ServiceContext.changeset(%{secrets: [%{name: "a", value: "edited"}]}) |> Console.Repo.update()
      after_edit = raw("service_contexts", "secrets", ctx.id)

      assert {ServiceContext, :secrets, _} = target
      assert Backfill.run(schemas: [ServiceContext])[{ServiceContext, :secrets}] == 0
      assert raw("service_contexts", "secrets", ctx.id) == after_edit
      assert [%{value: "edited"}] = Console.Repo.get!(ServiceContext, ctx.id).secrets
    end
  end
end
