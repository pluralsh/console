defmodule ConsoleWeb.JWKSControllerTest do
  use ConsoleWeb.ConnCase, async: false

  setup do
    Console.JWT.Keys.invalidate()
    on_exit(fn -> Console.JWT.Keys.invalidate() end)
  end

  describe "GET /v1/jwks" do
    test "serves the public keys to a user", %{conn: conn} do
      user = insert(:user)
      {:ok, _, _} = Console.Guardian.encode_and_sign(user)

      %{"keys" => [key]} = conn |> add_auth_headers(user) |> get("/v1/jwks") |> json_response(200)

      assert key["kty"] == "RSA" and key["alg"] == "RS256"
      for private <- ~w(d p q dp dq qi), do: refute Map.has_key?(key, private)
      assert key["kid"] == Console.JWT.Keys.jwks()["keys"] |> hd() |> Map.get("kid")
    end

    test "and to a cluster, on both hosts", %{conn: conn} do
      cluster = insert(:cluster)
      for path <- ["/v1/jwks", "/ext/v1/jwks"] do
        assert %{"keys" => [_ | _]} = conn |> put_req_header("authorization", "Token #{cluster.deploy_token}") |> get(path) |> json_response(200)
      end
    end

    test "but not to nobody", %{conn: conn} do
      assert conn |> get("/v1/jwks") |> response(401)
      assert conn |> get("/ext/v1/jwks") |> response(401)
      assert conn |> put_req_header("authorization", "Token deploy-nonsense") |> get("/v1/jwks") |> response(401)
    end
  end
end
