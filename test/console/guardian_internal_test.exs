defmodule Console.GuardianInternalTest do
  use Console.DataCase, async: true

  defp claims(token), do: Console.Guardian.peek(token).claims

  test "only what is minted as internal carries the claim, whatever claims a caller passes" do
    user = insert(:user)

    {:ok, internal, _} = Console.Guardian.encode_and_sign(user, %{}, internal: true)
    assert Console.Guardian.internal?(claims(internal))

    {:ok, plain, _} = Console.Guardian.encode_and_sign(user)
    refute Map.has_key?(claims(plain), Console.Guardian.internal_claim())

    # a caller's claims can't ask for it, nor can options other than the one
    for opts <- [[], [internal: "true"], [internal: false]] do
      {:ok, forged, _} = Console.Guardian.encode_and_sign(user, %{"plrl.internal" => true}, opts)
      refute Console.Guardian.internal?(claims(forged)), inspect(opts)
    end
  end

  test "the console's own path to a cluster is internal" do
    insert(:user, email: "console@plural.sh")
    cluster = insert(:cluster)

    %Kazan.Server{auth: %{token: "plrl:" <> rest}} = Console.Deployments.Clusters.control_plane(cluster)
    [_, token] = String.split(rest, ":", parts: 2)

    assert Console.Guardian.internal?(claims(token))
    assert claims(token)["user.email"] == "console@plural.sh"
  end

  test "a federated credential exchanged for the console's user isn't" do
    bot = insert(:user, email: "console@plural.sh")
    {:ok, token, _} = Console.Guardian.encode_and_sign(bot, %{"scopes" => []}, ttl: {1, :hour})
    refute Console.Guardian.internal?(claims(token))
  end
end
