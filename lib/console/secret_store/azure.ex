defmodule Console.SecretStore.Azure do
  @moduledoc """
  Azure Key Vault secrets, whose value must be a json document.  `name` is either the secret's full url
  (`https://<vault>.vault.azure.net/secrets/<name>[/<version>]`) or a bare secret name with `SECRET_STORE_VAULT_URL`.

  There's no Azure sdk for elixir, so this reuses the console's AKS workload identity token exchange
  (`Console.Storage.Azure.Credentials`) scoped to Key Vault, and calls the Key Vault REST api directly.
  """
  @behaviour Console.SecretStore.Provider
  alias Console.Storage.Azure.Credentials

  @scope "https://vault.azure.net/.default"
  @api_version "7.4"

  @impl true
  def apps(), do: [:req]

  @impl true
  def fetch(name, opts) do
    with {:ok, vault, secret} <- locate(name, opts),
         {:ok, token, _} <- Credentials.exchange(@scope) do
      Req.new(base_url: vault, auth: {:bearer, token}, retry: :transient)
      |> Req.get(url: "/secrets/#{secret}", params: [{"api-version", @api_version}])
      |> case do
        {:ok, %Req.Response{status: 200, body: %{"value" => value}}} -> {:ok, value}
        {:ok, %Req.Response{status: status, body: body}} -> {:error, "key vault read failed with status #{status}: #{inspect(body)}"}
        {:error, err} -> {:error, "key vault read failed: #{inspect(err)}"}
      end
    end
  end

  @doc false
  def locate("https://" <> _ = url, _) do
    case URI.parse(url) do
      %URI{host: host, path: "/secrets/" <> rest} when is_binary(host) -> {:ok, "https://#{host}", String.trim(rest, "/")}
      _ -> {:error, "expected a key vault secret url like https://<vault>.vault.azure.net/secrets/<name>"}
    end
  end
  def locate(name, %{vault_url: url}) when is_binary(url) and url != "", do: {:ok, String.trim_trailing(url, "/"), name}
  def locate(_, _), do: {:error, "key vault url is not set, configure secretStore.vaultUrl or use a full secret url as the name"}
end
