defmodule Console.SecretStore.Vault do
  @moduledoc """
  HashiCorp Vault KV v2 secrets via `libvault`.  `name` is the secret's path including its mount, eg `secret/console`
  (libvault inserts the `data/` segment).

  Auth is Vault's kubernetes auth method: the pod's service account token is exchanged for a Vault token with
  `SECRET_STORE_ROLE`, at the mount in `SECRET_STORE_AUTH_PATH` (default `kubernetes`).  A pre-issued `VAULT_TOKEN`
  is honored instead if set.  The address defaults to `VAULT_ADDR`.
  """
  @behaviour Console.SecretStore.Provider
  alias Console.SecretStore.Provider

  @sa_token "/var/run/secrets/kubernetes.io/serviceaccount/token"

  @impl true
  def apps(), do: [:tesla, :mint]

  @impl true
  def fetch(name, opts) do
    with {:ok, vault} <- client(opts),
         {:ok, vault} <- authenticate(vault, opts) do
      Vault.read(vault, name)
      |> secret()
    end
  end

  # the kv v2 engine unwraps the response to the secret's key/value map, an empty body (eg a deleted version) is `%{}`
  defp secret({:ok, %{} = data}) when map_size(data) > 0, do: {:ok, data}
  defp secret({:ok, _}), do: {:error, "vault secret is empty"}
  defp secret({:error, err}), do: {:error, "vault read failed: #{inspect(err)}"}

  defp client(opts) do
    with {:ok, host} <- address(opts) do
      {:ok, Vault.new(
        host: host,
        engine: Vault.Engine.KVV2,
        auth: Vault.Auth.Kubernetes,
        auth_path: opts[:auth_path] || "kubernetes",
        http: Vault.HTTP.Tesla,
        json: Jason,
        http_options: [adapter: Provider.tesla_adapter(), middleware: middleware(opts)]
      )}
    end
  end

  defp authenticate(vault, opts) do
    case System.get_env("VAULT_TOKEN") do
      token when is_binary(token) and token != "" -> {:ok, %{vault | token: token}}
      _ -> login(vault, opts)
    end
  end

  defp login(vault, %{role: role}) when is_binary(role) and role != "" do
    with {:ok, jwt} <- Provider.read_file(System.get_env("VAULT_JWT_FILE", @sa_token)) do
      case Vault.auth(vault, %{role: role, jwt: jwt}) do
        {:ok, vault} -> {:ok, vault}
        {:error, err} -> {:error, "vault kubernetes login failed: #{inspect(err)}"}
      end
    end
  end
  defp login(_, _), do: {:error, "vault role is not set, configure secretStore.role"}

  defp address(%{address: addr}) when is_binary(addr) and addr != "", do: {:ok, String.trim_trailing(addr, "/")}
  defp address(_) do
    case System.get_env("VAULT_ADDR") do
      addr when is_binary(addr) and addr != "" -> {:ok, String.trim_trailing(addr, "/")}
      _ -> {:error, "vault address is not set, configure secretStore.address or VAULT_ADDR"}
    end
  end

  defp middleware(%{namespace: ns}) when is_binary(ns) and ns != "",
    do: [{Tesla.Middleware.FollowRedirects, []}, {Tesla.Middleware.Headers, [{"x-vault-namespace", ns}]}]
  defp middleware(_), do: [{Tesla.Middleware.FollowRedirects, []}]
end
