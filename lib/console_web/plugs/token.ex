defmodule ConsoleWeb.Plugs.Token do
  import Plug.Conn
  alias Console.Deployments.Clusters
  alias Console.Federation
  alias Console.Federation.Workload
  alias Console.Services.Users
  alias Console.Schema.{Cluster, User}

  @token_key :deploy_token
  @auth_key :cluster_auth

  def init(opts), do: opts

  def call(conn, opts) do
    with {:ok, type, token} <- get_token(conn),
         %Plug.Conn{} = conn <- fetch_resource(type, token, {conn, opts}) do
      conn
    else
      _ -> conn
    end
  end

  # once a cluster has federated its deploy token is narrowed, see `Console.Federation.narrow/1`
  def fetch_resource(:deploy, token, {conn, _opts}) do
    with %Cluster{} = cluster <- Clusters.get_by_deploy_token(token) do
      cluster = Federation.narrow(cluster)
      conn
      |> Absinthe.Plug.put_options(context: %{cluster: cluster})
      |> put_private(@token_key, cluster)
      |> put_private(@auth_key, :deploy)
    end
  end

  # the token lookup is cached for longer than a user's roles may go stale, so the user itself is as fresh as a jwt
  # login's (`Console.Guardian.fetch_user/1`), with only the token and its scopes taken from the lookup
  def fetch_resource(:user, token, {conn, opts}) do
    key = Guardian.Plug.Pipeline.fetch_key(conn, opts)
    with %User{token: token, scopes: scopes} = user <- Users.get_by_token(token),
         %User{} = fresh <- Console.Guardian.fetch_user(user.id) do
      broadcast(user, token)
      conn
      |> Guardian.Plug.put_current_token(token.token, key: key)
      |> Guardian.Plug.put_current_resource(%{fresh | token: token, scopes: scopes})
      |> Guardian.Plug.put_current_claims(%{"sub" => "user:#{user.id}"}, key: key)
    end
  end

  def fetch_resource(:bootstrap, token, {conn, opts}) do
    key = Guardian.Plug.Pipeline.fetch_key(conn, opts)
    with %User{bootstrap: bootstrap} = user <- Users.get_by_bootstrap_token(token) do
      conn
      |> Guardian.Plug.put_current_token(bootstrap.token, key: key)
      |> Guardian.Plug.put_current_resource(user)
    end
  end

  def fetch_resource(:bearer, token, {conn, opts}) do
    case Workload.workload_token?(token) do
      true -> fetch_workload(token, conn)
      false -> fetch_bearer(token, conn, opts)
    end
  end

  # a scoped workload authenticates as its cluster
  defp fetch_workload(token, conn) do
    with {:ok, %Cluster{} = cluster} <- Workload.principal(token) do
      conn
      |> Absinthe.Plug.put_options(context: %{cluster: cluster})
      |> put_private(@token_key, cluster)
      |> put_private(@auth_key, :workload)
    end
  end

  defp fetch_bearer(token, conn, opts) do
    key = Guardian.Plug.Pipeline.fetch_key(conn, opts)
    with {:ok, claims} <- Console.Guardian.decode_and_verify(token) do
      conn
      |> Guardian.Plug.put_current_token(token, key: key)
      |> Guardian.Plug.put_current_claims(claims, key: key)
    end
  end

  def broadcast(%User{service_account: true}, _), do: :ok
  def broadcast(%User{email: "console@plural.sh"}, _), do: :ok
  def broadcast(_, token) do
    Console.PubSub.Broadcaster.notify(%Console.PubSub.AccessTokenUsage{
      item: token,
      context: Console.Services.Audits.context()
    })
  end

  def get_cluster(%Plug.Conn{private: %{} = private}), do: Map.get(private, @token_key)
  def get_cluster(_), do: nil

  @doc "How the cluster of this request authenticated, `:deploy` for its deploy token or `:workload` for a workload token"
  def cluster_auth(%Plug.Conn{private: %{} = private}), do: Map.get(private, @auth_key)
  def cluster_auth(_), do: nil

  @doc "Replaces the request's cluster, eg once scopes have been applied for the route"
  def put_cluster(conn, %Cluster{} = cluster) do
    conn
    |> Absinthe.Plug.put_options(context: %{cluster: cluster})
    |> put_private(@token_key, cluster)
  end

  @spec fetch_cluster(Plug.Conn.t) :: {:ok, Cluster.t} | {:error, :forbidden}
  def fetch_cluster(conn) do
    case get_cluster(conn) do
      %Cluster{} = cluster -> {:ok, cluster}
      _ -> {:error, :forbidden}
    end
  end

  def get_token(conn) do
    case get_req_header(conn, "authorization") do
      ["Token deploy-" <> _ = token | _] -> match_and_extract(~r/^Token\:?\s+(.*)$/, String.trim(token), :deploy)
      ["Token console-" <> _ = token | _] -> match_and_extract(~r/^Token\:?\s+(.*)$/, String.trim(token), :user)
      ["Token plrl-edge-" <> _ = token | _] -> match_and_extract(~r/^Token\:?\s+(.*)$/, String.trim(token), :bootstrap)
      ["Token " <> _ = token | _] -> match_and_extract(~r/^Token\:?\s+(.*)$/, String.trim(token), :bearer)
      _ -> {:error, :unauthorized}
    end
  end

  def get_bearer_token(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> _ = token | _] -> match_and_extract(~r/^Bearer\:?\s+(.*)$/, String.trim(token), :bearer)
      _ -> {:error, :unauthorized}
    end
  end

  def match_and_extract(regex, token, type) do
    case Regex.run(regex, token) do
      [_, match] -> {:ok, type, String.trim(match)}
      _ -> :error
    end
  end
end
