defmodule Console.Schema.EncryptedStringTest do
  use Console.DataCase, async: false
  alias Console.Schema.{EncryptedString, DeploymentSettings, Service}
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
end
