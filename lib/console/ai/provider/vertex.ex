defmodule Console.AI.Vertex do
  @moduledoc """
  Vertex AI with default credentials, a service account key or direct workload
  identity federation using a projected JWT at /var/run/secrets/gcp/token.
  """
  @behaviour Console.AI.Provider
  import Console.AI.Provider.Base
  alias Console.AI.{Utils, Stream}
  alias Console.AI.GothManager

  defstruct [:service_account_json, :model, :tool_model, :embedding_model, :project, :location, :endpoint, :stream, :proxy]

  @type t :: %__MODULE__{}

  @workload_audience ~r|\A//iam\.googleapis\.com/projects/\d+/locations/global/workloadIdentityPools/[^/\s]+/providers/[^/\s]+\z|
  @token_file "/var/run/secrets/gcp/token"
  @wif_fields ~w(type token_url audience subject_token_type credential_source universe_domain)
  @file_sources [
    %{"file" => @token_file},
    %{"file" => @token_file, "format" => %{"type" => "text"}}
  ]

  def defaults(), do: Console.AI.Provider.model_defaults(:vertex)

  def new(opts) do
    model_defaults = defaults()
    %__MODULE__{
      service_account_json: opts.service_account_json,
      model: opts.model || model_defaults[:model],
      tool_model: opts.tool_model || model_defaults[:tool_model],
      embedding_model: opts.embedding_model || model_defaults[:embedding_model],
      project: opts.project,
      location: opts.location,
      endpoint: opts.endpoint,
      proxy: Map.get(opts, :proxy),
      stream: Stream.stream(),
    }
  end

  def proxy(%__MODULE__{}), do: {:error, "proxy not implemented for this provider"}

  @doc """
  Generate a openai completion
  """
  @spec completion(t(), Console.AI.Provider.context(), keyword) :: Console.AI.Provider.reqllm_completion_result()
  def completion(%__MODULE__{} = vtx, messages, opts) do
    with {:ok, provider_options} <- provider_options(vtx) do
      messages
      |> reqllm_messages()
      |> generate_text("google-vertex:#{normalize(select_model(vtx, opts[:client]))}", vtx.stream, base_opts(Keyword.put(provider_options ++ tool_search_opts(opts), :tools, tools(opts)), opts))
    end
  end

  @doc """
  Calls an openai tool call interface w/ strict mode
  """
  @spec tool_call(t(), Console.AI.Provider.history, [atom], keyword) :: {:ok, binary} | {:ok, [Console.AI.Tool.t]} | Console.error
  def tool_call(%__MODULE__{} = vtx, messages, tools, opts) do
    with {:ok, provider_options} <- provider_options(vtx) do
      messages
      |> reqllm_messages()
      |> generate_text("google-vertex:#{normalize(select_model(vtx, opts[:client] || :tool))}", vtx.stream, base_opts(Keyword.put(provider_options, :tools, reqllm_tools(tools)), opts))
      |> reqllm_result()
      |> tool_calls()
    end
  end

  def embeddings(%__MODULE__{} = vtx, text) do
    chunked = Utils.chunk(text, chunk_size("google-vertex:#{normalize(vtx.embedding_model)}"))
    with {:ok, provider_options} <- provider_options(vtx),
         opts = Keyword.put(provider_options, :dimensions, Utils.embedding_dims()),
         {:ok, embeddings} <- embed("google-vertex:#{normalize(vtx.embedding_model)}", chunked, opts) do
      {:ok, Enum.zip(chunked, embeddings)}
    end
  end

  def context_window(%__MODULE__{model: model}) do
    case LLMDB.model("google-vertex:#{normalize(model)}") do
      {:ok, %LLMDB.Model{limits: %{context: context}}} when is_integer(context) -> context
      _ -> 500_000
    end
  end

  def tools?(), do: true

  @doc """
  Whether requests with these options can use Anthropic's server-side tool search, which vertex serves for Claude
  """
  def tool_search?(%__MODULE__{} = vtx, opts), do: native_tool_search_model?(normalize(select_model(vtx, opts[:client])))

  @doc false
  def goth_options(nil), do: {:ok, []}
  def goth_options(json) when is_binary(json) do
    with {:ok, credentials} <- Jason.decode(json),
         {:ok, source} <- source(credentials) do
      {:ok, [source: source]}
    else
      _ -> {:error, "invalid or unsupported Vertex credentials"}
    end
  end

  # Goth reads the configured file and posts its contents to the token URL.
  # Only allow the projected token and direct exchange with Google STS.
  defp source(%{
    "type" => "external_account",
    "token_url" => "https://sts.googleapis.com/v1/token",
    "subject_token_type" => "urn:ietf:params:oauth:token-type:jwt",
    "audience" => audience,
    "credential_source" => source
  } = creds) when source in @file_sources and is_binary(audience) and not is_map_key(creds, "service_account_impersonation_url") do
    with true <- Regex.match?(@workload_audience, audience),
      do: {:ok, {:workload_identity, Map.take(creds, @wif_fields)}}
  end
  defp source(%{"private_key" => key, "client_email" => email} = creds)
       when is_binary(key) and key != "" and is_binary(email) and email != "" do
    with "service_account" <- Map.get(creds, "type", "service_account"),
      do: {:ok, {:service_account, creds}}
  end
  defp source(_), do: :error

  defp provider_options(%__MODULE__{project: p, location: l} = vertex) do
    with {:ok, opts} <- goth_options(vertex.service_account_json),
         {:ok, %{token: token}} <- GothManager.fetch(opts) do
      {:ok, [project_id: p, region: l, access_token: token] ++ http_options(vertex)}
    end
  end

  defp normalize("anthropic/" <> model), do: model
  defp normalize(model), do: model
end
