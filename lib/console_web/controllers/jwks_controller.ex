defmodule ConsoleWeb.JWKSController do
  @moduledoc """
  The JWKS of the keys console signs its jwts with (`Console.JWT.Keys`), at `/v1/jwks` and `/ext/v1/jwks`.  Public keys
  aren't secret, but who is verifying console's tokens is nobody's business, so for now it takes a credential console
  would accept, a user's token, a cluster's or a workload's.  KAS reads it over gRPC instead.
  """
  use ConsoleWeb, :controller
  alias Console.Schema.{Cluster, User}
  alias ConsoleWeb.Plugs.Token

  def index(conn, _) do
    case authenticated?(conn) do
      true ->
        conn
        |> put_resp_header("cache-control", "private, max-age=300")
        |> json(Console.JWT.Keys.jwks())
      false -> send_resp(conn, 401, "unauthenticated")
    end
  end

  defp authenticated?(conn) do
    match?(%Cluster{}, Token.get_cluster(conn)) or match?(%User{}, Console.Guardian.Plug.current_resource(conn))
  end
end
