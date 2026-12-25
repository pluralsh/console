defmodule Console.GraphQl.Deployments.Workbench do
  use Console.GraphQl.Schema.Base
  alias Console.GraphQl.Resolvers.{Deployments, User}

  ecto_enum :workbench_tool_type, Console.Schema.WorkbenchTool.Tool
  ecto_enum :workbench_tool_category, Console.Schema.WorkbenchTool.Category
  ecto_enum :workbench_tool_http_method, Console.Schema.WorkbenchTool.HttpMethod
  ecto_enum :splunk_token_type, Console.Schema.WorkbenchTool.SplunkTokenType
  ecto_enum :workbench_job_status, Console.Schema.WorkbenchJob.Status
  ecto_enum :workbench_job_activity_status, Console.Schema.WorkbenchJobActivity.Status
  ecto_enum :workbench_job_activity_type, Console.Schema.WorkbenchJobActivity.Type
  ecto_enum :workbench_job_result_todo_status, Console.Schema.WorkbenchJobResult.TodoStatus
  ecto_enum :workbench_canvas_block_type, Console.Schema.WorkbenchJobResult.CanvasBlock.Type
  ecto_enum :workbench_skill_subagent, Console.Schema.WorkbenchSkill.Subagent
  ecto_enum :workbench_chatbot_message_behavior, Console.Schema.WorkbenchChatbot.MessageBehavior
  ecto_enum :workbench_mcp_approval_status, Console.Schema.WorkbenchMcpApproval.Status
  ecto_enum :workbench_mcp_approval_delivery, Console.Schema.WorkbenchMcpApproval.Delivery
  ecto_enum :workbench_budget_unit, Console.Schema.Workbench.BudgetUnit

  enum :workbench_job_pr_state do
    value :open
    value :merged
    value :closed
    value :none, description: "jobs without any pull requests"
  end

  enum :workbench_sort do
    value :name
    value :inserted_at
    value :updated_at
    value :favorited
  end

  enum :eval_results_period do
    value :day
    value :week
    value :month
  end

  enum :workbench_file_kind do
    value :file
    value :directory
  end

  input_object :workbench_job_attributes do
    field :prompt,  :string, description: "the prompt for this job"
    field :flow_id, :id, description: "the flow this job is associated with"
    field :modes,   :workbench_job_modes_attributes, description: "mode-specific options for this job"
    field :attachments, list_of(:upload), description: "files to attach to the prompt, which are uploaded to the workbench filesystem"
    field :elevation_id, :id, description: "the id of a live temporary credential request of yours to run this job under, with its group's console access (and kubernetes access on its cluster) until it ends"
  end

  input_object :workbench_job_modes_attributes do
    field :plan,         :boolean, description: "whether planning mode is enabled for this job"
    field :verification, :boolean, description: "whether verification mode is enabled for this job"
    field :model,        :workbench_job_model_attributes, description: "model override for this job"
    field :coding,       :workbench_job_coding_modes_attributes, description: "coding mode options for this job"
    field :budget,       :workbench_job_budget_attributes, description: "budget limits for this job"
    field :kubernetes,   :workbench_job_kubernetes_modes_attributes, description: "kubernetes action options for this job"
    field :filesystem,   :workbench_job_filesystem_modes_attributes, description: "what agents may do to the workbench filesystem"
  end

  input_object :workbench_job_filesystem_modes_attributes do
    field :update, :boolean, description: "whether agents may create, overwrite, append to, move or rename files (default true)"
    field :delete, :boolean, description: "whether agents may delete files and directories (default false)"
  end

  input_object :workbench_job_model_attributes do
    field :provider, non_null(:ai_provider), description: "the ai provider for this job"
    field :model,    non_null(:string), description: "the model name for this job"
  end

  input_object :workbench_job_coding_modes_attributes do
    field :babysit,  :boolean, description: "whether babysit mode is enabled for coding agent runs"
    field :approval, :boolean, description: "whether coding agent runs require approval before continuing"
    field :review,   :boolean, description: "whether pull request review mode is enabled for coding agent runs"
  end

  input_object :workbench_job_budget_attributes do
    field :cost,   :float, description: "maximum cost budget for this job"
    field :tokens, :integer, description: "maximum token budget for this job"
  end

  input_object :workbench_job_kubernetes_modes_attributes do
    field :update, :boolean, description: "whether kubernetes update actions are enabled"
    field :delete, :boolean, description: "whether kubernetes delete actions are enabled"
    field :exec, :boolean, description: "whether kubernetes exec actions are enabled"
    field :drain, :boolean, description: "whether kubernetes node drain actions are enabled"
    field :exclude_namespaces, list_of(:string), description: "namespaces the agent can never act in"
    field :require_namespaces, list_of(:string), description: "if set, actions are only allowed in these namespaces"
  end

  input_object :workbench_job_update_attributes do
    field :result, :workbench_result_attributes, description: "the result for this job"
  end

  input_object :workbench_result_attributes do
    field :topology, non_null(:string),
      description: "mermaid diagram text for the job result topology (only field clients may set via this mutation)"
  end

  input_object :workbench_attributes do
    field :name,              non_null(:string), description: "the name of the workbench (must be unique)"
    field :description,       :string, description: "the description of the workbench"
    field :system_prompt,     :string, description: "the system prompt for the workbench"
    field :project_id,        :id, description: "the project for this workbench"
    field :repository_id,     :id, description: "the git repository for this workbench"
    field :agent_runtime_id,  :id, description: "the agent runtime for this workbench"
    field :override_bot_user, :boolean, description: "when true on update, sets botUserId to the authenticated user"
    field :configuration,     :workbench_configuration_attributes, description: "workbench configuration"
    field :modes,             :workbench_job_modes_attributes, description: "default mode-specific options for jobs created by this workbench"
    field :budget,            :workbench_budget_attributes, description: "token bucket budget for this workbench"
    field :skills,            :workbench_skills_attributes, description: "skills configuration (ref and files)"
    field :read_bindings,     list_of(:policy_binding_attributes), description: "users who can read and execute this workbench"
    field :write_bindings,    list_of(:policy_binding_attributes), description: "users who can modify this workbench"
    field :tool_associations, list_of(:workbench_tool_association_attributes), description: "tool ids to associate with this workbench"
    field :workbench_skills,  list_of(:workbench_skill_attributes), description: "skills to include with this workbench"
  end

  input_object :workbench_configuration_attributes do
    field :infrastructure, :workbench_infrastructure_attributes, description: "infrastructure capabilities (services, stacks, kubernetes)"
    field :coding,         :workbench_coding_attributes, description: "coding capabilities (mode, repositories, babysitting)"
    field :observability,  :workbench_observability_attributes, description: "observability capabilities (logs, metrics)"
    field :devbox,         :workbench_devbox_config_attributes, description: "limits for devbox instances started from this workbench"
    field :sandbox,        :workbench_sandbox_config_attributes, description: "resource limits for the python sandbox used by this workbench's agents"
  end

  input_object :workbench_sandbox_config_attributes do
    field :memory, :string, description: "memory limit for each sandbox execution as a kubernetes quantity, eg 512Mi (default 250Mi, max 1Gi)"
  end

  input_object :workbench_devbox_config_attributes do
    field :max_snapshots, :integer, description: "the most ready snapshots to keep, the oldest are deleted beyond it"
    field :max_deferral,  :integer, description: "lowers the boxes' maxDeferral (in seconds) for keep-awake requests"
    field :allow_subscription_credentials, :boolean, description: "let users bill devbox agents to their own linked subscriptions instead of the AI proxy (default off)"
  end

  input_object :workbench_infrastructure_attributes do
    field :self_service,    :boolean, description: "enable the self-service subagent for catalog and PR automation workflows"
    field :services,        :boolean, description: "enable services capability"
    field :stacks,          :boolean, description: "enable stacks capability"
    field :kubernetes,      :boolean, description: "enable kubernetes capability"
    field :pod_logs,        :boolean, description: "enable pod logs capability"
    field :vulnerabilities, :boolean, description: "enable vulnerabilities capability"
    field :sentinels,       :boolean, description: "enable sentinels capability"
  end

  input_object :workbench_coding_attributes do
    field :mode,                 :agent_run_mode, description: "the mode of the coding agent (e.g. analyze, write)"
    field :repositories,         list_of(:string), description: "allowed repository identifiers"
    field :enable_babysitting,   :boolean, description: "when true, enables babysitting for the coding agent"
  end

  input_object :workbench_observability_attributes do
    field :logs,    :boolean, description: "enable logs capability"
    field :metrics, :boolean, description: "enable metrics capability"
  end

  input_object :workbench_budget_attributes do
    field :enabled,      :boolean, description: "whether budget tracking is enabled"
    field :maximum,      :float, description: "maximum budget capacity"
    field :min_free,     :float, description: "minimum budget capacity to keep free"
    field :unit,         :workbench_budget_unit, description: "the budget unit"
    field :last,         :float, description: "remaining budget capacity"
    field :last_updated, :datetime, description: "when the budget was last updated"
  end

  input_object :workbench_skills_attributes do
    field :ref,   :git_ref_attributes, description: "git reference for skills"
    field :files, list_of(:string), description: "files to include"
  end

  input_object :workbench_tool_association_attributes do
    field :tool_id, non_null(:id), description: "the workbench tool id to associate"
  end

  input_object :workbench_policy_matches_attributes do
    field :regexes, list_of(:string), description: "regular expressions that select inputs for this policy"
  end

  input_object :workbench_policy_attributes do
    field :policy_id, non_null(:id), description: "the policy to associate with this workbench"
    field :matches, :workbench_policy_matches_attributes, description: "criteria that determine when the policy applies"
  end

  input_object :workbench_policy_update_attributes do
    field :matches, :workbench_policy_matches_attributes, description: "criteria that determine when the policy applies"
  end

  input_object :workbench_cron_attributes do
    field :crontab, :string, description: "cron expression (e.g. */5 * * * *) (required for create)"
    field :prompt,  :string, description: "the prompt to run when the cron triggers"
    field :modes,   :workbench_job_modes_attributes, description: "mode-specific options for jobs created by this cron"
    field :user_id, :id, description: "user this cron runs as; must have read access to the workbench"
  end

  input_object :workbench_prompt_attributes do
    field :title,    :string, description: "display title for the saved prompt"
    field :category, :string, description: "grouping category for the saved prompt"
    field :prompt,   non_null(:string), description: "the saved prompt text"
    field :modes,    :workbench_job_modes_attributes, description: "mode-specific options for jobs created from this prompt"
  end

  input_object :workbench_skill_attributes do
    field :name,        non_null(:string), description: "the saved skill name"
    field :description, :string, description: "the saved skill description"
    field :contents,    non_null(:string), description: "the saved skill contents"
    field :subagents,   list_of(:workbench_skill_subagent), description: "subagent roles this skill applies to"
  end

  input_object :workbench_knowledge_attributes do
    field :name,        non_null(:string), description: "the saved knowledge name"
    field :description, :string, description: "the saved knowledge description"
    field :knowledge,   non_null(:string), description: "the saved knowledge contents"
    field :labels,      list_of(:string), description: "labels associated with this knowledge"
  end

  input_object :workbench_eval_attributes do
    field :conclusion_rules, :string, description: "rules for evaluating job conclusions"
    field :prompt_rules,     :string, description: "rules for evaluating job prompts"
    field :progress_rules,   :string, description: "rules for evaluating job progress"
    field :automation,       :workbench_eval_automation_attributes,
      description: "optional automation for creating skill-update jobs from low-scoring evals"
  end

  input_object :workbench_eval_automation_attributes do
    field :enabled,      :boolean, description: "whether low-scoring evals automatically create skill-update jobs"
    field :max_score,    :integer, description: "exclusive upper grade threshold for triggering a skill-update job (0–10)"
    field :max_skills,   :integer, description: "maximum number of skills the workbench may have when automation creates a new skill"
    field :instructions, :string, description: "optional guidance included in automatically created skill-update jobs"
  end

  input_object :workbench_webhook_matches_attributes do
    field :regex,            :string, description: "regex pattern to match in webhook body"
    field :substring,        :string, description: "substring to match in webhook body"
    field :case_insensitive, :boolean, description: "whether matching is case insensitive"
  end

  input_object :workbench_webhook_attributes do
    field :name,                   :string, description: "unique name for this webhook on the workbench (required for create)"
    field :webhook_id,             :id, description: "observability webhook to receive events (either webhook_id or issue_webhook_id required)"
    field :issue_webhook_id,       :id, description: "issue webhook to receive events (either webhook_id or issue_webhook_id required)"
    field :matches,                :workbench_webhook_matches_attributes, description: "criteria to match incoming webhook payloads"
    field :prompt,                 :string, description: "optional prompt text applied when this webhook matches"
    field :modes,                  :workbench_job_modes_attributes, description: "mode-specific options for jobs created by this webhook"
    field :priority,               :integer, description: "higher values are preferred when multiple webhooks match the same payload"
    field :user_id,                :id, description: "user this webhook runs as; must have read access to the workbench"
    field :override_webhook_user,  :boolean, description: "when true on update, sets userId to the authenticated user"
  end

  input_object :workbench_chatbot_attributes do
    field :chat_connection_id,      :id, description: "chat provider connection id (required for create)"
    field :channel,                 :string, description: "external channel identifier (globally unique)"
    field :prompt,                  :string, description: "optional prompt text applied when this chatbot runs"
    field :modes,                   :workbench_job_modes_attributes, description: "mode-specific options for jobs created by this chatbot"
    field :message_behavior,        :workbench_chatbot_message_behavior, description: "how the chatbot posts responses in the channel"
    field :user_id,                 :id, description: "user this chatbot runs as; must have read access to the workbench"
    field :override_chatbot_user,   :boolean, description: "when true on update, sets userId to the authenticated user"
  end

  input_object :workbench_tool_attributes do
    field :name,                 non_null(:string), description: "the name of the tool (a-z, 0-9, underscores)"
    field :tool,                 non_null(:workbench_tool_type), description: "the type of tool"
    field :categories,           list_of(:workbench_tool_category), description: "categories for the tool"
    field :project_id,           :id, description: "the project for this tool"
    field :mcp_server_id,        :id, description: "the mcp server for this tool"
    field :cloud_connection_id,  :id, description: "the cloud connection for this tool (e.g. infrastructure cloud tools)"
    field :scm_connection_id,    :id, description: "the SCM connection for this tool (e.g. shared Git provider credentials)"
    field :approval,             :boolean, description: "whether this tool requires approval before execution"
    field :oauth,                :oauth_token_exchange_attributes, description: "OAuth2 client credentials token exchange"
    field :read_bindings,        list_of(:policy_binding_attributes), description: "users who can read and execute this tool"
    field :write_bindings,       list_of(:policy_binding_attributes), description: "users who can modify this tool"
    field :configuration,        :workbench_tool_configuration_attributes, description: "tool configuration (e.g. http)"
  end

  input_object :workbench_tool_configuration_attributes do
    field :http,                 :workbench_tool_http_configuration_attributes, description: "http tool configuration"
    field :elastic,              :workbench_tool_elastic_connection_attributes, description: "elasticsearch connection (logs)"
    field :opensearch,           :workbench_tool_opensearch_connection_attributes, description: "aws opensearch connection (logs)"
    field :prometheus,           :workbench_tool_prometheus_connection_attributes, description: "prometheus connection (metrics)"
    field :loki,                 :workbench_tool_loki_connection_attributes, description: "loki connection (logs)"
    field :victoria_logs,        :workbench_tool_victoria_logs_connection_attributes, description: "victoria logs connection (logs)"
    field :splunk,               :workbench_tool_splunk_connection_attributes, description: "splunk connection (logs)"
    field :tempo,                :workbench_tool_tempo_connection_attributes, description: "tempo connection (traces)"
    field :jaeger,               :workbench_tool_jaeger_connection_attributes, description: "jaeger connection (traces)"
    field :datadog,              :workbench_tool_datadog_connection_attributes, description: "datadog connection (metrics, logs)"
    field :dynatrace,            :workbench_tool_dynatrace_connection_attributes, description: "dynatrace connection (metrics, logs, traces)"
    field :cloudwatch,           :workbench_tool_cloudwatch_connection_attributes, description: "cloudwatch connection (metrics, logs)"
    field :azure,                :workbench_tool_azure_connection_attributes, description: "azure monitor connection (metrics)"
    field :sentry,               :workbench_tool_sentry_connection_attributes, description: "sentry connection (error tracking)"
    field :linear,               :workbench_tool_linear_connection_attributes, description: "linear connection (ticketing)"
    field :slack,                :workbench_tool_slack_connection_attributes, description: "slack connection (integration)"
    field :pagerduty,            :workbench_tool_pagerduty_connection_attributes, description: "pagerduty connection (integration)"
    field :teams,                :workbench_tool_teams_connection_attributes, description: "microsoft teams / graph connection (integration)"
    field :atlassian,            :workbench_tool_atlassian_connection_attributes, description: "atlassian/jira connection (ticketing)"
    field :jira,                 :workbench_tool_jira_connection_attributes, description: "jira cloud connection (ticketing)"
    field :jira_datacenter,      :workbench_tool_jira_datacenter_connection_attributes, description: "jira data center connection (ticketing)"
    field :service_now,          :workbench_tool_service_now_connection_attributes, description: "servicenow connection (ticketing)"
    field :exa,                  :workbench_tool_exa_connection_attributes, description: "exa connection (search)"
    field :github,               :workbench_tool_github_connection_attributes, description: "github connection (integration)"
    field :gitlab,               :workbench_tool_gitlab_connection_attributes, description: "gitlab connection (scm)"
    field :bitbucket,            :workbench_tool_bitbucket_connection_attributes, description: "bitbucket cloud connection (scm)"
    field :lambda,               :workbench_tool_lambda_connection_attributes, description: "aws lambda function configuration"
    field :cloud_run,            :workbench_tool_cloud_run_connection_attributes, description: "google cloud run service configuration"
    field :azure_function,       :workbench_tool_azure_function_connection_attributes, description: "azure function configuration"
    field :bitbucket_datacenter, :workbench_tool_bitbucket_datacenter_connection_attributes, description: "bitbucket data center connection (scm)"
    field :azure_devops,         :workbench_tool_azure_devops_connection_attributes, description: "azure devops connection (scm)"
    field :docker,               :workbench_tool_docker_connection_attributes, description: "docker/OCI registry connection"
  end

  input_object :workbench_tool_elastic_connection_attributes do
    field :url,      non_null(:string), description: "elasticsearch base url"
    field :username, non_null(:string), description: "basic auth username"
    field :password, :string, description: "basic auth password"
    field :index,    non_null(:string), description: "elasticsearch index"
  end

  input_object :workbench_tool_opensearch_connection_attributes do
    field :host,                  non_null(:string), description: "aws opensearch endpoint"
    field :index,                 non_null(:string), description: "opensearch index"
    field :aws_access_key_id,     :string, description: "AWS access key id for SigV4 authentication"
    field :aws_secret_access_key, :string, description: "AWS secret access key for SigV4 authentication"
    field :aws_region,            :string, description: "AWS region for SigV4 authentication"
    field :assume_role_arn,       :string, description: "optional IAM role ARN to assume before signing OpenSearch requests"
    field :use_pod_identity,      :boolean, description: "whether to use pod identity (IRSA/Workload Identity) for AWS authentication instead of static credentials"
  end

  input_object :workbench_tool_prometheus_connection_attributes do
    field :url,                   non_null(:string), description: "prometheus base url"
    field :token,                 :string, description: "bearer token or api key"
    field :username,              :string, description: "basic auth username"
    field :password,              :string, description: "basic auth password"
    field :tenant_id,             :string, description: "optional tenant id (e.g. for Mimir)"
    field :aws_sigv4,             :boolean, description: "whether to sign requests with AWS SigV4"
    field :aws_access_key_id,     :string, description: "AWS access key id for SigV4 authentication"
    field :aws_secret_access_key, :string, description: "AWS secret access key for SigV4 authentication"
    field :aws_region,            :string, description: "AWS region for SigV4 authentication"
  end

  input_object :workbench_tool_loki_connection_attributes do
    field :url,       non_null(:string), description: "loki base url"
    field :token,     :string, description: "bearer token or api key"
    field :username,  :string, description: "basic auth username"
    field :password,  :string, description: "basic auth password"
    field :tenant_id, :string, description: "optional tenant id"
  end

  input_object :workbench_tool_victoria_logs_connection_attributes do
    field :url,        non_null(:string), description: "victoria logs base url"
    field :token,      :string, description: "bearer token or api key"
    field :username,   :string, description: "basic auth username"
    field :password,   :string, description: "basic auth password"
    field :account_id, :string, description: "optional AccountID tenant header"
    field :project_id, :string, description: "optional ProjectID tenant header"
  end

  input_object :workbench_tool_tempo_connection_attributes do
    field :url,       non_null(:string), description: "tempo base url"
    field :token,     :string, description: "bearer token or api key"
    field :username,  :string, description: "basic auth username"
    field :password,  :string, description: "basic auth password"
    field :tenant_id, :string, description: "optional tenant id"
  end

  input_object :workbench_tool_jaeger_connection_attributes do
    field :url,      non_null(:string), description: "jaeger base url"
    field :token,    :string, description: "bearer token"
    field :username, :string, description: "basic auth username"
    field :password, :string, description: "basic auth password"
  end

  input_object :workbench_tool_splunk_connection_attributes do
    field :url,        non_null(:string), description: "splunk base url"
    field :token,      :string, description: "splunk authentication token"
    field :token_type, :splunk_token_type, default_value: :bearer, description: "authorization realm for token authentication"
    field :username,   :string, description: "basic auth username"
    field :password,   :string, description: "basic auth password"
  end

  input_object :workbench_tool_datadog_connection_attributes do
    field :site,    :string, description: "datadog site (e.g. datadoghq.com)"
    field :api_key, :string, description: "datadog API key"
    field :app_key, :string, description: "datadog application key"
  end

  input_object :workbench_tool_dynatrace_connection_attributes do
    field :url,            non_null(:string), description: "dynatrace base url"
    field :platform_token, non_null(:string), description: "dynatrace platform token"
  end

  input_object :workbench_tool_cloudwatch_connection_attributes do
    field :region,            non_null(:string), description: "aws region (e.g. us-east-1)"
    field :log_group_names,   list_of(:string), description: "optional default log groups for CloudWatch Logs Insights"
    field :access_key_id,     :string, description: "optional static AWS access key id"
    field :secret_access_key, :string, description: "optional static AWS secret access key"
    field :role_arn,          :string, description: "optional IAM role ARN to assume"
    field :external_id,       :string, description: "optional external id for assume role"
    field :role_session_name, :string, description: "optional role session name for assume role"
  end

  input_object :workbench_tool_azure_connection_attributes do
    field :subscription_id, non_null(:string), description: "azure subscription id"
    field :tenant_id,       non_null(:string), description: "azure tenant id"
    field :client_id,       non_null(:string), description: "azure client id"
    field :client_secret,   non_null(:string), description: "azure client secret"
    field :prometheus_url,  :string, description: "Optional azure managed prometheus url if you wish to use it for metrics"
  end

  input_object :workbench_tool_sentry_connection_attributes do
    field :url, :string,
      description: "optional Sentry API host (defaults to https://sentry.io; set for self-hosted)"

    field :access_token, :string,
      description: "Sentry user auth token or internal integration token (encrypted at rest)"
  end

  input_object :workbench_tool_linear_connection_attributes do
    field :access_token, :string, description: "linear API access token"
  end

  input_object :workbench_tool_slack_connection_attributes do
    field :bot_token, :string, description: "slack bot user OAuth token (xoxb-...) for MCP"
  end

  input_object :workbench_tool_pagerduty_connection_attributes do
    field :api_token, :string, description: "pagerduty REST API key (Token token=...)"
  end

  input_object :workbench_tool_teams_connection_attributes do
    field :client_id,     non_null(:string), description: "microsoft entra application (client) id"
    field :client_secret, non_null(:string), description: "microsoft entra client secret"
    field :tenant_id,     non_null(:string), description: "microsoft entra tenant (directory) id"
  end

  input_object :workbench_tool_atlassian_connection_attributes do
    field :service_account, :string, description: "encrypted service account JSON (alternative to api_token + email)"
    field :api_token,       :string, description: "atlassian API token (required if not using service_account)"
    field :email,           :string, description: "atlassian account email (required if not using service_account)"
  end

  input_object :workbench_tool_jira_connection_attributes do
    field :url,       non_null(:string), description: "jira cloud site URL (for example, https://example.atlassian.net)"
    field :api_token, non_null(:string), description: "atlassian API token"
    field :email,     non_null(:string), description: "atlassian account email"
  end

  input_object :workbench_tool_jira_datacenter_connection_attributes do
    field :url,       non_null(:string), description: "jira data center base URL"
    field :api_token, :string, description: "jira data center personal access token"
  end

  input_object :workbench_tool_service_now_connection_attributes do
    field :url,      non_null(:string), description: "servicenow instance URL (for example, https://example.service-now.com)"
    field :username, :string, description: "servicenow user for basic auth (required if not using OAuth token exchange)"
    field :password, :string, description: "servicenow password for basic auth (required if not using OAuth token exchange)"
  end

  input_object :workbench_tool_exa_connection_attributes do
    field :api_key, :string, description: "exa API key"
  end

  input_object :workbench_tool_github_connection_attributes do
    field :url,          :string,
      description: "optional GitHub REST API base URL (defaults to https://api.github.com/; set for GitHub Enterprise Server)"
    field :access_token, :string,
      description: "optional GitHub personal access token or fine-grained token (omit when using GitHub App credentials)"
    field :toolset,      :string,
      description: "optional native tool subset: issues, pull_requests, repos, security, default/all, or omit for all tools"
    field :app_id,           :string,
      description: "GitHub App ID (use with installation_id and private_key instead of access_token)"
    field :installation_id, :string, description: "GitHub App installation ID for this organization or account"
    field :private_key,      :string,
      description: "PEM private key for the GitHub App (encrypted at rest); alternative to access_token"
  end

  input_object :workbench_tool_gitlab_connection_attributes do
    field :url,   :string, description: "optional GitLab API base URL (defaults to https://gitlab.com when omitted)"
    field :token, :string, description: "GitLab personal access token or project/group token (encrypted at rest)"
  end

  input_object :workbench_tool_bitbucket_connection_attributes do
    field :url,   :string, description: "optional Bitbucket Cloud API base URL"
    field :token, :string, description: "Bitbucket app password or access token (encrypted at rest)"
  end

  input_object :workbench_tool_bitbucket_datacenter_connection_attributes do
    field :url,   non_null(:string), description: "Bitbucket Data Center REST API base URL"
    field :token, :string, description: "HTTP access token or personal access token (encrypted at rest)"
  end

  input_object :workbench_tool_azure_devops_connection_attributes do
    field :url, :string,
      description:
        "Optional REST API root (defaults to https://dev.azure.com). Use https://dev.azure.com/{organization} to bake the org into the URL, or an on-premises root such as https://server/tfs/Collection."

    field :token, :string, description: "Azure DevOps personal access token (PAT; encrypted at rest)"
  end

  input_object :workbench_tool_docker_connection_attributes do
    field :url, :string,
      description:
        "Registry host or base URL (defaults to registry-1.docker.io). Repository slugs are provided to individual tools."

    field :provider, :helm_auth_provider,
      description: "registry authentication provider: basic, bearer, aws, azure, or gcp"

    field :auth, :helm_auth_attributes,
      description: "registry authentication credentials and optional proxy; secrets are encrypted at rest"
  end

  input_object :workbench_tool_http_configuration_attributes do
    field :url,          non_null(:string), description: "the request url"
    field :method,       non_null(:workbench_tool_http_method), description: "the http method"
    field :function,     :boolean,
      description: "when true, exposes this HTTP tool as a workbench action; execution may require approval when tool approval is enabled"
    field :headers,      list_of(:workbench_tool_http_header_attributes), description: "request headers"
    field :body,         :string, description: "request body"
    field :input_schema, :json, description: "JSON schema for the tool input"
  end

  input_object :workbench_tool_lambda_connection_attributes do
    field :lambda_arn,   non_null(:string), description: "AWS Lambda function ARN"
    field :description,  non_null(:string), description: "description of the function exposed to the agent"
    field :input_schema, :json, description: "JSON schema for the tool input"
  end

  input_object :workbench_tool_cloud_run_connection_attributes do
    field :identifier,   non_null(:string), description: "Cloud Run service identifier"
    field :description,  non_null(:string), description: "description of the function exposed to the agent"
    field :input_schema, :json, description: "JSON schema for the tool input"
  end

  input_object :workbench_tool_azure_function_connection_attributes do
    field :identifier,   non_null(:string), description: "Azure Function identifier"
    field :description,  non_null(:string), description: "description of the function exposed to the agent"
    field :input_schema, :json, description: "JSON schema for the tool input"
  end

  input_object :workbench_tool_http_header_attributes do
    field :name,   :string
    field :value,  :string, description: "the header's value, a secret header sent back with its obfuscated value (or none) keeps the one it had"
    field :secret, :boolean, description: "whether the value is hidden over graphql, defaults to true"
  end

  input_object :workbench_message_attributes do
    field :prompt,      non_null(:string), description: "the prompt for the message"
    field :attachments, list_of(:upload), description: "files to attach to the prompt, which are uploaded to the workbench filesystem"
  end

  input_object :queued_prompt_attributes do
    field :prompt,       non_null(:string), description: "the prompt to send when dequeued"
    field :dequeable_at, non_null(:datetime), description: "when this prompt becomes eligible to dequeue"
    field :modes,        :workbench_job_modes_attributes, description: "mode-specific overrides to apply when this prompt is dequeued"
    field :attachments,  list_of(:upload), description: "files to attach to the prompt, which are uploaded to the workbench filesystem immediately"
  end

  object :workbench_job_counts do
    field :statuses,      list_of(:workbench_job_count_by_status)
    field :pull_requests, list_of(:workbench_job_count_by_pr_state), description: "jobs with at least one pull request in each state (a job can count towards several)"
  end

  object :workbench_job_count_by_status do
    field :status, non_null(:workbench_job_status)
    field :count,  non_null(:integer)
  end

  object :workbench_job_count_by_pr_state do
    field :state, non_null(:workbench_job_pr_state)
    field :count, non_null(:integer)
  end

  object :queued_prompt_summary do
    field :ready_count,   non_null(:integer), description: "unconsumed prompts that are eligible to dequeue"
    field :pending_count, non_null(:integer), description: "unconsumed prompts waiting for dequeable_at"
    field :next_at,       :datetime, description: "earliest future dequeable_at among pending prompts"
  end

  object :workbench_file do
    field :path,        non_null(:string), description: "absolute path of this file within the workbench filesystem"
    field :name,        non_null(:string), description: "the base name of this file"
    field :kind,        non_null(:workbench_file_kind)
    field :size,        :integer, description: "size in bytes (only populated when the file is fetched directly)"
    field :modified_at, :datetime, description: "last modification time (only populated when the file is fetched directly)"

    field :sandbox_path, non_null(:string),
      description: "where this file is located within the agent's python sandbox",
      resolve: fn %{path: path}, _, _ -> {:ok, Console.Deployments.WorkbenchFiles.sandbox_path(path)} end

    field :download_url, :string,
      description: "a short-lived, pre-signed url to download this file, supporting range requests",
      resolve: &Deployments.workbench_file_download_url/3
  end

  object :attachment do
    field :id,       non_null(:id)
    field :filename, non_null(:string), description: "the name of the uploaded file"
    field :filetype, :string, description: "the media type of the uploaded file"
    field :path,     non_null(:string), description: "where this file is stored in the workbench filesystem"
    field :size,     :integer, description: "size in bytes"

    field :download_url, :string,
      description: "a short-lived, pre-signed url to download this file",
      resolve: &Deployments.attachment_download_url/3

    timestamps()
  end

  object :workbench_grep_line do
    field :line_number, non_null(:integer)
    field :text,        non_null(:string)
  end

  object :workbench_grep_match do
    field :path,        non_null(:string), description: "the file containing this match"
    field :line_number, non_null(:integer)
    field :line,        non_null(:string)
    field :before,      list_of(:workbench_grep_line), description: "context lines preceding the match"
    field :after,       list_of(:workbench_grep_line), description: "context lines following the match"
  end

  object :workbench do
    field :id,            non_null(:string), description: "the id of the workbench"
    field :name,          non_null(:string), description: "the name of the workbench"
    field :description,   :string, description: "the description of the workbench"
    field :system_prompt, :string, description: "the system prompt for the workbench"
    field :configuration, :workbench_configuration, description: "workbench configuration"
    field :modes,         :workbench_job_modes, description: "default mode-specific options for jobs created by this workbench"
    field :budget,        :workbench_budget, description: "token bucket budget for this workbench"
    field :skills,        :workbench_skills, description: "skills configuration"

    field :project,       :project,                  resolve: dataloader(Deployments), description: "the project of this workbench"
    field :repository,    :git_repository,           resolve: dataloader(Deployments), description: "the git repository for this workbench"
    field :agent_runtime, :agent_runtime,            resolve: dataloader(Deployments), description: "the agent runtime for this workbench"
    field :bot_user,      :user,                     resolve: dataloader(User), description: "the service account user used for automated workbench agent runs"
    field :tools, list_of(:workbench_tool), description: "tools associated with this workbench" do
      middleware Nested, check: true, msg: "workbench tools cannot be fetched through a policy"
      resolve dataloader(Deployments)
    end

    field :read_bindings, list_of(:policy_binding),  resolve: dataloader(Deployments), description: "read policy for this service"
    field :write_bindings, list_of(:policy_binding), resolve: dataloader(Deployments), description: "write policy of this service"

    connection field :workbench_policies, node_type: :workbench_policy do
      middleware Nested, check: true, msg: "workbench policies cannot be fetched through a policy"
      resolve &Deployments.list_workbench_policies/3
    end

    field :filesystem_enabled, :boolean,
      description: "whether this workbench has a filesystem, which requires an object store to be configured",
      resolve: fn _, _, _ -> {:ok, Console.Deployments.WorkbenchFiles.enabled?()} end

    field :files, list_of(:workbench_file), description: "the files and directories directly beneath a directory in this workbench's filesystem" do
      middleware Nested, check: true, msg: "workbench files cannot be fetched through a policy"
      arg :path, :string, description: "the directory to list, defaults to the root"

      resolve &Deployments.list_workbench_files/3
    end

    field :file, :workbench_file, description: "a single file or directory in this workbench's filesystem" do
      middleware Nested, check: true, msg: "workbench files cannot be fetched through a policy"
      arg :path, non_null(:string)

      resolve &Deployments.workbench_file/3
    end

    field :file_contents, :string, description: "the text contents of a file, for previewing (use the download url for binary or large files)" do
      middleware Nested, check: true, msg: "workbench files cannot be fetched through a policy"
      arg :path, non_null(:string)

      resolve &Deployments.workbench_file_contents/3
    end

    field :glob_files, list_of(:workbench_file), description: "files matching a glob pattern, supporting `*`, `?`, `**` and `{a,b}`" do
      middleware Nested, check: true, msg: "workbench files cannot be fetched through a policy"
      arg :pattern,     non_null(:string)
      arg :max_results, :integer

      resolve &Deployments.glob_workbench_files/3
    end

    field :grep_files, list_of(:workbench_grep_match), description: "lines matching a regex within a file, directory or glob pattern" do
      middleware Nested, check: true, msg: "workbench files cannot be fetched through a policy"
      arg :pattern,          non_null(:string)
      arg :path,             :string, description: "a file, directory or glob to search, defaults to the root"
      arg :fixed_string,     :boolean, description: "treat the pattern as a literal string"
      arg :case_insensitive, :boolean
      arg :before_context,   :integer
      arg :after_context,    :integer
      arg :max_matches,      :integer

      resolve &Deployments.grep_workbench_files/3
    end

    connection field :runs, node_type: :workbench_job do
      middleware Nested, check: true, msg: "workbench runs cannot be fetched through a policy"
      arg :alert, :boolean, description: "show runs spawned from alerts"
      arg :issue, :boolean, description: "show runs spawned from issues"
      arg :monitor_id, :id, description: "show runs spawned from a specific monitor"
      arg :statuses, list_of(:workbench_job_status), description: "filter runs by status"
      arg :pr_states, list_of(:workbench_job_pr_state), description: "filter runs by the state of their pull requests"
      arg :user_ids, list_of(:id), description: "filter runs by the users who ran them"
      arg :direction, :sort_direction, description: "creation date sort direction"
      arg :q, :string, description: "case-insensitive substring search over job prompts"
      arg :inserted_after, :datetime, description: "only runs created at or after this time"

      resolve &Deployments.list_workbench_runs/3
    end

    field :run_counts, :workbench_job_counts do
      middleware Nested, check: true, msg: "workbench run counts cannot be fetched through a policy"
      arg :q, :string, description: "only count runs whose prompt contains this (case-insensitive)"
      arg :pr_states, list_of(:workbench_job_pr_state), description: "only count runs with pull requests in these states"
      arg :user_ids, list_of(:id), description: "only count runs by these users"
      arg :inserted_after, :datetime, description: "only count runs created at or after this time"

      resolve &Deployments.run_counts/3
    end

    connection field :crons, node_type: :workbench_cron do
      middleware Nested, check: true, msg: "workbench crons cannot be fetched through a policy"
      resolve &Deployments.list_workbench_crons/3
    end

    field :devboxes, list_of(:devbox), description: "the devboxes attached to this workbench" do
      middleware Nested, check: true, msg: "workbench devboxes cannot be fetched through a policy"
      resolve dataloader(Deployments)
    end

    connection field :devbox_instances, node_type: :devbox_instance do
      middleware Nested, check: true, msg: "workbench devbox instances cannot be fetched through a policy"
      arg :statuses,      list_of(:devbox_instance_status), description: "filter instances by status (overrides include_ended)"
      arg :mine,          :boolean, description: "only show instances you started"
      arg :include_ended, :boolean, default_value: false, description: "also list completed, failed and cancelled instances"

      resolve &Deployments.list_workbench_devbox_instances/3
    end

    connection field :devbox_snapshots, node_type: :devbox_snapshot do
      middleware Nested, check: true, msg: "workbench devbox snapshots cannot be fetched through a policy"
      resolve &Deployments.list_workbench_devbox_snapshots/3
    end

    field :devbox_inbox, list_of(:devbox_interaction), description: "pending devbox permission requests and elicitations across this workbench's instances" do
      middleware Nested, check: true, msg: "workbench devbox interactions cannot be fetched through a policy"
      resolve &Deployments.workbench_devbox_inbox/3
    end

    connection field :prompts, node_type: :workbench_prompt do
      middleware Nested, check: true, msg: "workbench prompts cannot be fetched through a policy"
      resolve &Deployments.list_workbench_prompts/3
    end

    connection field :workbench_skills, node_type: :workbench_skill do
      middleware Nested, check: true, msg: "workbench skills cannot be fetched through a policy"
      resolve &Deployments.list_workbench_skills/3
    end

    connection field :workbench_knowledge, node_type: :workbench_knowledge,
      deprecate: "superseded by /knowledge in the workbench filesystem when filesystemEnabled" do
      middleware Nested, check: true, msg: "workbench knowledge cannot be fetched through a policy"
      resolve &Deployments.list_workbench_knowledge/3
    end

    connection field :workbench_dashboards, node_type: :workbench_dashboard do
      middleware Nested, check: true, msg: "workbench dashboards cannot be fetched through a policy"
      arg :q, :string, description: "search dashboards by name"
      resolve &Deployments.list_dashboards/3
    end

    connection field :monitors, node_type: :monitor do
      middleware Nested, check: true, msg: "workbench monitors cannot be fetched through a policy"
      arg :q, :string, description: "search monitors by name"
      resolve &Deployments.list_monitors/3
    end

    field :eval, :workbench_eval, description: "eval configuration for this workbench (at most one; null if none configured)" do
      middleware Nested, check: true, msg: "workbench eval configuration cannot be fetched through a policy"
      resolve dataloader(Deployments)
    end

    connection field :eval_results, node_type: :workbench_eval_result do
      middleware Nested, check: true, msg: "workbench eval results cannot be fetched through a policy"
      resolve &Deployments.list_eval_results/3
    end

    connection field :webhooks, node_type: :workbench_webhook do
      middleware Nested, check: true, msg: "workbench webhooks cannot be fetched through a policy"
      resolve &Deployments.list_workbench_webhooks/3
    end

    connection field :chatbots, node_type: :workbench_chatbot do
      middleware Nested, check: true, msg: "workbench chatbots cannot be fetched through a policy"
      resolve &Deployments.list_workbench_chatbots/3
    end

    connection field :alerts, node_type: :alert do
      middleware Nested, check: true, msg: "workbench alerts cannot be fetched through a policy"
      arg :q, :string, description: "search alerts by title, alertname tag or message"
      arg :types, list_of(:observability_webhook_type), description: "filter alerts by source"
      arg :severities, list_of(:alert_severity), description: "filter alerts by severity"
      arg :sort, :alert_sort, description: "field to sort alerts by (defaults to most recently updated)"
      arg :direction, :sort_direction, description: "sort direction"

      resolve &Deployments.list_alerts/3
    end

    field :alert_counts, :workbench_alert_counts do
      middleware Nested, check: true, msg: "workbench alert counts cannot be fetched through a policy"
      resolve &Deployments.alert_counts/3
    end

    connection field :issues, node_type: :issue do
      middleware Nested, check: true, msg: "workbench issues cannot be fetched through a policy"
      arg :q, :string, description: "search issues by title or external id"
      arg :providers, list_of(:issue_webhook_provider), description: "filter issues by provider"
      arg :statuses, list_of(:issue_status), description: "filter issues by status"
      arg :sort, :issue_sort, description: "field to sort issues by"
      arg :direction, :sort_direction, description: "sort direction"

      resolve &Deployments.list_issues/3
    end

    field :issue_counts, :workbench_issue_counts do
      middleware Nested, check: true, msg: "workbench issue counts cannot be fetched through a policy"
      arg :q, :string, description: "only count issues matching this title or external id search"
      arg :providers, list_of(:issue_webhook_provider), description: "only count issues from these providers"

      resolve &Deployments.issue_counts/3
    end

    @desc "users that have read or write access to this workbench"
    field :users, list_of(:user) do
      middleware Nested, check: true, msg: "workbench users cannot be fetched through a policy"
      resolve &Deployments.accessible_users/3
    end

    field :all_skills, list_of(:unified_workbench_skill) do
      middleware Nested, check: true, msg: "workbench skills cannot be fetched through a policy"
      resolve &Deployments.all_skills/3
    end

    timestamps()
  end

  object :chatbot_message do
    field :id, non_null(:string), description: "the id of this chatbot message record"

    field :message, :string,
      description: "serialized message payload associated with this job (internal format)"

    field :channel, :string, description: "external channel identifier (e.g. Slack channel id)"

    field :chat_connection, :chat_provider_connection,
      resolve: dataloader(Deployments),
      description: "the chat connection this message was routed through"

    field :workbench_job, :workbench_job,
      resolve: dataloader(Deployments),
      description: "the workbench job this message is associated with"

    timestamps()
  end

  object :workbench_job do
    field :id,           non_null(:string), description: "the id of the run"
    field :status,       non_null(:workbench_job_status), description: "the status of the run"
    field :prompt,       :string, description: "the prompt for this run"
    field :started_at,   :datetime, description: "when the run started"
    field :completed_at, :datetime, description: "when the run completed"
    field :error,        :string, description: "error message when the job failed"
    field :flow_id,      :id, description: "the flow this job is associated with"
    field :modes,        :workbench_job_modes, description: "mode-specific options for this job"
    field :usage,        :workbench_job_usage, description: "token and cost usage for this job"

    field :chatbot_message, :chatbot_message,
      resolve: dataloader(Deployments),
      description: "chatbot integration metadata for this job, when present"

    field :workbench,     :workbench, resolve: dataloader(Deployments), description: "the workbench this run belongs to"
    field :url,           non_null(:string), resolve: fn job, _, _ -> {:ok, Console.url("/workbenches/#{job.workbench_id}/jobs/#{job.id}")} end, description: "the console URL for this workbench job"
    field :flow,          :flow, resolve: dataloader(Deployments), description: "the flow this job is associated with"
    field :user,          :user, resolve: dataloader(User), description: "the user who created this run"
    field :result,        :workbench_job_result, resolve: dataloader(Deployments), description: "the result for this job (sideloadable)"
    field :eval_result,   :workbench_eval_result, resolve: dataloader(Deployments), description: "the eval result for this job (sideloadable)"
    field :pull_requests, list_of(:pull_request), resolve: dataloader(Deployments), description: "pull requests associated with this workbench job"
    field :associations,  list_of(:workbench_job_association), resolve: dataloader(Deployments), description: "dashboards and monitors associated with this workbench job"
    field :attachments,   list_of(:attachment), resolve: dataloader(Deployments), description: "files attached to the initial prompt of this job"

    field :alert,           :alert,         resolve: dataloader(Deployments), description: "the alert this run was spawned from"
    field :issue,           :issue,         resolve: dataloader(Deployments), description: "the issue this run was spawned from"
    field :cluster,         :cluster,       resolve: dataloader(Deployments, args: %{readable: true}), description: "the cluster this job was spawned to remediate"
    field :referenced_job,  :workbench_job, resolve: dataloader(Deployments), description: "the original job this job was spawned from (e.g. eval skill jobs) (sideloadable)"

    connection field :activities, node_type: :workbench_job_activity do
      arg :status, :workbench_job_activity_status, description: "filter activities by status"
      arg :type, :workbench_job_activity_type, description: "filter activities by type"

      resolve &Deployments.list_workbench_job_activities/3
    end

    connection field :queued_prompts, node_type: :queued_prompt do
      resolve &Deployments.list_queued_prompts/3
    end

    field :queued_prompt_count, non_null(:integer),
      resolve: &Deployments.queued_prompt_count/3,
      description: "number of unconsumed queued prompts for this job"

    field :queued_prompt_summary, non_null(:queued_prompt_summary),
      resolve: &Deployments.queued_prompt_summary/3,
      description: "ready/pending breakdown for unconsumed queued prompts"

    field :metrics_tool, list_of(:workbench_job_activity_metric) do
      arg :name,      :string, description: "the name of the metrics tool"
      arg :arguments, :json,   description: "the arguments for the metrics tool"

      resolve &Deployments.metrics_tool/3
    end

    field :metrics_series_tool, list_of(:metric_response) do
      arg :name,      :string, description: "the name of the metrics tool"
      arg :arguments, :json,   description: "the arguments for the metrics tool"

      resolve &Deployments.metrics_series_tool/3
    end

    field :logs_tool, list_of(:workbench_job_activity_log) do
      arg :name,      :string, description: "the name of the logs tool"
      arg :arguments, :json,   description: "the arguments for the logs tool"

      resolve &Deployments.logs_tool/3
    end

    field :traces_tool, list_of(:workbench_job_activity_trace) do
      arg :name,      :string, description: "the name of the traces tool"
      arg :arguments, :json,   description: "the arguments for the traces tool"

      resolve &Deployments.traces_tool/3
    end

    field :whimsey, :string, description: "whimsically describes current progress for you", resolve: &Deployments.whimsey_text/3

    timestamps()
  end

  object :workbench_job_association do
    field :id, non_null(:string), description: "the id of the association"
    field :dashboard, :workbench_dashboard, resolve: dataloader(Deployments), description: "the associated dashboard"
    field :monitor, :monitor, resolve: dataloader(Deployments), description: "the associated monitor"

    timestamps()
  end

  object :workbench_job_modes do
    field :plan,         :boolean, description: "whether planning mode is enabled for this job"
    field :verification, :boolean, description: "whether verification mode is enabled for this job"
    field :model,        :workbench_job_model, description: "model override for this job"
    field :coding,       :workbench_job_coding_modes, description: "coding mode options for this job"
    field :budget,       :workbench_job_budget, description: "budget limits for this job"
    field :kubernetes,   :workbench_job_kubernetes_modes, description: "kubernetes action options for this job"
    field :filesystem,   :workbench_job_filesystem_modes, description: "what agents may do to the workbench filesystem"
  end

  object :workbench_job_filesystem_modes do
    field :update, :boolean, description: "whether agents may create, overwrite, append to, move or rename files (default true)"
    field :delete, :boolean, description: "whether agents may delete files and directories (default false)"
  end

  object :workbench_job_model do
    field :provider, :ai_provider, description: "the ai provider for this job"
    field :model,    :string, description: "the model name for this job"
  end

  object :workbench_job_coding_modes do
    field :babysit,  :boolean, description: "whether babysit mode is enabled for coding agent runs"
    field :approval, :boolean, description: "whether coding agent runs require approval before continuing"
    field :review,   :boolean, description: "whether pull request review mode is enabled for coding agent runs"
  end

  object :workbench_job_budget do
    field :cost,   :float, description: "maximum cost budget for this job"
    field :tokens, :integer, description: "maximum token budget for this job"
  end

  object :workbench_job_kubernetes_modes do
    field :update, :boolean, description: "whether kubernetes update actions are enabled"
    field :delete, :boolean, description: "whether kubernetes delete actions are enabled"
    field :exec, :boolean, description: "whether kubernetes exec actions are enabled"
    field :drain, :boolean, description: "whether kubernetes node drain actions are enabled"
    field :exclude_namespaces, list_of(:string), description: "namespaces the agent can never act in"
    field :require_namespaces, list_of(:string), description: "if set, actions are only allowed in these namespaces"
  end

  object :workbench_job_usage do
    field :input_tokens,     :integer, description: "input tokens consumed by this job"
    field :output_tokens,    :integer, description: "output tokens produced by this job"
    field :total_tokens,     :integer, description: "total tokens consumed by this job"
    field :cached_tokens,    :integer, description: "cached input tokens used by this job"
    field :reasoning_tokens, :integer, description: "reasoning tokens produced by this job"
    field :input_cost,       :float, description: "input token cost for this job"
    field :output_cost,      :float, description: "output token cost for this job"
    field :total_cost,       :float, description: "total token cost for this job"
  end

  object :workbench_job_activity do
    field :id,       non_null(:string), description: "the id of the activity"
    field :status,   non_null(:workbench_job_activity_status), description: "the status of the activity"
    field :type,     :workbench_job_activity_type, description: "the type of the activity"
    field :prompt,   :string, description: "the prompt for this activity"
    field :result,   :workbench_job_activity_result, description: "embedded result (output, metrics, logs) when present"
    field :tool_call, :workbench_job_activity_tool_call, description: "the orchestrator tool call that spawned this activity, if any"
    field :thoughts, list_of(:workbench_job_thought), resolve: dataloader(Deployments), description: "thoughts emitted during this activity"

    field :whimsey, :string, description: "whimsically describes current progress for you", resolve: &Deployments.whimsey_text/3

    field :workbench_job, :workbench_job, resolve: dataloader(Deployments), description: "the job this activity belongs to"
    field :agent_run,    :agent_run, resolve: dataloader(Deployments), description: "the agent run that executed this activity"
    field :agent_runs,   list_of(:agent_run), resolve: dataloader(Deployments), description: "all agent runs associated with this activity (sideloadable)"
    field :attachments,  list_of(:attachment), resolve: dataloader(Deployments), description: "files attached to this activity's prompt"
    field :user,         :user, resolve: dataloader(User), description: "the user who created, approved, or denied this activity"

    timestamps()
  end

  @desc "A user's approval for one edit tool call made through the workbench MCP server"
  object :workbench_mcp_approval do
    field :id,          non_null(:id), description: "the id of the approval"
    field :tool,        non_null(:string), description: "the MCP tool that was called"
    field :arguments,   :map, description: "the validated arguments the tool would run with"
    field :explanation, :string, description: "the caller's explanation of why it needs this action"
    field :status,      non_null(:workbench_mcp_approval_status), description: "whether the call is pending, approved, denied or expired"
    field :delivery,    non_null(:workbench_mcp_approval_delivery), description: "whether the outcome goes back on the MCP call (inline) or to the devbox thread (async)"
    field :result,      :string, description: "the approved call's output, once it ran"
    field :error,       :string, description: "why the approved call failed, if it did"
    field :executed_at, :datetime, description: "when console finished running the approved call"
    field :delivered_at, :datetime, description: "when the outcome reached the caller"
    field :delivery_error, :string, description: "why the outcome couldn't be delivered to the devbox thread, if it couldn't"
    field :decided_at,  :datetime, description: "when the approval was decided"
    field :expires_at,  :datetime, description: "when a pending approval expires"

    field :workbench, :workbench, resolve: dataloader(Deployments), description: "the workbench the tool was called on"
    field :user,      :user, resolve: dataloader(User), description: "the user the MCP session acts as"
    field :approver,  :user, resolve: dataloader(User), description: "the user who approved or denied the call"
    field :instance,  :devbox_instance, resolve: dataloader(Deployments), description: "the devbox instance that made the call, if any"
    field :thread,    :devbox_thread, resolve: dataloader(Deployments, :session), description: "the devbox thread the approval was raised on, if any"

    timestamps()
  end

  object :workbench_job_activity_tool_call do
    field :call_id, :string, description: "the id of the tool call"
    field :name,    :string, description: "the name of the tool that was called, eg workbench_coding_agent for coding agent runs"
  end

  object :workbench_job_thought do
    field :id,         non_null(:string), description: "the id of the thought"
    field :content,    :string, description: "the thought content"
    field :tool_name,  :string, description: "the tool invoked when this thought was emitted, if any"
    field :tool_args,  :map, description: "arguments passed to the tool, if any"
    field :attributes, :workbench_job_thought_attributes, description: "metrics and logs for the thought"

    field :activity, :workbench_job_activity, resolve: dataloader(Deployments), description: "the activity this thought belongs to"
    field :tool,     :workbench_tool, resolve: dataloader(Deployments), description: "the configured workbench tool that emitted this thought"

    timestamps()
  end

  object :workbench_job_thought_attributes do
    field :series, list_of(:metric_response),
      description: "metric series for the thought, with labels sent once per series",
      resolve: &Deployments.thought_metric_series/3
    field :metrics, list_of(:workbench_job_activity_metric),
      description: "metrics for the thought, one entry per point (prefer series)",
      resolve: &Deployments.thought_metrics/3
    field :logs,    list_of(:workbench_job_activity_log), description: "logs for the thought"
    field :traces,  list_of(:workbench_job_activity_trace), description: "traces for the thought"
  end

  object :workbench_job_activity_result do
    field :output,          :string, description: "output from the activity"
    field :error,           :string, description: "error from the activity"
    field :explanation,     :string, description: "why this action is needed and its expected effect"
    field :function_call,   :workbench_job_activity_function_call, description: "function call approval payload when present"
    field :kube_request,    :workbench_job_activity_kube_request, description: "kubernetes request approval payload when present"
    field :kube_drain,      :workbench_job_activity_kube_drain, description: "kubernetes node drain approval payload when present"
    field :kube_exec,       :workbench_job_activity_kube_exec, description: "kubernetes exec payload when present"
    field :job_update,      :workbench_job_activity_job_update, description: "job update (diff, theory, conclusion) when present"
    field :canvas,          list_of(:workbench_canvas_block), description: "dashboard canvas blocks for this activity"
    field :metrics,         list_of(:workbench_job_activity_metric), description: "metrics emitted by the activity"
    field :logs,            list_of(:workbench_job_activity_log), description: "logs emitted by the activity"
    field :traces,          list_of(:workbench_job_activity_trace), description: "traces emitted by the activity"
    field :metrics_queries, list_of(:workbench_tool_query_data), description: "metrics tool queries emitted by the activity"
    field :logs_queries,    list_of(:workbench_tool_query_data), description: "logs tool queries emitted by the activity"
    field :traces_queries,  list_of(:workbench_tool_query_data), description: "traces tool queries emitted by the activity"
    field :metrics_query,   :workbench_tool_query_data, description: "primary metrics tool query for this activity"
    field :logs_query,      :workbench_tool_query_data, description: "primary logs tool query for this activity"
    field :traces_query,    :workbench_tool_query_data, description: "primary traces tool query for this activity"
  end

  object :workbench_job_activity_function_call do
    field :name,    :string, description: "the function name to invoke"
    field :input,   :map, description: "input passed to the function"
    field :tool_id, :id, description: "the workbench tool id backing this function"
    field :tool,    :workbench_tool, resolve: &Deployments.function_call_tool/3, description: "the workbench tool backing this function call"
  end

  object :workbench_job_activity_kube_request do
    field :handle,       :string, description: "the target cluster handle"
    field :method,       :string, description: "the Kubernetes API HTTP method"
    field :path,         :string, description: "the Kubernetes API request path"
    field :body,         :string,
      description: "the Kubernetes API request body",
      resolve: &Deployments.kube_request_body/3
    field :query_params, :map,    description: "query parameters sent with the Kubernetes API request"
    field :content_type, :string, description: "the Kubernetes API request content type"

    @desc "the live kubernetes object at this path, used to render update diffs. expensive and should be requested only when reviewing an action"
    field :current, :map, resolve: &Deployments.kube_request_current/3
  end

  object :workbench_job_activity_kube_exec do
    field :handle,    :string, description: "the target cluster handle"
    field :command,   :string, description: "the command executed in the pod"
    field :namespace, :string, description: "the target namespace"
    field :pod,       :string, description: "the target pod name"
    field :container, :string, description: "the target container name"
    field :explanation, :string, description: "why this command is needed and its expected effect"
  end

  object :workbench_job_activity_kube_drain do
    field :handle,      :string, description: "the target cluster handle"
    field :node,        :string, description: "the target node name"
    field :explanation, :string, description: "why this node drain is needed and its expected impact"
  end

  object :workbench_job_activity_job_update do
    field :diff,            :string
    field :objective,       :string
    field :working_theory,  :string
    field :criticism,       :string
    field :conclusion,      :string
    field :topology,        :string
    field :todos,           list_of(:workbench_job_result_todo)
  end

  object :workbench_job_activity_metric do
    field :timestamp, :datetime
    field :name,      :string
    field :value,     :float
    field :labels,    :map
  end

  object :workbench_job_activity_log do
    field :timestamp, :datetime
    field :message,   :string
    field :labels,    :map
  end

  object :workbench_job_activity_trace do
    field :trace_id,  :string
    field :span_id,   :string
    field :parent_id, :string
    field :name,      :string
    field :service,   :string
    field :start,     :datetime
    field :end,       :datetime
    field :tags,      :map
  end

  object :workbench_job_result do
    field :id,              non_null(:string), description: "the id of the result"
    field :objective,       :string, description: "the sole active objective for this investigation"
    field :working_theory,  :string, description: "the working theory for this result"
    field :criticism,       :string, description: "a markdown-formatted critique of the work done so far, highlighting gaps, inconsistencies, and weaknesses in the current investigation"
    field :conclusion,      :string, description: "the conclusion for this result"
    field :topology,        :string, description: "a mermaid diagram of the topology of the system in question in this investigation"
    field :todos,           list_of(:workbench_job_result_todo), description: "todos for this result"
    field :canvas,          list_of(:workbench_canvas_block), description: "dashboard canvas blocks for this job result"
    field :metadata,        :workbench_job_result_metadata, description: "metadata for this result"

    field :workbench_job, :workbench_job, resolve: dataloader(Deployments), description: "the job this result belongs to"

    timestamps()
  end

  object :workbench_job_result_metadata do
    field :metrics,        list_of(:workbench_job_activity_metric), description: "metrics for this result"
    field :logs,           list_of(:workbench_job_activity_log), description: "logs for this result"
    field :traces,         list_of(:workbench_job_activity_trace), description: "traces for this result"
    field :metrics_query,  :workbench_tool_query_data, description: "metrics tool query for this result"
    field :logs_query,     :workbench_tool_query_data, description: "logs tool query for this result"
    field :traces_query,   :workbench_tool_query_data, description: "traces tool query for this result"
  end

  object :workbench_tool_query_data do
    field :tool_name, :string, description: "the tool name used to run this query"
    field :tool_args, :map, description: "arguments used for this tool query"
    field :summary,   :string, description: "a short summary describing what this query means"
  end

  object :workbench_canvas_data_point do
    field :label, :string
    field :value, :float
  end

  object :workbench_canvas_block_layout do
    field :x, :integer
    field :y, :integer
    field :w, :integer
    field :h, :integer
  end

  object :workbench_canvas_tool_graph do
    field :title,   :string
    field :summary, :string
    field :query,   :workbench_tool_query_data
  end

  object :workbench_canvas_block_graph do
    field :title, :string
    field :data,  list_of(:workbench_canvas_data_point)
  end

  object :workbench_canvas_block_content do
    field :markdown, :string
    field :metrics,  :workbench_canvas_tool_graph
    field :logs,     :workbench_canvas_tool_graph
    field :traces,   :workbench_canvas_tool_graph
    field :pie,      :workbench_canvas_block_graph
    field :bar,      :workbench_canvas_block_graph
  end

  object :workbench_canvas_block do
    field :identifier,  :string
    field :type,        :workbench_canvas_block_type
    field :title,       :string, description: "the header of a section block"
    field :description, :string, description: "an explanation of what this block shows"
    field :section_id,  :string, description: "the identifier of the section block this block belongs to"
    field :collapsed,   :boolean, description: "whether a section block starts collapsed"
    field :layout,      :workbench_canvas_block_layout
    field :content,     :workbench_canvas_block_content
  end

  object :workbench_job_result_todo do
    field :name,        :string
    field :description, :string
    field :done,        :boolean
  end

  object :workbench_configuration do
    field :infrastructure, :workbench_infrastructure, description: "infrastructure capabilities"
    field :coding,         :workbench_coding, description: "coding capabilities"
    field :observability,  :workbench_observability, description: "observability capabilities"
    field :devbox,         :workbench_devbox_config, description: "limits for devbox instances"
    field :sandbox,        :workbench_sandbox_config, description: "resource limits for the python sandbox"
  end

  object :workbench_sandbox_config do
    field :memory, :string, description: "memory limit for each sandbox execution, the default is used if unset"
  end

  object :workbench_devbox_config do
    field :max_snapshots, :integer, description: "the most ready snapshots kept for this workbench"
    field :max_deferral,  :integer, description: "the longest keep-awake deferral (in seconds) allowed from this workbench"
    field :allow_subscription_credentials, :boolean, description: "whether devbox agents may bill to their owner's linked subscription"
  end

  object :workbench_infrastructure do
    field :self_service,    :boolean, description: "self-service subagent capability enabled"
    field :services,        :boolean, description: "services capability enabled"
    field :stacks,          :boolean, description: "stacks capability enabled"
    field :kubernetes,      :boolean, description: "kubernetes capability enabled"
    field :pod_logs,        :boolean, description: "pod logs capability enabled"
    field :vulnerabilities, :boolean, description: "vulnerabilities capability enabled"
    field :sentinels,       :boolean, description: "sentinels capability enabled"
  end

  object :workbench_coding do
    field :mode,               :agent_run_mode, description: "the mode of the coding agent"
    field :repositories,       list_of(:string), description: "allowed repository identifiers"
    field :enable_babysitting, :boolean, description: "whether babysitting is enabled for the coding agent"
  end

  object :workbench_observability do
    field :logs,    :boolean, description: "logs capability enabled"
    field :metrics, :boolean, description: "metrics capability enabled"
  end

  object :workbench_budget do
    field :enabled,      :boolean, description: "whether budget tracking is enabled"
    field :maximum,      :float, description: "maximum budget capacity"
    field :min_free,     :float, description: "minimum budget capacity to keep free"
    field :unit,         :workbench_budget_unit, description: "the budget unit"
    field :last,         :float, description: "remaining budget capacity"
    field :last_updated, :datetime, description: "when the budget was last updated"
  end

  object :workbench_skills do
    field :ref,   :git_ref, description: "git reference for skills"
    field :files, list_of(:string), description: "files to include"
  end

  object :workbench_cron do
    field :id,          non_null(:string), description: "the id of the cron"
    field :crontab,     :string, description: "cron expression"
    field :prompt,      :string, description: "prompt to run when the cron triggers"
    field :modes,       :workbench_job_modes, description: "mode-specific options for jobs created by this cron"
    field :next_run_at, :datetime, description: "when the cron will next run"
    field :last_run_at, :datetime, description: "when the cron last ran"
    field :user_id,     :id, description: "user this cron runs as"

    field :workbench, :workbench, resolve: dataloader(Deployments), description: "the workbench this cron belongs to"

    timestamps()
  end

  object :queued_prompt do
    field :id,           non_null(:string), description: "the id of the queued prompt"
    field :prompt,       :string, description: "the prompt text"
    field :dequeable_at, :datetime, description: "when this prompt becomes eligible to dequeue"
    field :consumed_at,  :datetime, description: "when this prompt was consumed"
    field :modes,        :workbench_job_modes, description: "mode-specific overrides applied when this prompt is dequeued"
    field :user_id,      :id, description: "user this prompt will run as"

    field :workbench_job, :workbench_job, resolve: dataloader(Deployments), description: "the job this prompt will be sent to"
    field :attachments,   list_of(:attachment), resolve: dataloader(Deployments), description: "files attached to this prompt"
    field :user,          :user, resolve: dataloader(User), description: "the user who queued this prompt"

    timestamps()
  end

  object :workbench_prompt do
    field :id,    non_null(:string), description: "the id of the saved prompt"
    field :title, non_null(:string), description: "display title for the saved prompt", resolve: fn prompt, _, _ ->
      {:ok, prompt.title || "Default"}
    end

    field :category, non_null(:string),
      description: "grouping category for the saved prompt (Default when unset in storage)" do
      resolve fn prompt, _, _ ->
        {:ok, prompt.category || "Default"}
      end
    end

    field :prompt, :string, description: "the saved prompt text"
    field :modes,  :workbench_job_modes, description: "mode-specific options for jobs created from this prompt"

    field :workbench, :workbench, resolve: dataloader(Deployments), description: "the workbench this prompt belongs to"

    timestamps()
  end

  object :workbench_skill do
    field :id,          non_null(:string), description: "the id of the saved skill"
    field :name,        :string, description: "the saved skill name"
    field :description, :string, description: "the saved skill description"
    field :contents,    :string, description: "the saved skill contents"
    field :subagents,   list_of(:workbench_skill_subagent), description: "subagent roles this skill applies to"

    field :workbench, :workbench, resolve: dataloader(Deployments), description: "the workbench this skill belongs to"

    timestamps()
  end

  object :workbench_knowledge do
    field :id,           non_null(:string), description: "the id of the saved knowledge"
    field :name,         :string, description: "the saved knowledge name"
    field :description,  :string, description: "the saved knowledge description"
    field :knowledge,    :string, description: "the saved knowledge contents"
    field :labels,       list_of(:string), description: "labels associated with this knowledge"
    field :usages,       :integer, description: "how many times this knowledge has been used"
    field :last_used_at, :datetime, description: "when this knowledge was last used"

    field :workbench, :workbench, resolve: dataloader(Deployments), description: "the workbench this knowledge belongs to"

    timestamps()
  end

  @desc "A representation of a skill sourced from either the API or git"
  object :unified_workbench_skill do
    field :id,          :string, description: "the id of the saved skill (if it's API-derived, otherwise null)"
    field :name,        :string, description: "the saved skill name"
    field :description, :string, description: "the saved skill description"
    field :contents,    :string, description: "the saved skill contents"
    field :subagents,   list_of(:workbench_skill_subagent), description: "subagent roles this skill applies to"
  end

  object :workbench_eval do
    field :id, non_null(:string), description: "the id of the eval configuration"

    field :conclusion_rules, :string, description: "rules for evaluating job conclusions"
    field :prompt_rules,     :string, description: "rules for evaluating job prompts"
    field :progress_rules,   :string, description: "rules for evaluating job progress"
    field :automation,       :workbench_eval_automation,
      description: "automation for creating skill-update jobs from low-scoring evals"

    field :workbench, :workbench, resolve: dataloader(Deployments), description: "the workbench this eval belongs to"

    timestamps()
  end

  object :workbench_eval_automation do
    field :enabled,      non_null(:boolean), description: "whether low-scoring evals automatically create skill-update jobs"
    field :max_score,    :integer, description: "exclusive upper grade threshold for triggering a skill-update job (0–10)"
    field :max_skills,   non_null(:integer), description: "maximum number of skills the workbench may have when automation creates a new skill"
    field :instructions, :string, description: "optional guidance included in automatically created skill-update jobs"
  end

  object :workbench_eval_feedback do
    field :summary, :string, description: "high-level eval summary"
    field :prompt,  :string, description: "prompt used for grading"
    field :result,  :string, description: "evaluator outcome text"
    field :logic,   :string, description: "evaluator rationale"
  end

  object :workbench_eval_result do
    field :id, non_null(:string), description: "the id of this eval result row"
    field :grade, :integer, description: "numeric grade for the job (0–10 scale)"

    field :feedback, :workbench_eval_feedback, description: "structured feedback for this run"

    field :workbench_eval, :workbench_eval, resolve: dataloader(Deployments), description: "the eval configuration this row belongs to"
    field :workbench_job,  :workbench_job, resolve: dataloader(Deployments), description: "the workbench job that was graded"

    timestamps()
  end

  object :workbench_eval_results_average do
    field :timestamp, :datetime
    field :average, :float
  end

  object :workbench_eval_results_workbench_average do
    field :workbench, :workbench
    field :timestamp, :datetime
    field :average, :float
  end

  object :workbench_pr_merge_rate_entry do
    field :timestamp, :datetime, description: "UTC bucket start for this merge rate sample"
    field :merge_rate, :float, description: "fraction of workbench PRs merged in this bucket (0.0–1.0)"
  end

  object :workbench_pr_merge_rate_by_workbench_entry do
    field :workbench, :workbench, description: "workbench this bucket applies to"
    field :timestamp, :datetime, description: "UTC bucket start for this merge rate sample"
    field :merge_rate, :float, description: "fraction of workbench PRs merged in this bucket (0.0–1.0)"
  end

  object :workbench_aggregates do
    field :pull_requests, :integer,
      description: "count of merged pull requests included in the aggregate"

    field :pull_request_merge_rate, :float,
      description: "fraction of those pull requests that are merged (0.0–1.0)"

    field :eval_results, :float,
      description: "average eval grade across workbench eval results"

    field :hours_saved, :float,
      description: "estimated engineering hours saved by merged pull requests, derived from their classified difficulty"

    field :total_tokens, :integer,
      description: "total tokens consumed by workbench jobs"
  end

  object :workbench_usage_timeseries do
    field :timestamp,     :datetime, description: "UTC timestamp for this data point"
    field :workbench,     :workbench, description: "the workbench this usage data is associated with"
    field :input_tokens,  :integer, description: "number of input tokens consumed during this interval"
    field :output_tokens, :integer, description: "number of output tokens produced during this interval"
    field :total_tokens,  :integer, description: "total tokens consumed during this interval"
    field :total_cost,    :float, description: "total cost for this interval, in USD"
  end

  object :workbench_webhook_matches do
    field :regex,            :string, description: "regex pattern to match"
    field :substring,        :string, description: "substring to match"
    field :case_insensitive,  :boolean, description: "case insensitive matching"
  end

  object :workbench_webhook do
    field :id,       non_null(:string), description: "the id of the webhook"
    field :name,     :string, description: "name of this webhook trigger"
    field :prompt,   :string, description: "optional prompt text applied when this webhook matches"
    field :priority, :integer, description: "higher values are preferred when multiple webhooks match the same payload"
    field :matches,  :workbench_webhook_matches, description: "criteria to match incoming webhook payloads"
    field :modes,    :workbench_job_modes, description: "mode-specific options for jobs created by this webhook"
    field :user_id,  :id, description: "user this webhook runs as"

    field :workbench,     :workbench, resolve: dataloader(Deployments), description: "the workbench this webhook belongs to"
    field :webhook,       :observability_webhook, resolve: dataloader(Deployments), description: "the observability webhook that receives events"
    field :issue_webhook, :issue_webhook, resolve: dataloader(Deployments), description: "the issue webhook that receives events"
    field :user,          :user, resolve: dataloader(User), description: "the user who created this webhook"

    timestamps()
  end

  object :workbench_chatbot do
    field :id,               non_null(:string), description: "the id of this chatbot binding"
    field :channel,          non_null(:string), description: "external channel identifier (globally unique)"
    field :prompt,           :string, description: "optional prompt text applied when this chatbot runs"
    field :modes,            :workbench_job_modes, description: "mode-specific options for jobs created by this chatbot"
    field :message_behavior, non_null(:workbench_chatbot_message_behavior), description: "how the chatbot posts responses in the channel"
    field :user_id, :id, description: "user this chatbot runs as"

    field :workbench,       :workbench, resolve: dataloader(Deployments), description: "the workbench this chatbot is bound to"
    field :chat_connection, :chat_provider_connection, resolve: dataloader(Deployments), description: "the chat provider connection"
    field :user,            :user, resolve: dataloader(User), description: "the user who created this binding"

    timestamps()
  end

  object :workbench_tool do
    field :id,               non_null(:string), description: "the id of the tool"
    field :name,             non_null(:string), description: "the name of the tool"
    field :tool,             non_null(:workbench_tool_type), description: "the type of tool"
    field :categories,       list_of(:workbench_tool_category), description: "categories for the tool"
    field :approval,         :boolean, description: "whether this tool requires approval before execution"
    field :oauth,            :oauth_token_exchange, description: "OAuth2 client credentials token exchange"
    field :project,          :project, resolve: dataloader(Deployments), description: "the project of this tool"
    field :read_bindings,    list_of(:policy_binding), resolve: dataloader(Deployments), description: "read policy for this tool"
    field :write_bindings,   list_of(:policy_binding), resolve: dataloader(Deployments), description: "write policy for this tool"
    field :configuration,    :workbench_tool_configuration, description: "tool configuration"
    field :mcp_server,       :mcp_server, resolve: dataloader(Deployments), description: "the mcp server for this tool"
    field :cloud_connection, :cloud_connection, resolve: dataloader(Deployments), description: "the cloud connection bound to this tool"
    field :scm_connection,   :scm_connection, resolve: dataloader(Deployments), description: "the SCM connection bound to this tool"

    timestamps()
  end

  object :workbench_policy do
    field :id,      non_null(:id)
    field :matches, :workbench_policy_matches

    field :policy,    :policy,    resolve: dataloader(Deployments)
    field :workbench, :workbench, resolve: dataloader(Deployments)

    timestamps()
  end

  object :workbench_policy_matches do
    field :regexes, list_of(:string)
  end

  object :workbench_tool_configuration do
    field :http,      :workbench_tool_http_configuration, description: "http tool configuration"
    field :elastic,   :workbench_tool_elastic_connection, description: "elasticsearch connection (no secrets)"
    field :opensearch, :workbench_tool_opensearch_connection, description: "aws opensearch connection (no secrets)"
    field :prometheus, :workbench_tool_prometheus_connection, description: "prometheus connection (no secrets)"
    field :loki,      :workbench_tool_loki_connection, description: "loki connection (no secrets)"
    field :victoria_logs, :workbench_tool_victoria_logs_connection, description: "victoria logs connection (no secrets)"
    field :splunk,    :workbench_tool_splunk_connection, description: "splunk connection (no secrets)"
    field :tempo,     :workbench_tool_tempo_connection, description: "tempo connection (no secrets)"
    field :jaeger,    :workbench_tool_jaeger_connection, description: "jaeger connection (no secrets)"
    field :datadog,   :workbench_tool_datadog_connection, description: "datadog connection (no secrets)"
    field :dynatrace, :workbench_tool_dynatrace_connection, description: "dynatrace connection (no secrets)"
    field :cloudwatch, :workbench_tool_cloudwatch_connection, description: "cloudwatch connection (no secrets)"
    field :azure,     :workbench_tool_azure_connection, description: "azure monitor connection (no secrets)"
    field :sentry,    :workbench_tool_sentry_connection, description: "sentry connection (no secrets)"
    field :linear,    :workbench_tool_linear_connection, description: "linear connection (no secrets)"
    field :slack,     :workbench_tool_slack_connection, description: "slack connection (no secrets)"
    field :pagerduty, :workbench_tool_pagerduty_connection, description: "pagerduty connection (no secrets)"
    field :teams,     :workbench_tool_teams_connection, description: "microsoft teams / graph connection (no secrets)"
    field :atlassian, :workbench_tool_atlassian_connection, description: "atlassian connection (no secrets)"
    field :jira,      :workbench_tool_jira_connection, description: "jira cloud connection (no secrets)"
    field :jira_datacenter, :workbench_tool_jira_datacenter_connection,
      description: "jira data center connection (no secrets)"
    field :service_now, :workbench_tool_service_now_connection, description: "servicenow connection (no secrets)"
    field :exa,       :workbench_tool_exa_connection, description: "exa connection (no secrets)"
    field :github,    :workbench_tool_github_connection, description: "github connection (no secrets)"
    field :gitlab,    :workbench_tool_gitlab_connection, description: "gitlab connection (no secrets)"
    field :bitbucket, :workbench_tool_bitbucket_connection, description: "bitbucket cloud connection (no secrets)"
    field :bitbucket_datacenter, :workbench_tool_bitbucket_datacenter_connection,
      description: "bitbucket data center connection (no secrets)"
    field :azure_devops, :workbench_tool_azure_devops_connection, description: "azure devops connection (no secrets)"
    field :lambda, :workbench_tool_lambda_connection, description: "aws lambda function configuration"
    field :cloud_run, :workbench_tool_cloud_run_connection, description: "google cloud run service configuration"
    field :azure_function, :workbench_tool_azure_function_connection,
      description: "azure function configuration"
    field :docker, :workbench_tool_docker_connection, description: "docker/OCI registry connection (no secrets)"
  end

  object :workbench_tool_elastic_connection do
    field :url,      non_null(:string), description: "elasticsearch base url (credentials never exposed)"
    field :index,    non_null(:string), description: "elasticsearch index"
    field :username, non_null(:string), description: "basic auth username"
  end

  object :workbench_tool_opensearch_connection do
    field :host,              non_null(:string), description: "aws opensearch endpoint"
    field :index,             non_null(:string), description: "opensearch index"
    field :aws_access_key_id, :string, description: "AWS access key id for SigV4 authentication"
    field :aws_region,        :string, description: "AWS region for SigV4 authentication"
    field :assume_role_arn,   :string, description: "assumed role ARN when configured"
    field :use_pod_identity,  :boolean, description: "whether pod identity (IRSA/Workload Identity) is used for AWS authentication"
  end

  object :workbench_tool_prometheus_connection do
    field :url,               :string, description: "prometheus base url"
    field :username,          :string, description: "basic auth username"
    field :tenant_id,         :string, description: "optional tenant id"
    field :aws_sigv4,         :boolean, description: "whether requests are signed with AWS SigV4"
    field :aws_access_key_id, :string, description: "AWS access key id for SigV4 authentication"
    field :aws_region,        :string, description: "AWS region for SigV4 authentication"
  end

  object :workbench_tool_loki_connection do
    field :url,       :string, description: "loki base url"
    field :username,  :string, description: "basic auth username"
    field :tenant_id, :string, description: "optional tenant id"
  end

  object :workbench_tool_victoria_logs_connection do
    field :url,        :string, description: "victoria logs base url"
    field :username,   :string, description: "basic auth username"
    field :account_id, :string, description: "optional AccountID tenant header"
    field :project_id, :string, description: "optional ProjectID tenant header"
  end

  object :workbench_tool_tempo_connection do
    field :url,       :string, description: "tempo base url"
    field :username,  :string, description: "basic auth username"
    field :tenant_id, :string, description: "optional tenant id"
  end

  object :workbench_tool_jaeger_connection do
    field :url,      :string, description: "jaeger base url"
    field :username, :string, description: "basic auth username"
  end

  object :workbench_tool_splunk_connection do
    field :url,        :string, description: "splunk base url"
    field :token_type, :splunk_token_type, description: "authorization realm for token authentication"
    field :username,   :string, description: "basic auth username"
  end

  object :workbench_tool_datadog_connection do
    field :site, :string, description: "datadog site (API/app keys never exposed)"
  end

  object :workbench_tool_dynatrace_connection do
    field :url, :string, description: "dynatrace base url (credentials never exposed)"
  end

  object :workbench_tool_cloudwatch_connection do
    field :region, :string, description: "aws region"
    field :log_group_names, list_of(:string), description: "default log groups for logs insights queries"
    field :role_arn, :string, description: "assumed role ARN when configured"
    field :role_session_name, :string, description: "assume-role session name"
  end

  object :workbench_tool_azure_connection do
    field :subscription_id, :string, description: "azure subscription id"
    field :tenant_id,       :string, description: "azure tenant id"
    field :client_id,       :string, description: "azure client id"
    field :prometheus_url,  :string, description: "optional Azure Managed Prometheus query URL for metrics tools"
  end

  object :workbench_tool_sentry_connection do
    field :url, :string,
      description: "Sentry API host in use (defaults to https://sentry.io; credentials never exposed)",
      resolve: fn
        %{url: url}, _ when is_binary(url) and url != "" -> {:ok, url}
        _, _ -> {:ok, "https://sentry.io"}
      end
  end

  object :workbench_tool_linear_connection do
    field :url, non_null(:string), resolve: fn _, _ -> {:ok, "https://mcp.linear.app/mcp"} end,
      description: "static MCP URL for Linear"
  end

  object :workbench_tool_slack_connection do
    field :url, non_null(:string), resolve: fn _, _ -> {:ok, "https://mcp.slack.com/mcp"} end,
      description: "Slack hosted MCP endpoint (credentials never exposed)"
  end

  object :workbench_tool_pagerduty_connection do
    field :url, non_null(:string), resolve: fn _, _ -> {:ok, "https://api.pagerduty.com"} end,
      description: "PagerDuty REST API base URL (API token never exposed)"
  end

  object :workbench_tool_teams_connection do
    field :client_id, :string, description: "microsoft entra application (client) id"
    field :tenant_id, :string, description: "microsoft entra tenant (directory) id (client secret never exposed)"
  end

  object :workbench_tool_atlassian_connection do
    field :url, non_null(:string), resolve: fn _, _ -> {:ok, "https://mcp.atlassian.com/v1/mcp"} end,
      description: "static MCP URL for Atlassian/Jira (credentials never exposed)"
    field :email, :string, description: "atlassian account email for use with PAT authentication"
  end

  object :workbench_tool_jira_connection do
    field :url,   non_null(:string), description: "jira cloud site URL"
    field :email, non_null(:string), description: "atlassian account email (API token never exposed)"
  end

  object :workbench_tool_jira_datacenter_connection do
    field :url, non_null(:string), description: "jira data center base URL (PAT never exposed)"
  end

  object :workbench_tool_service_now_connection do
    field :url,      non_null(:string), description: "servicenow instance URL"
    field :username, :string, description: "servicenow basic auth user (password never exposed)"
  end

  object :workbench_tool_exa_connection do
    field :url, non_null(:string), resolve: fn _, _ -> {:ok, "https://api.exa.ai"} end,
      description: "static API URL for Exa (credentials never exposed)"
  end

  object :workbench_tool_github_connection do
    field :url, non_null(:string),
      description: "GitHub REST API base URL in use (defaults to https://api.github.com/)",
      resolve: fn
        %{url: url}, _ when is_binary(url) -> {:ok, url}
        _, _ -> {:ok, "https://api.github.com/"}
      end

    field :toolset, :string, description: "configured native GitHub tool subset"

    field :app_id, :string,
      description: "GitHub App ID when using app authentication (secrets such as private keys are never exposed)"

    field :installation_id, :string,
      description: "GitHub App installation ID when using app authentication"
  end

  object :workbench_tool_gitlab_connection do
    field :url, :string, description: "GitLab API base URL in use (tokens never exposed)"
  end

  object :workbench_tool_bitbucket_connection do
    field :url, :string, description: "Bitbucket Cloud API base URL when set (tokens never exposed)"
  end

  object :workbench_tool_bitbucket_datacenter_connection do
    field :url, :string, description: "Bitbucket Data Center REST API base URL (tokens never exposed)"
  end

  object :workbench_tool_azure_devops_connection do
    field :url, :string,
      description: "Azure DevOps REST API root in use (PAT never exposed); defaults to https://dev.azure.com when unset."
  end

  object :workbench_tool_docker_connection do
    field :url, :string,
      description: "Docker/OCI registry host in use (credentials never exposed)",
      resolve: fn
        %{url: url}, _, _ when is_binary(url) and byte_size(url) > 0 -> {:ok, url}
        _, _, _ -> {:ok, "registry-1.docker.io"}
      end

    field :provider, :helm_auth_provider, description: "registry authentication provider"

    field :proxy, :http_proxy_configuration,
      description: "optional HTTP proxy for registry requests",
      resolve: fn
        %{auth: %{proxy: proxy}}, _, _ -> {:ok, proxy}
        _, _, _ -> {:ok, nil}
      end
  end

  object :workbench_tool_http_configuration do
    field :url,          :string, description: "the request url"
    field :method,       :string, description: "the http method"
    field :function,     :boolean,
      description: "when true, exposes this HTTP tool as a workbench action; execution may require approval when tool approval is enabled"
    field :headers,      list_of(:workbench_tool_http_header), description: "request headers"
    field :body,         :string, description: "request body"
    field :input_schema, :map, description: "JSON schema for the tool input"
  end

  object :workbench_tool_lambda_connection do
    field :lambda_arn,   :string, description: "AWS Lambda function ARN"
    field :description,  :string, description: "description of the function exposed to the agent"
    field :input_schema, :map, description: "JSON schema for the tool input"
  end

  object :workbench_tool_cloud_run_connection do
    field :identifier,   :string, description: "Cloud Run service identifier"
    field :description,  :string, description: "description of the function exposed to the agent"
    field :input_schema, :map, description: "JSON schema for the tool input"
  end

  object :workbench_tool_azure_function_connection do
    field :identifier,   :string, description: "Azure Function identifier"
    field :description,  :string, description: "description of the function exposed to the agent"
    field :input_schema, :map, description: "JSON schema for the tool input"
  end

  object :workbench_tool_http_header do
    field :name,   :string
    field :value,  :string,
      description: "the header's value, obfuscated for a secret header, whose value is never returned over graphql",
      resolve: fn header, _, _ ->
        case Console.Schema.WorkbenchTool.secret_header?(header) do
          true -> {:ok, Console.Schema.WorkbenchTool.obfuscated_header_value()}
          false -> {:ok, header.value}
        end
      end
    field :secret, :boolean,
      description: "whether the value is hidden over graphql",
      resolve: fn header, _, _ -> {:ok, Console.Schema.WorkbenchTool.secret_header?(header)} end
  end

  object :workbench_job_progress do
    field :activity_id, :id
    field :text,        :string
    field :tool,        :string
    field :arguments,   :map
  end

  object :workbench_job_exec_stream do
    field :activity_id, :id
    field :text,        :string
    field :seq,         :integer
  end

  connection node_type: :workbench
  connection node_type: :workbench_tool
  connection node_type: :workbench_policy
  connection node_type: :workbench_job do
    field :total_count, :integer,
      description: "total number of jobs matching the query's filters (counted only when selected)",
      resolve: &Console.GraphQl.Resolvers.Base.total_count/3

    edge do
    end
  end
  connection node_type: :workbench_job_activity
  connection node_type: :workbench_job_thought
  connection node_type: :queued_prompt
  connection node_type: :workbench_cron
  connection node_type: :workbench_prompt
  connection node_type: :workbench_skill
  connection node_type: :workbench_knowledge
  connection node_type: :workbench_eval_result
  connection node_type: :workbench_webhook
  connection node_type: :workbench_chatbot

  delta :workbench_job
  delta :workbench_job_activity
  delta :workbench_job_thought
  delta :queued_prompt

  object :workbench_queries do
    @desc "Fetches an approval for a workbench MCP edit tool call. Requires write access to its workbench."
    field :workbench_mcp_approval, :workbench_mcp_approval do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :id, non_null(:id)

      resolve &Deployments.workbench_mcp_approval/2
    end

    field :workbench, :workbench do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :id,   :id
      arg :name, :string

      resolve &Deployments.workbench/2
    end

    field :workbench_tool, :workbench_tool do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :id,   :id
      arg :name, :string

      resolve &Deployments.workbench_tool/2
    end

    field :workbench_chatbot, :workbench_chatbot do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :id, non_null(:id)

      resolve &Deployments.workbench_chatbot/2
    end

    field :workbench_prompt, :workbench_prompt do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :id, non_null(:id)

      resolve &Deployments.workbench_prompt/2
    end

    connection field :workbenches, node_type: :workbench do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :q, :string
      arg :project_id, :id, description: "filter workbenches by project"
      arg :sort, :workbench_sort, description: "field to sort workbenches by"
      arg :direction, :sort_direction, description: "sort direction"
      arg :favorite_ids, list_of(:id),
        description: "workbench ids to rank first when sorting by favorited"

      resolve &Deployments.workbenches/2
    end

    connection field :workbench_tools, node_type: :workbench_tool do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :q, :string
      arg :project_id, :id, description: "filter tools by project"

      resolve &Deployments.workbench_tools/2
    end

    field :workbench_job, :workbench_job do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :id, non_null(:id)

      resolve &Deployments.workbench_job/2
    end

    @desc "Lists recent workbench jobs across all workbenches the user can read. Max 20."
    field :recent_workbench_jobs, list_of(:workbench_job) do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :count, :integer, description: "the maximum number of jobs to return (defaults to 3, max 20)"

      resolve &Deployments.recent_workbench_jobs/2
    end

    @desc "Case-insensitive substring search over a workbench's job prompts, newest first"
    field :workbench_job_search, list_of(:workbench_job) do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :q,             non_null(:string)
      arg :workbench_id,  non_null(:id), description: "scope search to this workbench"
      arg :limit,         :integer, description: "max results to return (defaults to 5)"
      arg :statuses,      list_of(:workbench_job_status), description: "filter results by status"
      arg :pr_states,     list_of(:workbench_job_pr_state), description: "filter results by the state of their pull requests"
      arg :user_ids,      list_of(:id), description: "filter results by the users who ran them"

      resolve &Deployments.workbench_job_search/2
    end

    field :workbench_job_activity, :workbench_job_activity do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :id, non_null(:id)

      resolve &Deployments.workbench_job_activity/2
    end

    connection field :workbench_job_activities, node_type: :workbench_job_activity do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :status, :workbench_job_activity_status, description: "filter activities by status"
      arg :type, :workbench_job_activity_type, description: "filter activities by type"

      resolve &Deployments.workbench_job_activities/2
    end

    connection field :workbench_alerts, node_type: :alert do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read

      resolve &Deployments.all_workbench_alerts/2
    end

    connection field :workbench_issues, node_type: :issue do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read

      resolve &Deployments.all_workbench_issues/2
    end

    field :average_workbench_eval_results, list_of(:workbench_eval_results_workbench_average) do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :period, :eval_results_period

      resolve &Deployments.average_workbench_eval_results/2
    end

    field :average_eval_results, list_of(:workbench_eval_results_average) do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :period, :eval_results_period

      resolve &Deployments.average_eval_results/2
    end

    field :workbench_pull_requests, non_null(:integer) do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read

      resolve &Deployments.workbench_pull_requests/2
    end

    field :workbench_aggregates, non_null(:workbench_aggregates) do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :project_id, :id, description: "only aggregate workbenches in this project"

      resolve &Deployments.aggregates/2
    end

    field :workbench_usage, list_of(:workbench_usage_timeseries) do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :period,     :eval_results_period
      arg :q,          :string
      arg :project_id, :id, description: "filter workbenches by project"

      resolve &Deployments.workbench_usage/2
    end

    field :workbench_pr_merge_rates, list_of(:workbench_pr_merge_rate_entry) do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :period, :eval_results_period

      resolve &Deployments.workbench_pr_merge_rate/2
    end

    field :workbench_pr_merge_rates_by_workbench, list_of(:workbench_pr_merge_rate_by_workbench_entry) do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :period, :eval_results_period

      resolve &Deployments.workbench_pr_merge_rate_by_workbench/2
    end

  end

  object :workbench_mutations do
    @desc "Approves a pending workbench MCP edit tool call, letting it run. Requires write access to its workbench."
    field :approve_workbench_mcp_approval, :workbench_mcp_approval do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id), description: "the approval to approve"

      resolve &Deployments.approve_workbench_mcp_approval/2
    end

    @desc "Denies a pending workbench MCP edit tool call. Requires write access to its workbench."
    field :deny_workbench_mcp_approval, :workbench_mcp_approval do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id), description: "the approval to deny"

      resolve &Deployments.deny_workbench_mcp_approval/2
    end

    field :write_workbench_file, :workbench_file do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :workbench_id, non_null(:id)
      arg :path,         non_null(:string), description: "the absolute path of the file, missing parent directories are created"
      arg :content,      :string, description: "text contents of the file"
      arg :file,         :upload, description: "an uploaded file, used instead of content"

      resolve &Deployments.write_workbench_file/2
    end

    field :create_workbench_directory, :workbench_file do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :workbench_id, non_null(:id)
      arg :path,         non_null(:string)

      resolve &Deployments.create_workbench_directory/2
    end

    field :move_workbench_file, :workbench_file do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :workbench_id, non_null(:id)
      arg :source,       non_null(:string)
      arg :target,       non_null(:string)

      resolve &Deployments.move_workbench_file/2
    end

    field :delete_workbench_file, :workbench_file do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :workbench_id, non_null(:id)
      arg :path,         non_null(:string), description: "a file, or a directory which will be deleted recursively"

      resolve &Deployments.delete_workbench_file/2
    end

    field :create_workbench, :workbench do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :attributes, :workbench_attributes

      resolve &Deployments.create_workbench/2
    end

    field :update_workbench, :workbench do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)
      arg :attributes, :workbench_attributes

      resolve &Deployments.update_workbench/2
    end

    @desc "Deep clones a workbench and its tools, skills, prompts, policies, webhooks, crons and devboxes under a new name"
    field :fork_workbench, :workbench do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id,   non_null(:id), description: "the id of the workbench to fork"
      arg :name, non_null(:string), description: "the name of the new workbench"

      resolve &Deployments.fork_workbench/2
    end

    field :delete_workbench, :workbench do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.delete_workbench/2
    end

    field :create_workbench_policy, :workbench_policy do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :workbench_id, non_null(:id), description: "the workbench to associate with this policy"
      arg :attributes, non_null(:workbench_policy_attributes)

      resolve &Deployments.create_workbench_policy/2
    end

    field :update_workbench_policy, :workbench_policy do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)
      arg :attributes, non_null(:workbench_policy_update_attributes)

      resolve &Deployments.update_workbench_policy/2
    end

    field :delete_workbench_policy, :workbench_policy do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.delete_workbench_policy/2
    end

    field :create_workbench_tool, :workbench_tool do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :attributes, :workbench_tool_attributes

      resolve &Deployments.create_workbench_tool/2
    end

    field :update_workbench_tool, :workbench_tool do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)
      arg :attributes, :workbench_tool_attributes

      resolve &Deployments.update_workbench_tool/2
    end

    field :delete_workbench_tool, :workbench_tool do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.delete_workbench_tool/2
    end

    field :create_workbench_cron, :workbench_cron do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :workbench_id, non_null(:id), description: "the workbench to create a cron for"
      arg :attributes, non_null(:workbench_cron_attributes)

      resolve &Deployments.create_workbench_cron/2
    end

    field :update_workbench_cron, :workbench_cron do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)
      arg :attributes, non_null(:workbench_cron_attributes)

      resolve &Deployments.update_workbench_cron/2
    end

    field :delete_workbench_cron, :workbench_cron do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.delete_workbench_cron/2
    end

    @desc "Fetches a workbench cron by id. Requires read access to the workbench."
    field :workbench_cron, :workbench_cron do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :id, non_null(:id)

      resolve &Deployments.workbench_cron/2
    end

    @desc "Creates a saved prompt for a workbench. Requires read access to the workbench."
    field :create_workbench_prompt, :workbench_prompt do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :workbench_id, non_null(:id), description: "the workbench to save a prompt for"
      arg :attributes, non_null(:workbench_prompt_attributes)

      resolve &Deployments.create_workbench_prompt/2
    end

    @desc "Updates a saved workbench prompt. Requires read access to the workbench."
    field :update_workbench_prompt, :workbench_prompt do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)
      arg :attributes, non_null(:workbench_prompt_attributes)

      resolve &Deployments.update_workbench_prompt/2
    end

    @desc "Deletes a saved workbench prompt. Requires read access to the workbench."
    field :delete_workbench_prompt, :workbench_prompt do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.delete_workbench_prompt/2
    end

    @desc "Creates a saved skill for a workbench. Requires write access to the workbench."
    field :create_workbench_skill, :workbench_skill do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :workbench_id, non_null(:id), description: "the workbench to save a skill for"
      arg :attributes, non_null(:workbench_skill_attributes)

      resolve &Deployments.create_workbench_skill/2
    end

    @desc "Updates a saved workbench skill. Requires write access to the workbench."
    field :update_workbench_skill, :workbench_skill do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)
      arg :attributes, non_null(:workbench_skill_attributes)

      resolve &Deployments.update_workbench_skill/2
    end

    @desc "Deletes a saved workbench skill. Requires write access to the workbench."
    field :delete_workbench_skill, :workbench_skill do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.delete_workbench_skill/2
    end

    @desc "Updates saved workbench knowledge. Requires write access to the workbench."
    field :update_workbench_knowledge, :workbench_knowledge,
      deprecate: "superseded by writeWorkbenchFile under /knowledge when the workbench filesystem is enabled" do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)
      arg :attributes, non_null(:workbench_knowledge_attributes)

      resolve &Deployments.update_workbench_knowledge/2
    end

    @desc "Deletes saved workbench knowledge. Requires write access to the workbench."
    field :delete_workbench_knowledge, :workbench_knowledge,
      deprecate: "superseded by deleteWorkbenchFile under /knowledge when the workbench filesystem is enabled" do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.delete_workbench_knowledge/2
    end

    @desc "Creates the eval configuration for a workbench (at most one per workbench). Requires write access to the workbench."
    field :create_workbench_eval, :workbench_eval do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :workbench_id, non_null(:id), description: "the workbench to create an eval for"
      arg :attributes, non_null(:workbench_eval_attributes)

      resolve &Deployments.create_workbench_eval/2
    end

    @desc "Updates the eval configuration for a workbench. Requires write access to the workbench."
    field :update_workbench_eval, :workbench_eval do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)
      arg :attributes, non_null(:workbench_eval_attributes)

      resolve &Deployments.update_workbench_eval/2
    end

    @desc "Deletes the eval configuration for a workbench. Requires write access to the workbench."
    field :delete_workbench_eval, :workbench_eval do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.delete_workbench_eval/2
    end

    field :workbench_eval_skill, :workbench_job do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :id,     non_null(:id), description: "the id of the eval result to generate a memory for"
      arg :prompt, :string, description: "optional custom prompt to guide the memory generation"

      resolve &Deployments.workbench_eval_skill/2
    end

    field :create_workbench_webhook, :workbench_webhook do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :workbench_id, non_null(:id), description: "the workbench to create a webhook for"
      arg :attributes, non_null(:workbench_webhook_attributes)

      resolve &Deployments.create_workbench_webhook/2
    end

    @desc "Fetches a workbench webhook by id. Requires read access to the workbench."
    field :get_workbench_webhook, :workbench_webhook do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :id, non_null(:id)

      resolve &Deployments.get_workbench_webhook/2
    end

    field :update_workbench_webhook, :workbench_webhook do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)
      arg :attributes, non_null(:workbench_webhook_attributes)

      resolve &Deployments.update_workbench_webhook/2
    end

    field :delete_workbench_webhook, :workbench_webhook do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.delete_workbench_webhook/2
    end

    field :create_workbench_chatbot, :workbench_chatbot do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :workbench_id, non_null(:id), description: "the workbench to bind a chatbot for"
      arg :attributes, non_null(:workbench_chatbot_attributes)

      resolve &Deployments.create_workbench_chatbot/2
    end

    field :update_workbench_chatbot, :workbench_chatbot do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)
      arg :attributes, non_null(:workbench_chatbot_attributes)

      resolve &Deployments.update_workbench_chatbot/2
    end

    field :delete_workbench_chatbot, :workbench_chatbot do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.delete_workbench_chatbot/2
    end

    @desc "Creates a new workbench job. Requires read access to the workbench."
    field :create_workbench_job, :workbench_job do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :workbench_id, non_null(:id), description: "the workbench to create a job for"
      arg :attributes,   non_null(:workbench_job_attributes), description: "job attributes (e.g. prompt)"

      resolve &Deployments.create_workbench_job/2
    end

    @desc "Queues a prompt to be sent to a workbench job later. Requires prompt access to the job."
    field :create_queued_prompt, :queued_prompt do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :job_id,     non_null(:id), description: "the workbench job to queue a prompt for"
      arg :attributes, non_null(:queued_prompt_attributes)

      resolve &Deployments.create_queued_prompt/2
    end

    @desc "Deletes a queued prompt. Requires prompt access to the queued prompt's job."
    field :delete_queued_prompt, :queued_prompt do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.delete_queued_prompt/2
    end

    field :create_workbench_message, :workbench_job_activity do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :job_id, non_null(:id), description: "the job to create a message for"
      arg :attributes, non_null(:workbench_message_attributes), description: "message attributes (e.g. prompt)"

      resolve &Deployments.create_workbench_message/2
    end

    field :workbench_pr_followup, :workbench_job_activity do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :url,        non_null(:string), description: "the pull request url to create a follow-up message for"
      arg :attributes, non_null(:workbench_message_attributes), description: "message attributes (e.g. prompt)"

      resolve &Deployments.workbench_pr_followup/2
    end

    field :enqueue_workbench_pr_followup, :queued_prompt do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :url,        non_null(:string), description: "the pull request url to queue a follow-up prompt for"
      arg :attributes, non_null(:queued_prompt_attributes), description: "queued prompt attributes"

      resolve &Deployments.enqueue_workbench_pr_followup/2
    end

    @desc "Approves and invokes a pending workbench function activity. Requires read access to the job's workbench."
    field :approve_workbench_job_activity, :workbench_job_activity do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :id, non_null(:id), description: "the workbench job activity to approve"

      resolve &Deployments.approve_workbench_job_activity/2
    end

    @desc "Rejects a pending workbench activity. Requires read access to the job's workbench."
    field :reject_workbench_job_activity, :workbench_job_activity do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :read
      arg :id,     non_null(:id), description: "the workbench job activity to reject"
      arg :reason, :string, description: "optional reason to store as the rejection output"

      resolve &Deployments.reject_workbench_job_activity/2
    end

    @desc "Updates only the topology field on the job's result. Requires read access to the job's workbench; only the job owner may update."
    field :update_workbench_job, :workbench_job do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :job_id,     non_null(:id), description: "the workbench job to update"
      arg :attributes, non_null(:workbench_job_update_attributes),
        description: "attributes to update on the job (only the result topology is accepted)"

      resolve &Deployments.update_workbench_job/2
    end

    @desc "Cancels a workbench job. Allowed for the job owner or users with write access to the workbench."
    field :cancel_workbench_job, :workbench_job do
      middleware Authenticated
      middleware Scope,
        resource: :workbench,
        action: :write
      arg :job_id, non_null(:id), description: "the workbench job to cancel"

      resolve &Deployments.cancel_workbench_job/2
    end
  end

  object :workbench_subscriptions do
    field :workbench_job_delta, :workbench_job_delta do
      arg :id,           :id
      arg :workbench_id, :id

      config fn
        %{id: id}, ctx when is_binary(id) ->
          with {:ok, job} <- Deployments.workbench_job(%{id: id}, ctx),
            do: {:ok, topic: "workbench_jobs:#{job.id}"}

        %{workbench_id: workbench_id}, ctx when is_binary(workbench_id) ->
          with {:ok, _} <- Deployments.workbench(%{id: workbench_id}, ctx),
            do: {:ok, topic: "workbenches:#{workbench_id}:jobs"}

        _, _ ->
          {:error, "Must specify either id or workbench_id"}
      end
    end

    field :workbench_job_activity_delta, :workbench_job_activity_delta do
      arg :job_id, non_null(:id)

      config fn %{job_id: job_id}, ctx ->
        with {:ok, _job} <- Deployments.workbench_job(%{id: job_id}, ctx),
          do: {:ok, topic: "workbench_jobs:#{job_id}:activities"}
      end
    end

    @desc "Queued prompts for a job as they're queued, consumed or deleted. Consumed and deleted prompts no longer belong in the job's queued prompts."
    field :queued_prompt_delta, :queued_prompt_delta do
      arg :job_id, non_null(:id)

      config fn %{job_id: job_id}, ctx ->
        with {:ok, _} <- Deployments.workbench_job(%{id: job_id}, ctx),
          do: {:ok, topic: "workbench_jobs:#{job_id}:queued_prompts"}
      end
    end

    field :workbench_job_thought_delta, :workbench_job_thought_delta do
      arg :job_id, non_null(:id)

      config fn %{job_id: job_id}, ctx ->
        with {:ok, _} <- Deployments.workbench_job(%{id: job_id}, ctx),
          do: {:ok, topic: "workbench_jobs:#{job_id}:thoughts"}
      end
    end

    field :workbench_job_progress, :workbench_job_progress do
      arg :job_id, non_null(:id)

      config fn %{job_id: job_id}, ctx ->
        with {:ok, _} <- Deployments.workbench_job(%{id: job_id}, ctx),
          do: {:ok, topic: "workbench_jobs:#{job_id}:progress"}
      end
    end

    field :workbench_canvas_stream, :workbench_canvas_block do
      arg :activity_id, :id, description: "stream only events within the given activity"
      arg :job_id,      non_null(:id), description: "stream all events within the given job"

      config fn
        %{activity_id: activity_id, job_id: job_id}, ctx when is_binary(activity_id) ->
          with {:ok, _} <- Deployments.workbench_job(%{id: job_id}, ctx),
            do: {:ok, topic: "workbench_jobs:#{job_id}:#{activity_id}:canvas_stream"}
        %{job_id: job_id}, ctx ->
          with {:ok, _} <- Deployments.workbench_job(%{id: job_id}, ctx),
            do: {:ok, topic: "workbench_jobs:#{job_id}:canvas_stream"}
      end
    end

    field :workbench_exec_stream, :workbench_job_exec_stream do
      arg :activity_id, non_null(:id)

      config fn %{activity_id: activity_id}, ctx ->
        with {:ok, _} <- Deployments.workbench_job_activity(%{id: activity_id}, ctx),
          do: {:ok, topic: "workbench_jobs:#{activity_id}:exec_stream"}
      end
    end
  end
end
