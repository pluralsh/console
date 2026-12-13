defmodule Console.Schema.DeploymentSettings do
  use Console.Schema.Base
  alias Console.Schema.{PolicyBinding, GitRepository, ScmConnection, Gates.JobSpec}
  alias Console.Schema.EncryptedString

  defenum AIProvider, openai: 0, anthropic: 1, ollama: 2, azure: 3, bedrock: 4, vertex: 5, openai_compatible: 6, xai: 7
  defenum LogDriver, victoria: 0, elastic: 1, opensearch: 2, loki: 3
  defenum VectorStore, elastic: 0, opensearch: 1, postgres: 2, plural: 3
  defenum OpenAIMethod, chat: 0, responses: 1, auto: 2
  defenum BedrockEndpoint, runtime: 0, mantle: 1
  defenum SiemProvider, splunk: 0

  defmodule Connection do
    use Console.Schema.Base

    embedded_schema do
      field :host,     :string
      field :user,     :string
      field :password, Console.Schema.EncryptedString
    end

    def changeset(model, attrs \\ %{}) do
      model
      |> cast(attrs, ~w(host user password)a)
      |> validate_required([:host])
    end

    def headers(%__MODULE__{user: u, password: p}, headers) when is_binary(u) and is_binary(p) do
      [{"Authorization", Plug.BasicAuth.encode_basic_auth(u, p)} | headers]
    end
    def headers(_, headers), do: headers

    def url(%__MODULE__{host: host}, path) when is_binary(host) do
      Path.join(host, path)
    end
  end

  defmodule OauthToken do
    use Console.Schema.Base
    import Console.Deployments.Git.Utils, only: [validate_private_key: 2]
    alias Console.Schema.EncryptedString

    defenum Type, client_secret: 0, client_assertion: 1

    embedded_schema do
      field :enabled,       :boolean
      field :type,          Type, default: :client_secret
      field :token_url,     :string
      field :client_id,     :string
      field :client_secret, EncryptedString
      field :private_key,   EncryptedString
      field :key_id,        :string
      field :audience,      :string
      field :resource,      :string
      field :scopes,        {:array, :string}
    end

    def changeset(model, attrs \\ %{}) do
      model
      |> cast(attrs, ~w(enabled type token_url client_id client_secret private_key key_id audience resource scopes)a)
      |> trim_changes(~w(client_secret private_key)a)
      |> validate_required([:type, :token_url, :client_id])
      |> validate_change(:token_url, &validate_token_url/2)
      |> validate_credentials()
      |> validate_private_key(:private_key)
    end

    defp validate_token_url(:token_url, url) do
      case URI.new(url) do
        {:ok, %URI{scheme: scheme, host: host, path: path}}
            when scheme in ~w(http https) and is_binary(host) and host != "" and path not in [nil, "", "/"] -> []
        {:ok, %URI{scheme: scheme, host: host}} when scheme in ~w(http https) and is_binary(host) and host != "" ->
          [token_url: "must include the token endpoint path, eg https://login.example.com/oauth2/token"]
        _ -> [token_url: "must be an absolute http(s) url"]
      end
    end

    defp validate_credentials(changeset) do
      case get_field(changeset, :type) do
        :client_assertion -> validate_required(changeset, [:private_key])
        _ -> validate_required(changeset, [:client_secret])
      end
    end
  end

  defmodule Elastic do
    use Console.Schema.Base

    embedded_schema do
      field :host,     :string
      field :index,    :string
      field :user,     :string
      field :password, EncryptedString
    end

    def changeset(model, attrs \\ %{}) do
      model
      |> cast(attrs, ~w(host index user password)a)
      |> validate_required([:host, :index])
    end

    def headers(%__MODULE__{user: u, password: p}, headers) when is_binary(u) and is_binary(p) do
      [{"Authorization", Plug.BasicAuth.encode_basic_auth(u, p)} | headers]
    end

    def headers(_, headers), do: headers

    def url(%__MODULE__{host: host}, path) when is_binary(host) do
      Path.join(host, path)
    end
  end

  defmodule Loki do
    use Console.Schema.Base

    embedded_schema do
      field :host,            :string
      field :user,            :string
      field :password,        EncryptedString
      field :cluster_label,   :string, default: "cluster"
      field :namespace_label, :string, default: "namespace"
    end

    @label_format ~r/^[a-zA-Z_][a-zA-Z0-9_]*$/

    def changeset(model, attrs \\ %{}) do
      model
      |> cast(attrs, ~w(host user password cluster_label namespace_label)a)
      |> validate_required([:host])
      |> validate_format(:cluster_label, @label_format, message: "must be a valid loki label name")
      |> validate_format(:namespace_label, @label_format, message: "must be a valid loki label name")
    end

    def headers(%__MODULE__{user: u, password: p}, headers) when is_binary(u) and is_binary(p) do
      [{"Authorization", Plug.BasicAuth.encode_basic_auth(u, p)} | headers]
    end
    def headers(_, headers), do: headers

    def url(%__MODULE__{host: host}, path) when is_binary(host) do
      Path.join(host, path)
    end

    def cluster_label(%__MODULE__{cluster_label: l}) when is_binary(l) and byte_size(l) > 0, do: l
    def cluster_label(_), do: "cluster"

    def namespace_label(%__MODULE__{namespace_label: l}) when is_binary(l) and byte_size(l) > 0, do: l
    def namespace_label(_), do: "namespace"
  end

  defmodule Opensearch do
    use Console.Schema.Base

    @aws_service_name :es

    embedded_schema do
      field :host,                  :string
      field :index,                 :string
      field :aws_access_key_id,     :string
      field :aws_secret_access_key, EncryptedString
      field :aws_region,            :string
      field :use_pod_identity,      :boolean, default: false
    end

    def changeset(model, attrs \\ %{}) do
      model
      |> cast(attrs, ~w(host index aws_access_key_id aws_secret_access_key aws_region use_pod_identity)a)
      |> trim_changes(~w(aws_access_key_id aws_secret_access_key)a)
      |> validate_required([:host, :index])
      |> validate_creds()
    end

    defp validate_creds(changeset) do
      case get_field(changeset, :use_pod_identity) do
        true -> changeset
        false -> validate_required(changeset, [:aws_access_key_id, :aws_secret_access_key], message: "aws_access_key_id and aws_secret_access_key are required when pod identity is disabled")
      end
    end

    def headers(_, headers), do: headers

    def aws_sigv4_headers(%__MODULE__{} = os) do
      environment_creds(os)
      |> Map.merge(Console.drop_nils(aws_sigv4_base(os)))
      |> maybe_drop_token(os)
      |> Console.drop_nils()
      |> Map.put_new(:region, "us-east-1")
      |> Map.to_list()
    end

    defp environment_creds(%__MODULE__{use_pod_identity: true}) do
      ExAws.Config.new(@aws_service_name)
      |> Map.new()
    end
    defp environment_creds(%__MODULE__{}), do: %{}

    defp aws_sigv4_base(%__MODULE__{use_pod_identity: true, aws_region: region}), do: %{service: @aws_service_name, region: region}
    defp aws_sigv4_base(%__MODULE__{aws_access_key_id: aid, aws_secret_access_key: sak, aws_region: region})
      when is_binary(aid) and is_binary(sak), do: %{service: @aws_service_name, access_key_id: aid, secret_access_key: sak, region: region}
    defp aws_sigv4_base(%__MODULE__{aws_region: region}), do: %{service: @aws_service_name, region: region}

    defp maybe_drop_token(%{security_token: _} = attrs, %__MODULE__{use_pod_identity: true}),
      do: Console.move(attrs, [:security_token], [:token])
    defp maybe_drop_token(attrs, %__MODULE__{aws_access_key_id: aid, aws_secret_access_key: sak})
      when is_binary(aid) and is_binary(sak), do: Map.delete(attrs, :token)
    defp maybe_drop_token(attrs, _), do: attrs

    def url(%__MODULE__{host: host}, path) when is_binary(host) do
      Path.join(host, path)
    end
  end

  defmodule Plural do
    use Console.Schema.Base

    @namespace_format ~r/^[A-Za-z0-9\-_.]{1,128}$/

    embedded_schema do
      field :host,             :string
      field :namespace,        :string, default: "console"
      field :user,             :string
      field :password,         EncryptedString
      field :token,            EncryptedString
      field :defer_embeddings, :boolean, default: false
    end

    def changeset(model, attrs \\ %{}) do
      model
      |> cast(attrs, ~w(host namespace user password token defer_embeddings)a)
      |> trim_changes(~w(password token)a)
      |> validate_required([:host, :namespace])
      |> validate_format(:namespace, @namespace_format, message: "must be 1-128 characters of A-Z a-z 0-9 - _ .")
    end

    def headers(%__MODULE__{token: t}, headers) when is_binary(t) and byte_size(t) > 0,
      do: [{"Authorization", "Bearer #{t}"} | headers]
    def headers(%__MODULE__{user: u, password: p}, headers) when is_binary(u) and is_binary(p),
      do: [{"Authorization", Plug.BasicAuth.encode_basic_auth(u, p)} | headers]
    def headers(_, headers), do: headers

    def url(%__MODULE__{host: host}, path) when is_binary(host) do
      Path.join(host, path)
    end
  end

  defmodule OpenAI do
    use Console.Schema.Base
    alias Console.Schema.ScmConnection
    alias Console.Schema.DeploymentSettings.{OauthToken, OpenAIMethod}
    alias Console.Schema.EncryptedString

    embedded_schema do
      field :base_url,        :string
      field :access_token,    EncryptedString
      field :model,           :string
      field :tool_model,      :string
      field :embedding_model, :string
      field :decision_model,  :string
      field :method,          OpenAIMethod, default: :auto

      embeds_one :token_exchange, OauthToken, on_replace: :update
      embeds_one :proxy, ScmConnection.Proxy, on_replace: :update

      embeds_many :headers, Header, on_replace: :delete do
        field :name,  :string
        field :value, :string
      end

      field :proxy_models, {:array, :string}
    end

    def changeset(model, attrs) do
      model
      |> cast(attrs, ~w(base_url access_token model tool_model embedding_model decision_model method proxy_models)a)
      |> trim_changes(~w(access_token)a)
      |> cast_embed(:token_exchange)
      |> cast_embed(:proxy, with: &proxy_changeset/2)
      |> cast_embed(:headers, with: &header_changeset/2)
    end

    defp proxy_changeset(model, attrs) do
      model
      |> cast(attrs, ~w(enabled url noproxy)a)
      |> validate_required([:url])
    end

    defp header_changeset(model, attrs) do
      model
      |> cast(attrs, ~w(name value)a)
      |> validate_required([:name, :value])
    end
  end


  defmodule Siem do
    @moduledoc "Config for exporting audit events to external SIEM providers, with one sink per destination"
    use Console.Schema.Base
    alias Console.Schema.EncryptedString
    alias Console.Schema.DeploymentSettings.SiemProvider

    defmodule Splunk do
      @moduledoc "A Splunk HTTP Event Collector (HEC) destination"
      use Console.Schema.Base
      alias Console.Schema.EncryptedString

      embedded_schema do
        field :endpoint,    :string
        field :token,       Console.Schema.EncryptedString
        field :index,       :string
        field :source,      :string, default: "plural"
        field :source_type, :string, default: "plural:audit"
        field :host,        :string
      end

      def changeset(model, attrs \\ %{}) do
        model
        |> cast(attrs, ~w(endpoint token index source source_type host)a)
        |> trim_changes(~w(token)a)
        |> validate_required([:endpoint, :token])
        |> validate_change(:endpoint, fn :endpoint, url ->
          case URI.new(url) do
            {:ok, %URI{scheme: scheme, host: host}} when scheme in ~w(http https) and is_binary(host) and host != "" -> []
            _ -> [endpoint: "must be an absolute http(s) url, eg https://splunk.example.com:8088"]
          end
        end)
      end
    end

    defmodule Sink do
      use Console.Schema.Base
      alias Console.Schema.DeploymentSettings.SiemProvider

      embedded_schema do
        field :name,     :string
        field :provider, SiemProvider
        field :enabled,  :boolean, default: true

        embeds_one :splunk, Splunk, on_replace: :update
      end

      def changeset(model, attrs \\ %{}) do
        model
        |> cast(attrs, ~w(name provider enabled)a)
        |> cast_embed(:splunk)
        |> validate_required([:name, :provider])
        |> validate_format(:name, ~r/^[A-Za-z0-9\-_.]{1,64}$/, message: "must be 1-64 characters of A-Z a-z 0-9 - _ .")
        |> validate_provider()
      end

      defp validate_provider(changeset) do
        case get_field(changeset, :provider) do
          :splunk -> validate_required(changeset, [:splunk], message: "is required for a splunk sink")
          _ -> changeset
        end
      end
    end

    embedded_schema do
      field :enabled, :boolean, default: false

      embeds_many :sinks, Sink, on_replace: :delete
    end

    # The siem block is the whole desired config, so sinks that aren't listed are removed.  That includes omitting the key
    # entirely, which is how a client like the controller (whose generated client drops empty lists) removes the last one.
    def changeset(model, attrs \\ %{}) do
      model
      |> cast(attrs, ~w(enabled)a)
      |> cast_embed(:sinks)
      |> validate_unique_sinks()
    end

    def replace_sinks(%{} = attrs) do
      case Map.has_key?(attrs, :sinks) or Map.has_key?(attrs, "sinks") do
        true -> attrs
        false -> Map.put(attrs, if(Enum.any?(Map.keys(attrs), &is_binary/1), do: "sinks", else: :sinks), [])
      end
    end
    def replace_sinks(attrs), do: attrs

    @doc "The sinks events should currently be shipped to"
    def active(%__MODULE__{enabled: true, sinks: [_ | _] = sinks}), do: Enum.filter(sinks, & &1.enabled)
    def active(_), do: []

    defp validate_unique_sinks(changeset) do
      names = changeset |> get_field(:sinks, []) |> Enum.map(& &1.name)
      case names -- Enum.uniq(names) do
        [] -> changeset
        _ -> add_error(changeset, :sinks, "sink names must be unique")
      end
    end
  end

  schema "deployment_settings" do
    field :name,             :string
    field :enabled,          :boolean
    field :self_managed,     :boolean
    field :agent_version,    :string
    field :manage_agents,    :boolean, default: true
    field :write_policy_id,  :binary_id
    field :read_policy_id,   :binary_id
    field :create_policy_id, :binary_id
    field :git_policy_id,    :binary_id
    field :mgmt_repo,        :string
    field :onboarded,        :boolean, default: false

    field :agent_helm_values, EncryptedString
    field :agent_helm_values_templateable, :boolean, default: false

    field :helm_changed, :boolean, virtual: true
    field :version_changed, :boolean, virtual: true

    embeds_one :prometheus_connection, Connection, on_replace: :update
    embeds_one :loki_connection, Connection, on_replace: :update
    embeds_one :siem, Siem, on_replace: :update

    embeds_one :security, Security, on_replace: :update do
      # refuses api requests to create static access tokens, federated identities are the way in
      field :prohibit_static_tokens, :boolean, default: false
      # refuses api requests to create access tokens without scopes, so every new token is limited to the apis it names
      field :prohibit_unscoped_tokens, :boolean, default: false
    end

    embeds_one :stacks, Stacks, on_replace: :update do
      embeds_one :job_spec, JobSpec, on_replace: :update
      field :connection_id, :binary_id
    end

    embeds_one :smtp, SMTP, on_replace: :update do
      field :server,   :string
      field :port,     :integer
      field :sender,   :string
      field :user,     :string
      field :password, EncryptedString
      field :ssl,      :boolean
    end

    embeds_one :logging, Logging, on_replace: :update do
      field :enabled,     :boolean
      field :driver,      LogDriver
      field :levels,      :boolean, default: false
      field :level_field, :string

      embeds_one :victoria, Connection, on_replace: :update
      embeds_one :elastic,  Elastic, on_replace: :update
      embeds_one :opensearch, Opensearch, on_replace: :update
      embeds_one :loki,       Loki, on_replace: :update
    end

    embeds_one :cost, Cost, on_replace: :update do
      field :enabled, :boolean
      field :recommendation_threshold, :integer
      field :recommendation_cushion,   :integer
    end

    embeds_one :metrics, Metrics, on_replace: :update do
      field :enabled,  :boolean
      field :endpoint, :string
      field :crontab,  :string
    end

    embeds_one :ai, AI, on_replace: :update do
      field :enabled,            :boolean, default: false
      field :provider,           AIProvider, default: :openai
      field :tool_provider,      AIProvider
      field :embedding_provider, AIProvider
      field :decision_provider,  AIProvider
      field :log_analysis,       :boolean, default: false
      field :streaming,          :boolean, default: true

      embeds_one :analysis_rates, AnalysisRates, on_replace: :update do
        field :fast, :integer
        field :slow, :integer
      end

      embeds_one :vector_store, VectorStore, on_replace: :update do
        field :enabled,     :boolean, default: false
        field :initialized, :boolean, default: false
        field :store,       VectorStore, default: :elastic
        field :version,     :integer, default: 1

        embeds_one :elastic, Elastic, on_replace: :update
        embeds_one :opensearch, Opensearch, on_replace: :update
        embeds_one :plural, Plural, on_replace: :update
      end

      embeds_one :graph, Graph, on_replace: :update do
        field :enabled, :boolean, default: false
        field :store, VectorStore, default: :elastic

        embeds_one :elastic, Elastic, on_replace: :update
      end

      embeds_one :tools, ToolsConfig, on_replace: :update do
        embeds_one :create_pr, PrToolConfig, on_replace: :update do
          field :connection_id, :string
        end
      end

      embeds_one :openai, OpenAI, on_replace: :update
      embeds_one :openai_compatible, OpenAI, on_replace: :update

      embeds_one :anthropic, Anthropic, on_replace: :update do
        field :base_url,        :string
        field :access_token,    EncryptedString
        field :model,           :string
        field :tool_model,      :string
        field :embedding_model, :string
        field :decision_model,  :string

        field :proxy_models,    {:array, :string}
        embeds_one :proxy, ScmConnection.Proxy, on_replace: :update
      end

      embeds_one :xai, OpenAI, on_replace: :update

      embeds_one :ollama, Ollama, on_replace: :update do
        field :model,           :string
        field :tool_model,      :string
        field :url,             :string
        field :authorization,   EncryptedString
        field :embedding_model, :string
        embeds_one :proxy, ScmConnection.Proxy, on_replace: :update
      end

      embeds_one :azure, Azure, on_replace: :update do
        field :api_version,     :string
        field :endpoint,        :string
        field :model,           :string
        field :tool_model,      :string
        field :embedding_model, :string
        field :decision_model,  :string
        field :access_token,    EncryptedString
        field :deployments,      :map

        field :proxy_models,    {:array, :string}
        embeds_one :proxy, ScmConnection.Proxy, on_replace: :update
      end

      embeds_one :bedrock, Bedrock, on_replace: :update do
        # Foundation model ID (e.g. anthropic.claude-3-5-sonnet-20241022-v2:0) or regional inference profile ID (e.g. us.anthropic.claude-3-5-sonnet-20241022-v2:0).
        field :model_id,              :string
        field :tool_model_id,         :string
        field :access_token,          EncryptedString
        field :region,                :string
        field :embedding_model,       :string
        field :decision_model,        :string
        field :aws_access_key_id,     :string
        field :aws_secret_access_key, EncryptedString
        # Additional model/profile IDs for the Nexus proxy; same formats as model_id.
        field :proxy_models,          {:array, :string}
        # Deprecated for most configs; maps client model ID -> inference profile ID when aliases cannot be inferred (e.g. application profile suffixes).
        field :deployments,           :map
        field :endpoint,              BedrockEndpoint, default: :runtime
        embeds_one :proxy, ScmConnection.Proxy, on_replace: :update

        embeds_many :model_settings, ModelSettings, on_replace: :delete do
          field :model_id,              :string
          field :inference_profile_arn, :string
        end
      end

      embeds_one :vertex, Vertex, on_replace: :update do
        field :service_account_json, EncryptedString
        field :model,                :string
        field :tool_model,           :string
        field :project,              :string
        field :endpoint,             :string
        field :location,             :string
        field :embedding_model,      :string
        field :decision_model,       :string
        field :proxy_models,         {:array, :string}
        embeds_one :proxy, ScmConnection.Proxy, on_replace: :update
      end

      embeds_one :nexus, Nexus, on_replace: :update do
        field :url,             :string
        field :access_token,    EncryptedString
        field :model,           :string
        field :tool_model,      :string
        field :embedding_model, :string
      end

      embeds_many :price_sheets, PriceSheet, on_replace: :delete do
        field :provider,        AIProvider
        field :model,           :string
        field :input_price,     :float
        field :output_price,    :float
      end
    end

    belongs_to :artifact_repository, GitRepository
    belongs_to :deployer_repository, GitRepository

    has_many :create_bindings, PolicyBinding,
      on_replace: :delete,
      foreign_key: :policy_id,
      references: :create_policy_id
    has_many :git_bindings, PolicyBinding,
      on_replace: :delete,
      foreign_key: :policy_id,
      references: :git_policy_id
    has_many :read_bindings, PolicyBinding,
      on_replace: :delete,
      foreign_key: :policy_id,
      references: :read_policy_id
    has_many :write_bindings, PolicyBinding,
      on_replace: :delete,
      foreign_key: :policy_id,
      references: :write_policy_id

    timestamps()
  end

  @smtp ~w(sender port server user password ssl)a

  def smtp_config(), do: @smtp

  def onboarded_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(onboarded)a)
  end

  @valid ~w(name enabled mgmt_repo agent_version agent_helm_values agent_helm_values_templateable manage_agents self_managed artifact_repository_id deployer_repository_id)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> cast_assoc(:read_bindings)
    |> cast_assoc(:write_bindings)
    |> cast_assoc(:git_bindings)
    |> cast_assoc(:create_bindings)
    |> cast_embed(:prometheus_connection)
    |> cast_embed(:loki_connection)
    |> cast_embed(:ai, with: &ai_changeset/2)
    |> cast_embed(:smtp, with: &smtp_changeset/2)
    |> cast_embed(:stacks, with: &stacks_changeset/2)
    |> cast_embed(:cost, with: &cost_changeset/2)
    |> cast_embed(:metrics, with: &metrics_changeset/2)
    |> cast_embed(:logging, with: &logging_changeset/2)
    |> cast_embed(:siem, with: &siem_changeset/2)
    |> cast_embed(:security, with: &security_changeset/2)
    |> change_markers(agent_helm_values: :helm_changed, agent_version: :version_changed)
    |> put_new_change(:write_policy_id, &Ecto.UUID.generate/0)
    |> put_new_change(:read_policy_id, &Ecto.UUID.generate/0)
    |> put_new_change(:git_policy_id, &Ecto.UUID.generate/0)
    |> put_new_change(:create_policy_id, &Ecto.UUID.generate/0)
  end

  defp siem_changeset(model, attrs), do: Siem.changeset(model, Siem.replace_sinks(attrs))

  defp security_changeset(model, attrs), do: cast(model, attrs, ~w(prohibit_static_tokens prohibit_unscoped_tokens)a)

  defp stacks_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(connection_id)a)
    |> cast_embed(:job_spec)
  end

  defp smtp_changeset(model, attrs) do
    model
    |> cast(attrs, @smtp)
    |> validate_required(@smtp)
  end

  defp ai_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(enabled provider streaming tool_provider embedding_provider decision_provider log_analysis)a)
    |> cast_embed(:tools, with: &tool_config_changeset/2)
    |> cast_embed(:analysis_rates, with: &analysis_rates_changeset/2)
    |> cast_embed(:vector_store, with: &vector_store_changeset/2)
    |> cast_embed(:graph, with: &graph_store_changeset/2)
    |> cast_embed(:openai, with: &OpenAI.changeset/2)
    |> cast_embed(:openai_compatible, with: &OpenAI.changeset/2)
    |> cast_embed(:xai, with: &OpenAI.changeset/2)
    |> cast_embed(:anthropic, with: &ai_api_changeset/2)
    |> cast_embed(:ollama, with: &ollama_changeset/2)
    |> cast_embed(:azure, with: &azure_openai_changeset/2)
    |> cast_embed(:bedrock, with: &bedrock_changeset/2)
    |> cast_embed(:vertex, with: &vertex_changeset/2)
    |> cast_embed(:nexus, with: &nexus_changeset/2)
    |> cast_embed(:price_sheets, with: &price_sheet_changeset/2)
  end

  defp proxy_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(enabled url noproxy)a)
    |> validate_required([:url])
  end

  defp analysis_rates_changeset(model, attrs), do: model |> cast(attrs, ~w(fast slow)a)

  defp ai_api_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(access_token model tool_model embedding_model decision_model base_url proxy_models)a)
    |> trim_changes(~w(access_token)a)
    |> cast_embed(:proxy, with: &proxy_changeset/2)
  end

  defp ollama_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url model tool_model embedding_model authorization)a)
    |> trim_changes(~w(authorization)a)
    |> cast_embed(:proxy, with: &proxy_changeset/2)
    |> validate_required(~w(url model)a)
  end

  defp azure_openai_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(endpoint api_version access_token tool_model embedding_model decision_model model proxy_models deployments)a)
    |> trim_changes(~w(access_token)a)
    |> cast_embed(:proxy, with: &proxy_changeset/2)
    |> validate_required(~w(access_token endpoint)a)
    |> validate_change(:endpoint, fn :endpoint, endpoint ->
      with %URI{path: path, scheme: "https"} <- URI.parse(endpoint),
           true <- String.ends_with?(path, "/openai/deployments") do
        []
      else
        false -> [endpoint: "must end with /openai/deployments to be a valid azure openai base url"]
        _ -> [endpoint: "is not a valid url"]
      end
    end)
  end

  defp bedrock_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(model_id tool_model_id access_token region embedding_model decision_model aws_access_key_id aws_secret_access_key proxy_models deployments endpoint)a)
    |> cast_embed(:model_settings, with: &bedrock_model_settings_changeset/2)
    |> cast_embed(:proxy, with: &proxy_changeset/2)
    |> trim_changes(~w(access_token aws_access_key_id aws_secret_access_key)a)
    |> validate_required(~w(region)a)
  end

  defp bedrock_model_settings_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(model_id inference_profile_arn)a)
    |> validate_required(~w(model_id inference_profile_arn)a)
  end

  defp vertex_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(model tool_model embedding_model decision_model service_account_json project location endpoint proxy_models)a)
    |> cast_embed(:proxy, with: &proxy_changeset/2)
    |> validate_required([:project, :location])
    |> validate_change(:service_account_json, fn :service_account_json, json ->
      case Jason.decode(json) do
        {:ok, _} -> []
        _ -> [service_account_json: "is not valid json"]
      end
    end)
  end

  defp nexus_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url access_token model tool_model embedding_model)a)
    |> trim_changes(~w(access_token)a)
    |> validate_required(~w(url)a)
  end

  defp tool_config_changeset(model, attrs) do
    model
    |> cast(attrs, [])
    |> cast_embed(:create_pr, with: &create_pr_changeset/2)
  end

  defp create_pr_changeset(model, attrs) do
    model
    |> cast(attrs, [:connection_id])
    |> validate_required([:connection_id])
  end

  defp cost_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(enabled recommendation_threshold recommendation_cushion)a)
  end

  defp metrics_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(enabled endpoint crontab)a)
    |> validate_required_if_enabled()
    |> validate_crontab()
  end

  defp validate_required_if_enabled(changeset) do
    case get_field(changeset, :enabled) do
      true -> validate_required(changeset, [:endpoint, :crontab])
      _ -> changeset
    end
  end

  defp validate_crontab(changeset) do
    case get_field(changeset, :crontab) do
      nil -> changeset
      crontab ->
        case Crontab.CronExpression.Parser.parse(crontab) do
          {:ok, _} -> changeset
          {:error, _} -> add_error(changeset, :crontab, "is not a valid cron expression")
        end
    end
  end

  defp vector_store_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(enabled store version)a)
    |> cast_embed(:elastic)
    |> cast_embed(:opensearch)
    |> cast_embed(:plural)
    |> set_initialized()
  end

  defp graph_store_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(enabled)a)
    |> cast_embed(:elastic)
  end

  defp logging_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(enabled driver levels level_field)a)
    |> cast_embed(:victoria)
    |> cast_embed(:elastic)
    |> cast_embed(:opensearch)
    |> cast_embed(:loki)
  end

  defp price_sheet_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(provider model input_price output_price)a)
    |> validate_required([:provider, :model])
    |> validate_number(:input_price, greater_than_or_equal_to: 0)
    |> validate_number(:output_price, greater_than_or_equal_to: 0)
  end

  defp set_initialized(changeset) do
    case {get_change(changeset, :store), get_change(changeset, :elastic), get_change(changeset, :opensearch), get_change(changeset, :plural)} do
      {:elastic, e, _, _} when not is_nil(e) ->
        put_change(changeset, :initialized, false)
      {:opensearch, _, o, _} when not is_nil(o) ->
        put_change(changeset, :initialized, false)
      {:postgres, _, _, _} ->
        put_change(changeset, :initialized, false)
      {:plural, _, _, p} when not is_nil(p) ->
        put_change(changeset, :initialized, false)
      _ -> changeset
    end
  end
end
