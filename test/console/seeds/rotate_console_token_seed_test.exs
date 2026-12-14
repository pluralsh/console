defmodule Console.Seeds.RotateConsoleTokenSeedTest do
  use Console.DataCase, async: false
  use Mimic
  alias Console.Schema.AccessToken

  @seed "priv/repo/seeds/13_rotate_console_token.exs"

  # the seed's own result, which Botanist wraps and records
  defp run_seed() do
    {result, _} = Code.eval_file(@seed)
    result
  end

  test "the seed rotates the controller's token on cloud, once" do
    bot = insert(:user, email: "console@plural.sh", bot_name: "console", roles: %{admin: true})
    cluster = insert(:cluster, self: true)
    svc = insert(:service,
      name: "console-controller",
      cluster: cluster,
      repository: insert(:git_repository, url: "https://github.com/pluralsh/console.git"),
      helm: %{chart: "controller", values: Jason.encode!(%{tokenSecretRef: %{create: true, token: "old"}})}
    )
    insert_list(2, :access_token, user: bot)
    stub(Console, :conf, fn
      :cloud -> true
      key -> Application.get_env(:console, key, nil)
    end)

    assert {:ok, {:ok, %{tokens_deleted: 2}}} = run_seed()

    [fresh] = Console.Repo.all(AccessToken.for_user(bot.id))
    assert %{"tokenSecretRef" => %{"token" => token}} = Jason.decode!(Console.Schema.Service.Helm.values(refetch(svc).helm))
    assert Console.Schema.TokenHash.hash(token) == fresh.token

    # recorded, so it doesn't run again
    assert {:repeat, _} = run_seed()
    assert [^fresh] = Console.Repo.all(AccessToken.for_user(bot.id))
  end

  test "the seed leaves a non-cloud console alone" do
    bot = insert(:user, email: "console@plural.sh", bot_name: "console", roles: %{admin: true})
    old = insert(:access_token, user: bot)
    stub(Console, :conf, fn
      :cloud -> false
      key -> Application.get_env(:console, key, nil)
    end)

    assert {:ok, {:ok, %{}}} = run_seed()

    assert Console.Repo.all(AccessToken.for_user(bot.id)) |> Enum.map(& &1.id) == [old.id]
  end

  @tag :capture_log
  test "the seed stays unrecorded while the console-controller service isn't there yet" do
    bot = insert(:user, email: "console@plural.sh", bot_name: "console", roles: %{admin: true})
    insert(:cluster, self: true)
    old = insert(:access_token, user: bot)
    stub(Console, :conf, fn
      :cloud -> true
      key -> Application.get_env(:console, key, nil)
    end)

    assert {:error, msg} = run_seed()
    assert msg =~ "console-controller"

    assert Console.Repo.all(AccessToken.for_user(bot.id)) |> Enum.map(& &1.id) == [old.id]
    assert {:error, _} = run_seed()
  end
end
