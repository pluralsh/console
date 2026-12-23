import Config

config :console, :initialize, true

config :hackney,
  max_connections: 150,
  max_per_host: 20

config :console, ConsoleWeb.Endpoint,
  adapter: Bandit.PhoenixAdapter,
  http: [
    port: 4000,
    http_options: [compress: true],
    http_1_options: [max_header_length: 8192],
    # compress: true,
    # protocol_options: [
    #   max_header_value_length: 8192,
    # ]
  ],
  # force_ssl: [hsts: true, rewrite_on: [:x_forwarded_proto]],
  # cache_static_manifest: "priv/static/cache_manifest.json",
  server: true

config :logger, level: :info

config :goth, json: {:system, "GCP_CREDENTIALS"}

config :console, :consumers, [
  Console.PubSub.Consumers.Recurse,
  Console.PubSub.Consumers.Rtc,
  Console.PubSub.Consumers.Audit,
  Console.PubSub.Consumers.Siem,
  Console.Deployments.PubSub.Broadcast,
  Console.Deployments.PubSub.Pipeline,
  Console.Deployments.PubSub.Notifications,
  Console.Deployments.PubSub.Preview,
  Console.Deployments.PubSub.Email,
  Console.Deployments.PubSub.Governance,
  Console.Deployments.PubSub.Binding,
  Console.PubSub.Consumers.Cache,
  Console.AI.PubSub.Consumer,
  Console.AI.PubSub.Vector.Consumer,
  Console.AI.PubSub.Agent.Consumer,
  Console.Pipelines.Supervisor,
]

config :console, Console.Cron.Scheduler,
  # overlap: false,
  jobs: [
    {"@daily",         {Console.Cron.Jobs, :prune_invites, []}},
    {"0 * * * *",      {Console.Cron.Jobs, :prune_refresh_tokens, []}},
    {"*/5 * * * *",    {Console.Deployments.Cron, :prune_clusters, []}},
    {"*/5 * * * *",    {Console.Deployments.Cron, :prune_services, []}},
    {"*/5 * * * *",    {Console.Deployments.Cron, :install_clusters, []}},
    {"*/30 * * * *",   {Console.Deployments.Cron, :spawn_stack_crons, []}},
    {"*/4 * * * *",    {Console.Deployments.Cron, :scan_pipeline_stages, []}},
    {"*/4 * * * *",    {Console.Deployments.Cron, :scan_pending_promotions, []}},
    {"*/4 * * * *",    {Console.Deployments.Cron, :scan_pending_contexts, []}},
    {"*/5 * * * *",    {Console.Deployments.Cron, :cache_warm, []}},
    {"30 * * * *",     {Console.AI.Cron, :threads, []}},
    # {"0 0 1-31/2 * *", {Console.Deployments.Cron, :backfill_deprecations, []}},
    {"35 * * * *",     {Console.Deployments.Cron, :drain_managed_namespaces, []}},
    {"30 * * * *",     {Console.Deployments.Cron, :migrate_agents, []}},
    {"15 * * * *",     {Console.Deployments.Cron, :update_upgrade_plans, []}},
    {"0 */2 * * *",    {Console.Email.Digest, :normal, []}},
    {"0 0 * * *",      {Console.Deployments.Cron, :rotate_deploy_tokens, []}},
    {"15 0 * * *",     {Console.Deployments.Cron, :prune_revisions, []}},
    {"30 */4 * * *",   {Console.Deployments.Cron, :prune_migrations, []}},
    {"45 0 * * *",     {Console.Deployments.Cron, :prune_logs, []}},
    {"0 1 * * *",      {Console.Deployments.Cron, :prune_notifications, []}},
    {"15 1 * * *",     {Console.Deployments.Cron, :prune_cluster_audit_logs, []}},
    {"0 * * * *",      {Console.Deployments.Cron, :prune_policy, []}},
    {"15 * * * *",     {Console.Deployments.Cron, :prune_vuln_reports, []}},
    {"15 3 * * *",     {Console.Deployments.Cron, :prune_dangling_templates, []}},
    {"30 3 * * *",     {Console.Deployments.Cron, :prune_insight_components, []}},
    {"0 4 * * *",      {Console.Deployments.Cron, :prune_helm_repositories, []}},
    {"0 5 * * *",      {Console.Deployments.Cron, :prune_agent_run_repositories, []}},
    {"0 6 * * *",      {Console.Deployments.Cron, :prune_access_tokens, []}},
    {"0 7 * * *",      {Console.Deployments.Cron, :prune_cluster_upgrades, []}},
    {"0 8 * * *",      {Console.Deployments.Cron, :prune_workbench_jobs, []}},
    {"30 8 * * *",     {Console.Deployments.Cron, :prune_temporary_credential_requests, []}},
    {"0 9 * * *",      {Console.Deployments.Cron, :prune_policy_evaluations, []}},
    {"30 1 * * *",     {Console.Cron.Jobs, :prune_notifications, []}},
    {"45 1 * * *",     {Console.Cron.Jobs, :prune_audits, []}},
    {"0 2 * * *",      {Console.Deployments.Cron, :prune_alerts, []}},
    {"1 0 * * *",      {Console.Deployments.Cron, :prune_preview_environments, []}},
    {"15 2 * * *",     {Console.AI.Cron, :trim, []}},
    {"30 2 * * *",     {Console.AI.Cron, :trim_threads, []}},
    {"45 2 * * *",     {Console.AI.Cron, :trim_mcp_logs, []}},
    {"0 3 * * *",      {Console.AI.Cron, :trim_runs, []}},
    {"15 */2 * * *",   {Console.AI.Cron, :vector_expire, []}},
    {"30 */2 * * *",   {Console.AI.Cron, :vector_index, []}},
    {"0 8 * * *",      {Console.AI.Cron, :vectorize_stacks, []}},
    {"0 9 * * *",      {Console.AI.Cron, :vectorize_workbench_jobs, []}},
    # {"0 10 * * *",     {Console.AI.Cron, :workbench_job_knowledge_backfill, []}},
    {"*/15 * * * *",   {Console.AI.Cron, :workbench_job_eval, []}},
    {"45 2 * * *",     {Console.Cost.Cron, :history, []}},
    {"0 3 * * *",      {Console.Cost.Cron, :prune, []}},
    {"15 3 * * *",     {Console.AI.Cron, :trim_sentinel_runs, []}},
    {"0 0 * * 0",      {Console.AI.Cron, :chats, []}},
    {"45 * * * *",     {Console.AI.Cron, :autokill_sentinel_runs, []}},
    {"*/15 * * * *",   {Console.Devboxes.Cron, :complete_stale_instances, []}},
    {"*/5 * * * *",    {Console.Devboxes.Cron, :deliver_late_answers, []}},
    {"* * * * *",      {Console.Devboxes.Cron, :sweep_mcp_approvals, []}},
    {"* * * * *",      {Console.Devboxes.Cron, :advance_update_campaigns, []}},
    {"0 * * * *",      {Console.Devboxes.Cron, :rotate_workload_identity_keys, []}},
    {"7 * * * *",      {Console.JWT.Keys, :rotate_scheduled, []}},
    {"30 9 * * *",     {Console.Devboxes.Cron, :warn_expiring_credentials, []}},
  ]

config :ex_aws,
  access_key_id: [{:system, "AWS_ACCESS_KEY_ID"}, :pod_identity, {:awscli, "profile_name", 30}, :instance_role],
  secret_access_key: [{:system, "AWS_SECRET_ACCESS_KEY"}, :pod_identity, {:awscli, "profile_name", 30}, :instance_role],
  awscli_auth_adapter: ExAws.STS.AuthCache.AssumeRoleWebIdentityAdapter

config :console, :watchers, [Console.Watchers.Upgrade]

config :console, Console.PromEx,
  metrics_server: [
    port: 9090,
    path: "/metrics", # This is an optional setting and will default to `"/metrics"`
    protocol: :http, # This is an optional setting and will default to `:http`
    pool_size: 5, # This is an optional setting and will default to `5`
    cowboy_opts: [], # This is an optional setting and will default to `[]`
    auth_strategy: :none # This is an optional and will default to `:none`
  ]

config :console,
  prometheus: "http://monitoring-prometheus.monitoring:9090",
  loki: "http://monitoring-loki.monitoring:3100"

# the signing keys are made when a node boots, not by whoever signs in first
config :console, :warm_jwt_keys, true
