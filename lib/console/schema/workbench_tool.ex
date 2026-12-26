defmodule Console.Schema.WorkbenchTool do
  use Console.Schema.Base
  alias Console.Schema.{Project, PolicyBinding, User, McpServer, ScmConnection, CloudConnection, WorkbenchOauthClient, HelmRepository, OCIAuth}
  alias Console.Schema.DeploymentSettings.OauthToken, as: TokenExchange
  alias Console.Deployments.Policies.Rbac
  alias Console.Schema.EncryptedString
  import Console.Deployments.Git.Utils, only: [validate_private_key: 2]

  @obfuscated_header_value "*****"

  defenum Tool,
    http: 0,
    elastic: 1,
    datadog: 2,
    prometheus: 3,
    loki: 4,
    tempo: 5,
    sentry: 6,
    mcp: 7,
    linear: 8,
    atlassian: 9,
    splunk: 10,
    dynatrace: 11,
    cloudwatch: 12,
    azure: 13,
    cloud: 14,
    jaeger: 15,
    exa: 16,
    github: 17,
    slack: 18,
    teams: 19,
    gitlab: 20,
    bitbucket: 21,
    bitbucket_datacenter: 22,
    azure_devops: 23,
    pagerduty: 24,
    opensearch: 25,
    lambda: 26,
    cloud_run: 27,
    azure_function: 28,
    docker: 29,
    victoria_logs: 30,
    jira: 31,
    jira_datacenter: 32,
    service_now: 33

  defenum Category,
    metrics: 0,
    logs: 1,
    integration: 2,
    ticketing: 3,
    traces: 4,
    error_tracking: 5,
    infrastructure: 6,
    search: 7,
    scm: 8,
    chat: 9,
    function: 10,
    coding: 11,
    verification: 12,
    observability: 13,
    filesystem: 14

  defenum HttpMethod, get: 0, post: 1, put: 2, delete: 3, patch: 4
  defenum SplunkTokenType, bearer: 0, splunk: 1

  schema "workbench_tools" do
    field :tool,            Tool
    field :categories,      {:array, Category}
    field :name,            :string
    field :approval,        :boolean, default: false

    embeds_one :oauth, TokenExchange, on_replace: :update

    embeds_one :oauth_token, OauthToken, on_replace: :update do
      field :access_token,  :string
      field :refresh_token, :string
      field :expiry,        :integer
      field :scopes,        {:array, :string}
    end

    embeds_one :configuration, Configuration, on_replace: :update do
      embeds_one :elastic, ElasticConnection, on_replace: :update do
        field :url,      :string
        field :username, :string
        field :password, EncryptedString
        field :index,    :string
      end

      embeds_one :opensearch, OpensearchConnection, on_replace: :update do
        field :host,                  :string
        field :index,                 :string
        field :aws_access_key_id,     :string
        field :aws_secret_access_key, EncryptedString
        field :aws_region,            :string
        field :assume_role_arn,       :string
        field :use_pod_identity,      :boolean, default: false
      end

      embeds_one :sentry, SentryConnection, on_replace: :update do
        field :url,          :string
        field :access_token, EncryptedString
        field :path,         :string
        field :agent_mode,   :boolean
      end

      embeds_one :github, GithubConnection, on_replace: :update do
        field :url,              :string
        field :access_token,     EncryptedString
        field :toolset,          :string
        field :app_id,           :string
        field :installation_id, :string
        field :private_key,      EncryptedString
      end

      embeds_one :linear, LinearConnection, on_replace: :update do
        field :access_token, EncryptedString
      end

      embeds_one :slack, SlackConnection, on_replace: :update do
        field :bot_token, EncryptedString
      end

      embeds_one :pagerduty, PagerdutyConnection, on_replace: :update do
        field :api_token, EncryptedString
      end

      embeds_one :teams, TeamsConnection, on_replace: :update do
        field :client_id,     :string
        field :client_secret, EncryptedString
        field :tenant_id,     :string
      end

      embeds_one :atlassian, AtlassianConnection, on_replace: :update do
        field :service_account, EncryptedString
        field :api_token,       EncryptedString
        field :email,           :string
      end

      embeds_one :jira, JiraConnection, on_replace: :update do
        field :url,       :string
        field :api_token, EncryptedString
        field :email,     :string
      end

      embeds_one :jira_datacenter, JiraDatacenterConnection, on_replace: :update do
        field :url,       :string
        field :api_token, EncryptedString
      end

      embeds_one :service_now, ServiceNowConnection, on_replace: :update do
        field :url,      :string
        field :username, :string
        field :password, EncryptedString
      end

      embeds_one :prometheus, PrometheusConnection, on_replace: :update do
        field :url,       :string
        field :token,     EncryptedString
        field :tenant_id, :string
        field :username,  :string
        field :password,  EncryptedString

        field :aws_sigv4, :boolean, default: false
        field :aws_access_key_id, :string
        field :aws_secret_access_key, EncryptedString
        field :aws_region, :string
      end

      embeds_one :loki, LokiConnection, on_replace: :update do
        field :url,       :string
        field :token,     EncryptedString
        field :tenant_id, :string
        field :username,  :string
        field :password,  EncryptedString
      end

      embeds_one :victoria_logs, VictoriaLogsConnection, on_replace: :update do
        field :url,        :string
        field :token,      EncryptedString
        field :username,   :string
        field :password,   EncryptedString
        field :account_id, :string
        field :project_id, :string
      end

      embeds_one :splunk, SplunkConnection, on_replace: :update do
        field :url,        :string
        field :token,      EncryptedString
        field :token_type, SplunkTokenType, default: :bearer
        field :username,   :string
        field :password,   EncryptedString
      end

      embeds_one :tempo, TempoConnection, on_replace: :update do
        field :url,       :string
        field :token,     EncryptedString
        field :tenant_id, :string
        field :username,  :string
        field :password,  EncryptedString
      end

      embeds_one :jaeger, JaegerConnection, on_replace: :update do
        field :url,      :string
        field :token,    EncryptedString
        field :username, :string
        field :password, EncryptedString
      end

      embeds_one :datadog, DatadogConnection, on_replace: :update do
        field :site,      :string
        field :api_key,   EncryptedString
        field :app_key,   EncryptedString
      end

      embeds_one :dynatrace, DynatraceConnection, on_replace: :update do
        field :url,            :string
        field :platform_token, EncryptedString
      end

      embeds_one :cloudwatch, CloudwatchConnection, on_replace: :update do
        field :region,            :string
        field :log_group_names,   {:array, :string}
        field :access_key_id,     EncryptedString
        field :secret_access_key, EncryptedString
        field :role_arn,          :string
        field :external_id,       EncryptedString
        field :role_session_name, :string
      end

      embeds_one :azure, AzureConnection, on_replace: :update do
        field :subscription_id, :string
        field :tenant_id,       :string
        field :client_id,       :string
        field :client_secret,   EncryptedString
        field :prometheus_url,  :string
      end

      embeds_one :gitlab, GitlabConnection, on_replace: :update do
        field :url,      :string
        field :token,    EncryptedString
      end

      embeds_one :bitbucket, BitbucketConnection, on_replace: :update do
        field :url,      :string
        field :token,    EncryptedString
      end

      embeds_one :bitbucket_datacenter, BitbucketDatacenterConnection, on_replace: :update do
        field :url,   :string
        field :token, EncryptedString
      end

      embeds_one :azure_devops, AzureDevopsConnection, on_replace: :update do
        field :url,   :string
        field :token, EncryptedString
      end

      embeds_one :docker, DockerConnection, on_replace: :update do
        field :url,      :string
        field :provider, HelmRepository.Provider, default: :basic
        embeds_one :auth, OCIAuth, on_replace: :update
      end

      embeds_one :exa, ExaConnection, on_replace: :update do
        field :api_key, EncryptedString, virtual: true
      end

      embeds_one :http, HttpConfiguration, on_replace: :update do
        field :url,          :string
        field :method,       HttpMethod
        field :function,     :boolean, default: false

        # a secret header's value is never returned over graphql, see `secret_header?/1`, and is kept encrypted in
        # `value_secret` (`value` is only set for non-secret headers, and legacy ones saved before secrets existed)
        embeds_many :headers, Header, on_replace: :delete do
          field :name,         :string
          field :value,        :string
          field :value_secret, EncryptedString
          field :secret,       :boolean, default: true
        end

        field :body,         :string
        field :input_schema, :map
      end

      embeds_one :lambda, LambdaConnection, on_replace: :update do
        field :lambda_arn, :string
        field :description, :string
        field :input_schema, :map
      end

      embeds_one :cloud_run, CloudRunConnection, on_replace: :update do
        field :identifier, :string
        field :description, :string
        field :input_schema, :map
      end

      embeds_one :azure_function, CloudFunctionConnection, on_replace: :update do
        field :identifier,  :string
        field :description, :string
        field :input_schema, :map
      end
    end

    field :read_policy_id,  :binary_id
    field :write_policy_id, :binary_id

    has_many :read_bindings, PolicyBinding,
      on_replace: :delete,
      foreign_key: :policy_id,
      references: :read_policy_id
    has_many :write_bindings, PolicyBinding,
      on_replace: :delete,
      foreign_key: :policy_id,
      references: :write_policy_id

    belongs_to :project,          Project
    belongs_to :mcp_server,       McpServer
    belongs_to :cloud_connection, CloudConnection
    belongs_to :scm_connection,  ScmConnection

    has_one    :oauth_client,     WorkbenchOauthClient, foreign_key: :tool, references: :tool

    timestamps()
  end

  def for_project(query \\ __MODULE__, project_id) do
    from(t in query, where: t.project_id == ^project_id)
  end

  def search(query \\ __MODULE__, q) do
    from(t in query, where: ilike(t.name, ^"%#{q}%"))
  end

  def ordered(query \\ __MODULE__, order \\ [asc: :name]) do
    from(t in query, order_by: ^order)
  end

  def for_user(query \\ __MODULE__, %User{} = user) do
    Rbac.globally_readable(query, user, fn query, id, groups ->
      from(t in query,
        join: p in assoc(t, :project),
        left_join: b in PolicyBinding,
          on: b.policy_id == p.read_policy_id or b.policy_id == p.write_policy_id,
        where: b.user_id == ^id or b.group_id in ^groups,
        distinct: true
      )
    end)
  end

  @valid ~w(tool categories name project_id approval cloud_connection_id mcp_server_id scm_connection_id)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> unique_constraint(:name)
    |> cast_assoc(:read_bindings)
    |> cast_assoc(:write_bindings)
    |> cast_embed(:oauth)
    |> cast_embed(:oauth_token, with: &oauth_token_changeset/2)
    |> cast_embed(:configuration, with: &configuration_changeset/2)
    |> validate_jira_datacenter_auth()
    |> validate_service_now_auth()
    |> foreign_key_constraint(:project_id)
    |> foreign_key_constraint(:cloud_connection_id)
    |> foreign_key_constraint(:mcp_server_id)
    |> foreign_key_constraint(:scm_connection_id)
    |> validate_format(:name, ~r/^[a-z](?:[a-z0-9._]*[a-z0-9])?$/,
      message: "must be a valid name for OpenAI tool calling: start with a lowercase letter, end with a letter or number, and contain only lowercase letters, numbers, dots, and underscores"
    )
    |> put_new_change(:read_policy_id, &Ecto.UUID.generate/0)
    |> put_new_change(:write_policy_id, &Ecto.UUID.generate/0)
    |> validate_required([:name, :tool])
    |> infer_categories()
    |> ensure_mcp_server()
    |> ensure_cloud_connection()
  end

  defp infer_categories(changeset) do
    case get_field(changeset, :categories) do
      [_ | _] -> valid_category(changeset, get_field(changeset, :tool))
      _ -> put_change(changeset, :categories, categories(get_field(changeset, :tool)))
    end
  end

  defp valid_category(changeset, tool) do
    validate_change(changeset, :categories, fn :categories, categories ->
      cats = possible_categories(tool)
      case MapSet.subset?(MapSet.new(categories), MapSet.new(cats)) do
        true -> []
        false -> [categories: "must be a subset of [#{Enum.join(cats, ", ")}] for a #{tool} tool"]
      end
    end)
  end

  defp ensure_mcp_server(changeset) do
    case get_field(changeset, :tool) do
      :mcp -> validate_required(changeset, [:mcp_server_id])
      _ -> changeset
    end
  end

  @cloud_connection_tools ~w(cloud lambda cloud_run azure_function)a

  defp ensure_cloud_connection(changeset) do
    case get_field(changeset, :tool) do
      tool when tool in @cloud_connection_tools -> validate_required(changeset, [:cloud_connection_id])
      _ -> changeset
    end
  end

  defp possible_categories(:mcp), do: [:integration, :observability, :infrastructure, :coding, :verification]
  defp possible_categories(t), do: categories(t)

  defp categories(:http), do: [:integration]
  defp categories(:datadog), do: [:metrics, :logs, :traces]
  defp categories(:dynatrace), do: [:metrics, :logs, :traces]
  defp categories(:cloudwatch), do: [:metrics, :logs]
  defp categories(:azure), do: [:metrics, :logs]
  defp categories(:newrelic), do: [:metrics, :logs]
  defp categories(:splunk), do: [:logs]
  defp categories(:prometheus), do: [:metrics]
  defp categories(:loki), do: [:logs]
  defp categories(:victoria_logs), do: [:logs]
  defp categories(:elastic), do: [:logs]
  defp categories(:opensearch), do: [:logs]
  defp categories(:tempo), do: [:traces]
  defp categories(:jaeger), do: [:traces]
  defp categories(:sentry), do: [:error_tracking]
  defp categories(:github), do: [:scm]
  defp categories(:linear), do: [:ticketing]
  defp categories(:slack), do: [:chat]
  defp categories(:pagerduty), do: [:integration]
  defp categories(:teams), do: [:chat]
  defp categories(:atlassian), do: [:ticketing]
  defp categories(:jira), do: [:ticketing]
  defp categories(:jira_datacenter), do: [:ticketing]
  defp categories(:service_now), do: [:ticketing]
  defp categories(:cloud), do: [:infrastructure]
  defp categories(:exa), do: [:search]
  defp categories(:gitlab), do: [:scm]
  defp categories(:bitbucket), do: [:scm]
  defp categories(:bitbucket_datacenter), do: [:scm]
  defp categories(:azure_devops), do: [:scm]
  defp categories(l) when l in [:lambda, :cloud_run, :azure_function], do: [:function]
  defp categories(_), do: [:integration]

  defp configuration_changeset(model, attrs) do
    model
    |> cast(attrs, [])
    |> cast_embed(:http, with: &http_configuration_changeset/2)
    |> cast_embed(:elastic, with: &elastic_configuration_changeset/2)
    |> cast_embed(:opensearch, with: &opensearch_configuration_changeset/2)
    |> cast_embed(:prometheus, with: &prom_configuration_changeset/2)
    |> cast_embed(:loki, with: &loki_configuration_changeset/2)
    |> cast_embed(:victoria_logs, with: &victoria_logs_configuration_changeset/2)
    |> cast_embed(:splunk, with: &splunk_configuration_changeset/2)
    |> cast_embed(:tempo, with: &tempo_configuration_changeset/2)
    |> cast_embed(:jaeger, with: &jaeger_configuration_changeset/2)
    |> cast_embed(:datadog, with: &datadog_configuration_changeset/2)
    |> cast_embed(:dynatrace, with: &dynatrace_configuration_changeset/2)
    |> cast_embed(:cloudwatch, with: &cloudwatch_configuration_changeset/2)
    |> cast_embed(:azure, with: &azure_configuration_changeset/2)
    |> cast_embed(:sentry, with: &sentry_configuration_changeset/2)
    |> cast_embed(:github, with: &github_configuration_changeset/2)
    |> cast_embed(:linear, with: &linear_configuration_changeset/2)
    |> cast_embed(:slack, with: &slack_configuration_changeset/2)
    |> cast_embed(:pagerduty, with: &pagerduty_configuration_changeset/2)
    |> cast_embed(:teams, with: &teams_configuration_changeset/2)
    |> cast_embed(:atlassian, with: &atlassian_configuration_changeset/2)
    |> cast_embed(:jira, with: &jira_configuration_changeset/2)
    |> cast_embed(:jira_datacenter, with: &jira_datacenter_configuration_changeset/2)
    |> cast_embed(:service_now, with: &service_now_configuration_changeset/2)
    |> cast_embed(:exa, with: &exa_configuration_changeset/2)
    |> cast_embed(:gitlab, with: &gitlab_configuration_changeset/2)
    |> cast_embed(:bitbucket, with: &bitbucket_configuration_changeset/2)
    |> cast_embed(:bitbucket_datacenter, with: &bitbucket_datacenter_configuration_changeset/2)
    |> cast_embed(:azure_devops, with: &azure_devops_configuration_changeset/2)
    |> cast_embed(:docker, with: &docker_configuration_changeset/2)
    |> cast_embed(:lambda, with: &lambda_configuration_changeset/2)
    |> cast_embed(:cloud_run, with: &cloud_run_configuration_changeset/2)
    |> cast_embed(:azure_function, with: &azure_function_configuration_changeset/2)
  end

  defp http_configuration_changeset(model, attrs) do
    model
    |> cast(restore_secret_headers(attrs, model), ~w(url method body input_schema function)a)
    |> cast_embed(:headers, with: &header_changeset/2)
    |> validate_input_schema()
    |> validate_required([:url, :method, :input_schema])
  end

  defp lambda_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(lambda_arn description input_schema)a)
    |> validate_input_schema()
    |> validate_required([:lambda_arn, :description, :input_schema])
  end

  defp cloud_run_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(identifier description input_schema)a)
    |> validate_input_schema()
    |> validate_required([:identifier, :description, :input_schema])
  end

  defp azure_function_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(identifier description input_schema)a)
    |> validate_input_schema()
    |> validate_required([:identifier, :description, :input_schema])
  end

  defp validate_input_schema(changeset) do
    validate_change(changeset, :input_schema, fn :input_schema, input_schema ->
      case ExJsonSchema.Schema.resolve(input_schema) do
        %ExJsonSchema.Schema.Root{} -> []
        {:error, errors} -> [input_schema: "is not a valid JSON schema: #{inspect(errors)}"]
      end
    end)
  end

  defp prom_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url token tenant_id username password aws_sigv4 aws_access_key_id aws_secret_access_key aws_region)a)
    |> validate_required([:url])
  end

  defp loki_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url token tenant_id username password)a)
    |> validate_required([:url])
  end

  defp victoria_logs_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url token username password account_id project_id)a)
    |> validate_required([:url])
  end

  defp tempo_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url token tenant_id username password)a)
    |> validate_required([:url])
  end

  defp datadog_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(site api_key app_key)a)
    |> validate_required([:api_key])
  end

  defp jaeger_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url token username password)a)
    |> validate_required([:url])
  end

  defp dynatrace_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url platform_token)a)
    |> validate_required([:url, :platform_token])
  end

  defp cloudwatch_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(region log_group_names access_key_id secret_access_key role_arn external_id role_session_name)a)
    |> then(fn cs ->
      case {get_field(cs, :access_key_id), get_field(cs, :secret_access_key)} do
        {"", _} -> add_error(cs, :access_key_id, "must be set with secret_access_key")
        {_, ""} -> add_error(cs, :secret_access_key, "must be set with access_key_id")
        {nil, nil} -> cs
        {id, secret} when is_binary(id) and id != "" and is_binary(secret) and secret != "" -> cs
        {nil, _} -> add_error(cs, :access_key_id, "must be set with secret_access_key")
        {_, nil} -> add_error(cs, :secret_access_key, "must be set with access_key_id")
        _ -> cs
      end
    end)
    |> validate_required([:region])
  end

  defp azure_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(subscription_id tenant_id client_id client_secret prometheus_url)a)
    |> validate_required([:subscription_id, :tenant_id, :client_id, :client_secret])
  end

  defp splunk_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url token token_type username password)a)
    |> then(fn cs ->
      case {get_field(cs, :token), get_field(cs, :username), get_field(cs, :password)} do
        {token, _, _} when is_binary(token) and token != "" -> cs
        {_, user, pass} when is_binary(user) and user != "" and is_binary(pass) and pass != "" -> cs
        _ -> add_error(cs, :token, "either token or username/password must be set")
      end
    end)
    |> validate_required([:url])
  end

  defp elastic_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url username password index)a)
    |> validate_required([:url, :username, :password, :index])
  end

  defp opensearch_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(host index aws_access_key_id aws_secret_access_key aws_region assume_role_arn use_pod_identity)a)
    |> validate_required([:host, :index])
    |> validate_opensearch_creds()
  end

  defp validate_opensearch_creds(changeset) do
    case get_field(changeset, :use_pod_identity) do
      true -> changeset
      false -> validate_required(changeset, [:aws_access_key_id, :aws_secret_access_key], message: "aws_access_key_id and aws_secret_access_key are required when pod identity is disabled")
    end
  end

  defp sentry_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url access_token path agent_mode)a)
    |> validate_required([:access_token])
  end

  defp linear_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(access_token)a)
    |> validate_required([:access_token])
  end

  defp slack_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(bot_token)a)
    |> validate_required([:bot_token])
  end

  defp pagerduty_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(api_token)a)
    |> validate_required([:api_token])
  end

  defp teams_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(client_id client_secret tenant_id)a)
    |> validate_required([:client_id, :client_secret, :tenant_id])
  end

  defp atlassian_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(service_account api_token email)a)
    |> then(fn cs ->
      case get_field(cs, :service_account) do
        sa when is_binary(sa) -> cs
        _ -> validate_required(cs, [:api_token, :email])
      end
    end)
  end

  defp jira_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url api_token email)a)
    |> validate_required([:url, :api_token, :email])
  end

  defp jira_datacenter_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url api_token)a)
    |> validate_required([:url])
  end

  defp validate_jira_datacenter_auth(changeset) do
    with :jira_datacenter <- get_field(changeset, :tool),
         %{jira_datacenter: jira} <- get_field(changeset, :configuration),
         false <- present?(jira && jira.api_token),
         false <- oauth_configured?(get_field(changeset, :oauth)) do
      add_error(changeset, :configuration, "jira data center requires an API token or OAuth token exchange")
    else
      _ -> changeset
    end
  end

  defp service_now_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url username password)a)
    |> validate_required([:url])
  end

  defp validate_service_now_auth(changeset) do
    with :service_now <- get_field(changeset, :tool),
         %{service_now: sn} <- get_field(changeset, :configuration),
         false <- present?(sn && sn.username) and present?(sn && sn.password),
         false <- oauth_configured?(get_field(changeset, :oauth)) do
      add_error(changeset, :configuration, "servicenow requires a username and password or OAuth token exchange")
    else
      _ -> changeset
    end
  end

  defp oauth_configured?(%TokenExchange{enabled: enabled}) when enabled != false, do: true
  defp oauth_configured?(_), do: false

  defp present?(value), do: is_binary(value) and String.trim(value) != ""

  defp github_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url access_token toolset app_id installation_id private_key)a)
    |> maybe_validate_app_auth()
  end

  defp gitlab_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url token)a)
    |> validate_required([:token])
  end

  defp bitbucket_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url token)a)
    |> validate_required([:token])
  end

  defp bitbucket_datacenter_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url token)a)
    |> validate_required([:url, :token])
  end

  defp azure_devops_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url token)a)
    |> validate_required([:token])
  end

  defp docker_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(url provider)a)
    |> cast_embed(:auth)
  end

  defp maybe_validate_app_auth(changeset) do
    case get_field(changeset, :app_id) do
      app_id when is_binary(app_id) ->
        validate_required(changeset, [:installation_id, :private_key])
        |> validate_private_key(:private_key)

      _ -> validate_required(changeset, [:access_token])
    end
  end

  defp header_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(name value secret)a)
    |> validate_required([:name, :value])
    |> validate_exclusion(:value, [@obfuscated_header_value], message: "is hidden, enter the header's value again")
    |> encrypt_header_value()
  end

  defp encrypt_header_value(%Ecto.Changeset{valid?: true} = cs) do
    case secret_header?(%{secret: get_field(cs, :secret)}) do
      true -> cs |> put_change(:value_secret, get_field(cs, :value)) |> put_change(:value, nil)
      false -> put_change(cs, :value_secret, nil)
    end
  end
  defp encrypt_header_value(cs), do: cs

  @doc "The value an http header is sent with, wherever it's stored, see `encrypt_header_value/1`"
  def header_value(%{value_secret: v}) when is_binary(v), do: v
  def header_value(%{value: v}), do: v

  @doc "The value graphql returns in place of a secret header's, see `secret_header?/1`"
  def obfuscated_header_value, do: @obfuscated_header_value

  @doc "Whether an http header's value is hidden over graphql, which it is unless it's explicitly not secret"
  def secret_header?(%{secret: false}), do: false
  def secret_header?(_), do: true

  # secret headers come back from graphql obfuscated, so an edit that sends that (or no value) back for a secret header
  # keeps its stored value: the nth header of a name sent back takes the nth stored secret value of that name, so
  # repeated headers keep their own values
  defp restore_secret_headers(%{} = attrs, %{headers: [_ | _] = existing}) do
    secrets = existing |> Enum.filter(&secret_header?/1) |> Enum.group_by(& &1.name, &header_value/1)
    Map.new(attrs, fn
      {k, [_ | _] = headers} when k in [:headers, "headers"] ->
        {headers, _} = Enum.map_reduce(headers, secrets, &restore_header/2)
        {k, headers}
      kv -> kv
    end)
  end
  defp restore_secret_headers(attrs, _), do: attrs

  defp restore_header(%{} = header, secrets) do
    {name_key, value_key} = if Map.has_key?(header, "name"), do: {"name", "value"}, else: {:name, :value}
    name = Map.get(header, name_key)
    case {Map.get(header, value_key), Map.get(secrets, name, [])} do
      {value, [previous | rest]} when value in [nil, @obfuscated_header_value] ->
        {Map.put(header, value_key, previous), Map.put(secrets, name, rest)}
      {_, [_ | rest]} -> {header, Map.put(secrets, name, rest)}
      _ -> {header, secrets}
    end
  end
  defp restore_header(header, secrets), do: {header, secrets}

  defp oauth_token_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(access_token refresh_token expiry scopes)a)
    |> validate_required([:access_token, :refresh_token, :expiry])
  end

  defp exa_configuration_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(api_key)a)
    |> put_new_change(:api_key, fn -> Console.conf(:exa_api_key) end)
  end
end
