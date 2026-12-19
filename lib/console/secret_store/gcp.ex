defmodule Console.SecretStore.GCP do
  @moduledoc """
  GCP Secret Manager via `google_api_secret_manager` and Goth.  `name` is `projects/<project>/secrets/<secret>`
  (optionally `/versions/<version>`) or a bare secret name with `SECRET_STORE_PROJECT`.  The latest version is read
  by default.

  Credentials are GKE workload identity through the metadata server, or, when `GOOGLE_APPLICATION_CREDENTIALS`
  points at an `external_account` config, workload identity federation through Goth's sts exchange.
  """
  @behaviour Console.SecretStore.Provider
  alias Console.SecretStore.Provider
  alias GoogleApi.SecretManager.V1.Api.Projects
  alias GoogleApi.SecretManager.V1.Model.{AccessSecretVersionResponse, SecretPayload}

  @impl true
  def apps(), do: [:goth, :req]

  @impl true
  def fetch(name, opts) do
    with {:ok, resource} <- resource(name, opts),
         {:ok, source} <- source(),
         {:ok, %Goth.Token{token: token}} <- Goth.Token.fetch(source: source, http_client: {&http/1, []}),
         {:ok, %AccessSecretVersionResponse{payload: %SecretPayload{data: data}}} <-
           Projects.secretmanager_projects_secrets_versions_access(connection(token), resource) do
      decode64(data)
    else
      {:error, %Tesla.Env{status: status, body: body}} -> {:error, "secret manager access failed with status #{status}: #{body}"}
      {:error, %{__exception__: true} = err} -> {:error, Exception.message(err)}
      {:error, err} -> {:error, err}
    end
  end

  @doc false
  def resource("projects/" <> _ = name, _), do: {:ok, version(name)}
  def resource(name, %{project: p}) when is_binary(p) and p != "", do: {:ok, version("projects/#{p}/secrets/#{name}")}
  def resource(_, _), do: {:error, "gcp project is not set, configure secretStore.project or use a full projects/<p>/secrets/<s> name"}

  defp version(name) do
    case String.contains?(name, "/versions/") do
      true -> name
      false -> name <> "/versions/latest"
    end
  end

  defp source() do
    case System.get_env("GOOGLE_APPLICATION_CREDENTIALS") do
      path when is_binary(path) and path != "" -> external_account(path)
      _ -> {:ok, {:metadata, []}}
    end
  end

  defp external_account(path) do
    with {:ok, raw} <- Provider.read_file(path),
         {:ok, %{"type" => "external_account"} = creds} <- Jason.decode(raw) do
      {:ok, {:workload_identity, creds}}
    else
      {:ok, _} -> {:error, "GOOGLE_APPLICATION_CREDENTIALS must be an external_account credential config"}
      {:error, %Jason.DecodeError{}} -> {:error, "GOOGLE_APPLICATION_CREDENTIALS is not valid json"}
      err -> err
    end
  end

  defp connection(token) do
    Tesla.client([{Tesla.Middleware.Headers, [{"authorization", "Bearer #{token}"}]}], Provider.tesla_adapter())
  end

  # goth's default http client needs the goth app's finch pool, which isn't running yet in runtime.exs
  defp http(opts) do
    Req.request(
      method: opts[:method],
      url: opts[:url],
      headers: opts[:headers],
      body: opts[:body],
      decode_body: false,
      retry: :transient
    )
  end

  defp decode64(data) do
    with :error <- Base.decode64(data),
         :error <- Base.url_decode64(data, padding: false) do
      {:error, "secret payload was not valid base64"}
    end
  end
end
