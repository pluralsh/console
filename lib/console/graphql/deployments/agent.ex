defmodule Console.GraphQl.Deployments.Agent do
  use Console.GraphQl.Schema.Base
  alias Console.Deployments.Agents
  alias Console.Schema.{AgentRuntime, AgentRun, AgentRunUpload}
  alias Console.GraphQl.Resolvers.{Deployments, User}
  alias Console.Uploads

  ecto_enum :agent_runner_type, AgentRuntime.RunnerType
  ecto_enum :agent_runtime_type, AgentRuntime.Type
  ecto_enum :agent_run_status, AgentRun.Status
  ecto_enum :agent_run_mode, AgentRun.Mode
  ecto_enum :agent_review_depth, AgentRun.ReviewDepth
  ecto_enum :agent_message_tool_state, Console.Schema.AgentMessage.ToolState
  ecto_enum :agent_run_language, AgentRun.Language

  enum :agent_review_confidence do
    value :a
    value :b
    value :c
    value :d
    value :e
    value :f
  end

  enum :agent_review_priority do
    value :p0
    value :p1
    value :p2
    value :p3
  end

  input_object :agent_runtime_attributes do
    field :runner_type, :agent_runner_type, description: "where coding agent turns execute"
    field :devbox,      :string, description: "name of the devbox registered in the runtime cluster"
    field :snapshot_id, :id, description: "optional snapshot to restore for a devbox run"
    field :name,                 non_null(:string), description: "the name of this runtime"
    field :type,                 non_null(:agent_runtime_type), description: "the type of this runtime"
    field :cluster_id,           :id,
      description: "the cluster this runtime is running on (required for user-authenticated upserts)"
    field :create_bindings,      list_of(:agent_binding_attributes), description: "the policy for creating runs on this runtime"
    field :ai_proxy,             :boolean, description: "whether this runtime uses the built-in Plural AI proxy"
    field :default,              :boolean, description: "whether this is the default runtime for coding agents"
    field :allowed_repositories, list_of(:string), description: "the git repositories allowed to be used with this runtime"
    field :babysit_interval,     :integer, description: "default interval in seconds between babysit checks for runs on this runtime"
    field :scm_connection,       :string, description: "the name of the scm connection to use for this runtime"
    field :additional_scm_connections, list_of(:string),
      description: "names of further scm connections for runs against repositories the runtime's own connection doesn't serve, searched in order after it"
    field :model,                :workbench_job_model_attributes, description: "default model override for runs on this runtime"
    field :target_service_account, :string, description: "the service account this runtime's agent run pods run as when its pod template chooses one, reported by the operator so the console can verify their workload identity"
    field :target_namespace,     :string, description: "the namespace the deployment operator runs this runtime's agent run pods in, reported by the operator so the console can verify their workload identity"
  end

  input_object :agent_binding_attributes do
    field :user_email, :string, description: "the email of the user this binding is for"
    field :group_name, :string, description: "the name of the group this binding is for"
  end

  input_object :agent_run_attributes do
    field :prompt,           non_null(:string), description: "the prompt to give to the agent"
    field :repository,       non_null(:string), description: "the repository the agent will be working in"
    field :branch,           :string, description: "the branch this agent run should operate on (if not set, the repository default branch is used)"
    field :mode,             non_null(:agent_run_mode), description: "the mode of the agent run"
    field :review_depth,     :agent_review_depth, description: "how deeply a review run should explore adjacent code"
    field :language,         :agent_run_language, description: "the programming language used in the agent run"
    field :language_version, :string, description: "the version of the language to use, if you wish to specify"
    field :flow_id,          :id, description: "the flow this agent run is associated with"
    field :babysit,          :boolean, description: "whether babysit mode is enabled for this run"
    field :babysit_interval, :integer, description: "interval in seconds between babysit checks for this run"
    field :approval,         :boolean, description: "whether this run requires approval before continuing"
  end

  input_object :agent_run_status_attributes do
    field :status,           non_null(:agent_run_status), description: "the status of this agent run"
    field :prompt_id,        :id, description: "the queued prompt the harness is starting"
    field :messages,         list_of(:agent_message_attributes),
      description: "ignored, messages are created with createAgentMessage",
      deprecate: "use createAgentMessage instead"
    field :error,            :string, description: "the error reason of the agent run"
    field :pod_reference,    :namespaced_name, description: "the kubernetes pod this agent is running on"
    field :head_branch,      :string, description: "the head branch this agent run has created for its pull request"
    field :babysit,          :boolean, description: "whether babysit mode is enabled for this run"
    field :babysit_interval, :integer, description: "interval in seconds between babysit checks for this run"
    field :approval,         :boolean, description: "whether this run requires approval before continuing"
    field :approved_at,      :datetime, description: "when this run was approved"
    field :consumed,         :id, description: "the agent run this run consumed"
    field :followup_pr_url,  :string, description: "the pull request URL this follow-up run is targeting"
    field :skills,           list_of(:agent_skill_attributes), description: "the skills available to this agent run"
    field :usage,            :ai_usage_attributes, description: "token and cost usage for this agent run"
  end

  input_object :ai_usage_attributes do
    field :input_tokens,     :integer, description: "input tokens consumed by this run"
    field :output_tokens,    :integer, description: "output tokens produced by this run"
    field :total_tokens,     :integer, description: "total tokens consumed by this run"
    field :cached_tokens,    :integer, description: "cached input tokens used by this run"
    field :reasoning_tokens, :integer, description: "reasoning tokens produced by this run"
    field :input_cost,       :float, description: "input token cost for this run"
    field :output_cost,      :float, description: "output token cost for this run"
    field :total_cost,       :float, description: "total token cost for this run"
  end

  input_object :agent_pull_request_attributes do
    field :title,       non_null(:string), description: "the title of the pull request"
    field :body,        non_null(:string), description: "the body of the pull request"
    field :base,        non_null(:string), description: "the base branch of the pull request"
    field :head,        non_null(:string), description: "the head branch of the pull request"
    field :commit_shas, list_of(:commit_sha_attributes), description: "the commit shas of the pull request"
    field :difficulty,  :pull_request_difficulty_attributes, description: "the classified type and changed line count of the pull request"
  end

  input_object :agent_pr_review_attributes do
    field :url,                non_null(:string), description: "the URL of the pull request being reviewed"
    field :confidence,         non_null(:agent_review_confidence),
      description: "the PR's A-F mergeability grade, not the reviewer's confidence: A is merge-ready, B has only minor non-blocking concerns, C or lower requires changes before merge"
    field :summary,            non_null(:string), description: "a summary of the pull request review"
    field :confidence_comment, non_null(:string),
      description: "an explanation of the mergeability grade based on findings and blockers; do not describe review certainty"
    field :files,              list_of(:agent_pr_review_file_attributes), description: "file-level summaries"
    field :comments,           list_of(:agent_pr_review_comment_attributes), description: "up to three inline review findings"
  end

  input_object :agent_pr_review_file_attributes do
    field :filename, non_null(:string), description: "the repository-relative filename"
    field :summary,  non_null(:string), description: "a summary of the changes to this file"
  end

  input_object :agent_pr_review_comment_attributes do
    field :filename, non_null(:string), description: "the repository-relative filename"
    field :line,     non_null(:integer), description: "the new-file line where the finding begins"
    field :end_line, :integer, description: "the optional new-file line where the finding ends"
    field :title,    non_null(:string), description: "the concise title of the inline finding"
    field :body,     non_null(:string), description: "the detailed inline review comment"
    field :priority, non_null(:agent_review_priority), description: "the P0-P3 finding priority"
  end

  input_object :commit_sha_attributes do
    field :sha,    non_null(:string), description: "the sha of the commit"
    field :branch, non_null(:string), description: "the branch of the commit"
  end

  input_object :agent_todo_attributes do
    field :title,       non_null(:string), description: "the title of the todo"
    field :description, non_null(:string), description: "the description of the todo"
    field :done,        non_null(:boolean), description: "whether the todo is done"
  end

  input_object :agent_analysis_attributes do
    field :summary,  non_null(:string), description: "the summary of the analysis"
    field :analysis, non_null(:string), description: "the analysis of the agent run"
    field :bullets,  list_of(:string), description: "the bullets of the analysis"
  end

  input_object :agent_skill_attributes do
    field :name,        non_null(:string), description: "the name of the skill"
    field :description, :string, description: "the description of the skill"
    field :contents,    non_null(:string), description: "the contents of the skill"
  end

  input_object :agent_run_upload_attributes do
    field :session,          :upload, description: "the agent session recording"
    field :screen_recording, :upload, description: "a screen recording of the agent run"
    field :patch,            :upload, description: "a patch file generated by the agent run"
  end

  input_object :agent_message_attributes do
    field :message,  non_null(:string), description: "the message to send to the agent"
    field :role,     non_null(:ai_role), description: "the role of the message"
    field :cost,     :agent_message_cost_attributes
    field :metadata, :agent_message_metadata_attributes
  end

  input_object :agent_message_output_attributes do
    field :message_id, non_null(:id), description: "the command message this output belongs to"
    field :stdout,     :string, description: "the command standard output"
    field :stderr,     :string, description: "the command standard error"
  end

  input_object :agent_message_cost_attributes do
    field :total,  non_null(:float), description: "the total cost of the message"
    field :tokens, :agent_message_tokens_attributes, description: "the tokens of the message"
  end

  input_object :agent_message_tokens_attributes do
    field :input,     :float, description: "the input tokens of the message"
    field :output,    :float, description: "the output tokens of the message"
    field :reasoning, :float, description: "the reasoning tokens of the message"
  end

  input_object :agent_message_metadata_attributes do
    field :started_at,   :datetime, description: "when the tool/message started, eg when create time differs from tool start"
    field :completed_at, :datetime, description: "when the message completed, eg for command based tool calls that take a while"
    field :reasoning,    :agent_message_reasoning_attributes, description: "the reasoning of the message"
    field :file,         :agent_message_file_attributes, description: "the file of the message"
    field :tool,         :agent_message_tool_attributes, description: "the tool of the message"
  end

  input_object :agent_message_reasoning_attributes do
    field :text,  :string, description: "the text of the reasoning"
    field :start, :integer, description: "the start of the reasoning"
    field :end,   :integer, description: "the end of the reasoning"
  end

  input_object :agent_message_file_attributes do
    field :name,  :string, description: "the name of the file"
    field :text,  :string, description: "the text of the file"
    field :start, :integer, description: "the start of the file"
    field :end,   :integer, description: "the end of the file"
  end

  input_object :agent_message_tool_attributes do
    field :name,   :string, description: "the name of the tool"
    field :state,  :agent_message_tool_state, description: "the state of the tool"
    field :input,  :string, description: "the input of the tool"
    field :output, :string, description: "the output of the tool"
  end

  object :agent_runtime do
    field :runner_type, non_null(:agent_runner_type)
    field :id,                   non_null(:id)
    field :name,                 non_null(:string), description: "the name of this runtime"
    field :type,                 non_null(:agent_runtime_type), description: "the type of this runtime"
    field :ai_proxy,             :boolean, description: "whether this runtime uses the built-in Plural AI proxy"
    field :default,              :boolean, description: "whether this is the default runtime for coding agents"
    field :allowed_repositories, list_of(:string), description: "the git repositories allowed to be used with this runtime"
    field :babysit_interval,     :integer, description: "default interval in seconds between babysit checks for runs on this runtime"
    field :model,                :workbench_job_model, description: "default model override for runs on this runtime"

    field :cluster,         :cluster, resolve: dataloader(Deployments), description: "the cluster this runtime is running on"
    field :create_bindings, list_of(:policy_binding), resolve: dataloader(Deployments), description: "the policy for creating runs on this runtime"

    connection field :pending_runs, node_type: :agent_run do
      middleware ClusterAuthenticated

      resolve &Deployments.pending_agent_runs/3
    end

    timestamps()
  end

  object :devbox_agent_run_turn do
    field :state, non_null(:string)
    field :error, :string
  end

  object :agent_run do
    field :runner_type, non_null(:agent_runner_type)
    field :devbox_instance_id, :id, resolve: &Deployments.devbox_run_binding/3
    field :devbox_instance_session_id, :id, resolve: &Deployments.devbox_run_binding/3
    field :devbox_workbench_id, :id, resolve: &Deployments.devbox_run_binding/3
    field :id,               non_null(:id)
    field :prompt,           non_null(:string), description: "the prompt this agent was given"
    field :repository,       non_null(:string), description: "the repository the agent will be working in",
      resolve: &Deployments.agent_repository/3
    field :branch,           :string, description: "the branch this agent run is operating on (if not set, use default branch on clone)"
    field :head_branch,      :string, description: "the head branch this agent run has created for its pull request"
    field :status,           non_null(:agent_run_status), description: "the status of this agent run"
    field :mode,             non_null(:agent_run_mode), description: "the mode of the agent run"
    field :review_depth,     :agent_review_depth, description: "how deeply a review run should explore adjacent code"
    field :pod_reference,    :agent_pod_reference, description: "the kubernetes pod this agent is running on"
    field :error,            :string, description: "the error reason of the agent run"
    field :shared,           :boolean, description: "whether this agent run is shared"
    field :babysit,          :boolean, description: "whether babysit mode is enabled for this run"
    field :babysit_interval, :integer, description: "interval in seconds between babysit checks for this run"
    field :approval,         :boolean, description: "whether this run requires approval before continuing"
    field :approved_at,      :datetime, description: "when this run was approved"
    field :consumed,         :id, description: "the agent run this run consumed"
    field :followup,         :boolean, description: "whether this run is a follow-up to a pull request"
    field :followup_pr_url,  :string, description: "the pull request URL this follow-up run is targeting"
    field :language,         :agent_run_language, description: "the programming language used in the agent run"
    field :language_version, :string, description: "the version of the language to use, if you wish to specify"
    field :usage, :agent_run_usage, resolve: &Deployments.agent_run_usage/3,
      description: "token and cost usage for this agent run"

    field :analysis, :agent_analysis, description: "the analysis of the agent run"
    field :skills,   list_of(:agent_skill), description: "the skills available to this agent run"
    field :todos,    list_of(:agent_todo), description: "the todos of the agent run"

    field :scm_creds,    :scm_creds, resolve: &Deployments.agent_scm_credentials/3
    field :plural_creds, :plural_creds, resolve: &Deployments.agent_plural_creds/3
    field :workbench_mcp_url, :string,
      resolve: fn run, _, _ -> Agents.workbench_mcp_url(run) end,
      description: "the MCP endpoint for the workbench that spawned this run, if any"

    @desc "the kubernetes pod running this agent (should only be fetched lazily as this is a heavy operation)"
    field :pod, :pod do
      resolve fn run, _, _ -> Agents.run_pod(run) end
    end

    field :prompts,  list_of(:agent_prompt), resolve: dataloader(Deployments), description: "the prompts this agent run has received"
    field :attachments, list_of(:attachment), resolve: dataloader(Deployments), description: "files attached to this agent run's initial prompt, downloadable by its harness"
    field :messages, list_of(:agent_message), resolve: dataloader(Deployments), description: "the messages this agent run has generated during its run"
    field :upload,   :agent_run_upload, resolve: dataloader(Deployments), description: "the upload bundle this agent run has generated"
    field :runtime,  :agent_runtime, resolve: dataloader(Deployments), description: "the runtime this agent is using"
    field :user,     :user,          resolve: dataloader(User), description: "the user who initiated this agent run"
    field :flow,     :flow,          resolve: dataloader(Deployments), description: "the flow this agent is associated with"

    field :workbench_job, :workbench_job,
      resolve: dataloader(Deployments),
      description: "the workbench job this agent run was spawned from, if any"

    field :pull_requests, list_of(:pull_request),
      resolve: dataloader(Deployments),
      description: "the pull requests this agent run has created"

    timestamps()
  end

  @desc "A history of prompts attached to this agent run.  The ids are unique and monotonic, and can be used for ordering"
  object :agent_prompt_history do
    field :id,          non_null(:id)
    field :prompt,      non_null(:string), description: "the prompt to give this agent run"

    timestamps()
  end

  object :scm_creds do
    field :type,     :scm_type, description: "the type of the scm connection"
    field :base_url, :string, description: "the base url of the scm connection"
    field :username, non_null(:string)
    field :token,    non_null(:string)
    field :expires_at, :datetime, description: "when the token expires, for short-lived tokens like github app installation tokens"
    field :proxy,    :http_proxy_configuration, description: "the proxy to use for git and SCM API requests"

    field :exa_key, :string, description: "the exa key for the agent", resolve: fn
      _, _, _ -> {:ok, Console.conf(:exa_api_key)}
    end
  end

  object :agent_pod_reference do
    field :name,      non_null(:string)
    field :namespace, non_null(:string)
  end

  object :agent_run_usage do
    field :input_tokens,     :integer, description: "input tokens consumed by this run"
    field :output_tokens,    :integer, description: "output tokens produced by this run"
    field :total_tokens,     :integer, description: "total tokens consumed by this run"
    field :cached_tokens,    :integer, description: "cached input tokens used by this run"
    field :reasoning_tokens, :integer, description: "reasoning tokens produced by this run"
    field :input_cost,       :float, description: "input token cost for this run"
    field :output_cost,      :float, description: "output token cost for this run"
    field :total_cost,       :float, description: "total token cost for this run"
  end

  object :agent_analysis do
    field :summary,  non_null(:string), description: "the summary of the analysis"
    field :analysis, non_null(:string), description: "the analysis of the agent run"
    field :bullets,  list_of(:string), description: "quick bullet points to summarize the analysis"
  end

  object :agent_skill do
    field :name,        non_null(:string), description: "the name of the skill"
    field :description, :string, description: "the description of the skill"
    field :contents,    non_null(:string), description: "the contents of the skill"
  end

  object :agent_todo do
    field :title,       non_null(:string), description: "the title of the todo"
    field :description, non_null(:string), description: "the description of the todo"
    field :done,        :boolean, description: "whether the todo is done"
  end

  object :agent_message do
    field :id,       non_null(:id)
    field :role,     non_null(:ai_role), description: "the role of the message (system, assistant, user)"
    field :message,  non_null(:string), description: "the message to send to the agent"
    field :seq,      non_null(:integer), description: "the sequence number of the message"
    field :cost,     :agent_message_cost, description: "the cost of the message"
    field :metadata, :agent_message_metadata, description: "the metadata of the message"

    timestamps()
  end

  object :agent_message_output do
    field :message_id,   non_null(:id), description: "the command message this output belongs to"
    field :agent_run_id, non_null(:id), description: "the agent run this output belongs to"
    field :stdout,       :string, description: "the command standard output"
    field :stderr,       :string, description: "the command standard error"
  end

  object :agent_prompt do
    field :id,     non_null(:id)
    field :prompt, non_null(:string), description: "the prompt to give this agent run"
    field :seq,    non_null(:integer), description: "the sequence number of the prompt"

    field :attachments, list_of(:attachment), resolve: dataloader(Deployments), description: "files attached to this prompt"

    timestamps()
  end

  object :agent_message_cost do
    field :total,  non_null(:float), description: "the total cost of the message"
    field :tokens, :agent_message_tokens, description: "the tokens of the message"
  end

  object :agent_message_tokens do
    field :input,     :float, description: "the input tokens of the message"
    field :output,    :float, description: "the output tokens of the message"
    field :reasoning, :float, description: "the reasoning tokens of the message"
  end

  object :agent_message_metadata do
    field :started_at,   :datetime, description: "when the tool/message started"
    field :completed_at, :datetime, description: "when the message completed"
    field :reasoning, :agent_message_reasoning, description: "the reasoning of the message"
    field :file,      :agent_message_file, description: "the file of the message"
    field :tool,      :agent_message_tool, description: "the tool of the message"
  end

  object :agent_message_reasoning do
    field :text,  :string, description: "the text of the reasoning"
    field :start, :integer, description: "the start of the reasoning"
    field :end,   :integer, description: "the end of the reasoning"
  end

  object :agent_message_file do
    field :name,  :string, description: "the name of the file"
    field :text,  :string, description: "the text of the file"
    field :start, :integer, description: "the start of the file"
    field :end,   :integer, description: "the end of the file"
  end

  object :agent_message_tool do
    field :name,   :string, description: "the name of the tool"
    field :state,  :agent_message_tool_state, description: "the state of the tool"
    field :input,  :string, description: "the input of the tool"
    field :output, :string, description: "the output of the tool"
  end

  object :agent_run_upload do
    field :id, non_null(:id)

    field :session, :string, description: "url for the agent session recording",
      resolve: &upload_url/3
    field :screen_recording, :string, description: "url for the screen recording",
      resolve: &upload_url/3
    field :patch, :string, description: "url for the patch file",
      resolve: &upload_url/3

    field :agent_run, :agent_run, resolve: dataloader(Deployments),
      description: "the agent run these uploads belong to"

    timestamps()
  end

  @desc "A repository that has been used by an agent run in the past, useful for typeaheads and dropdowns"
  object :agent_run_repository do
    field :id, non_null(:id)
    field :url, non_null(:string), description: "the url of the repository"
    field :last_used_at, :datetime, description: "the last time the repository was used"

    timestamps()
  end

  connection node_type: :agent_runtime
  connection node_type: :agent_run
  connection node_type: :agent_run_repository

  delta :agent_message
  delta :agent_message_output
  delta :agent_run

  object :public_agent_queries do
    field :agent_runtime, :agent_runtime do
      middleware Authenticated, :cluster
      arg :id,         :id
      arg :name,       :string
      arg :cluster_id, :id

      resolve &Deployments.agent_runtime/2
    end

    field :agent_run, :agent_run do
      middleware Authenticated, :cluster
      middleware Scope, resource: :agent_run, action: :read
      arg :id, non_null(:id)

      resolve &Deployments.agent_run/2
    end
  end

  object :public_agent_mutations do
    field :upsert_agent_runtime, :agent_runtime do
      middleware Authenticated, :cluster
      arg :attributes, non_null(:agent_runtime_attributes)

      resolve &Deployments.upsert_agent_runtime/2
    end

    field :delete_agent_runtime, :agent_runtime do
      middleware ClusterAuthenticated
      arg :id, non_null(:id)

      resolve &Deployments.delete_agent_runtime/2
    end

    field :devbox_agent_run_turn, :devbox_agent_run_turn do
      middleware ClusterAuthenticated
      middleware Scope, resource: :agent_run, action: :write
      arg :id, non_null(:id)
      arg :key, non_null(:string)
      arg :prompt, non_null(:string)
      resolve &Deployments.devbox_agent_run_turn/2
    end

    field :update_agent_run, :agent_run do
      middleware ClusterAuthenticated
      middleware Scope, resource: :agent_run, action: :write
      arg :id, non_null(:id)
      arg :attributes, non_null(:agent_run_status_attributes)

      resolve &Deployments.update_agent_run/2
    end

    field :update_agent_run_analysis, :agent_run do
      middleware Authenticated
      arg :id, non_null(:id)
      arg :attributes, non_null(:agent_analysis_attributes)

      resolve &Deployments.update_agent_run_analysis/2
    end

    field :update_agent_run_todos, :agent_run do
      middleware Authenticated
      arg :id, non_null(:id)
      arg :todos, list_of(:agent_todo_attributes)

      resolve &Deployments.update_agent_run_todos/2
    end

    field :create_agent_message, :agent_message do
      middleware ClusterAuthenticated
      middleware Scope, resource: :agent_run, action: :write
      arg :run_id, non_null(:id)
      arg :attributes, non_null(:agent_message_attributes)

      resolve &Deployments.create_agent_message/2
    end

    field :agent_message_output, :agent_message_output do
      middleware ClusterAuthenticated
      middleware Scope, resource: :agent_run, action: :write
      arg :attributes, non_null(:agent_message_output_attributes)

      resolve &Deployments.agent_message_output/2
    end

    field :update_agent_message, :agent_message do
      middleware ClusterAuthenticated
      middleware Scope, resource: :agent_run, action: :write
      arg :id, non_null(:id)
      arg :attributes, non_null(:agent_message_attributes)

      resolve &Deployments.update_agent_message/2
    end

    field :create_agent_run_upload, :agent_run_upload do
      middleware ClusterAuthenticated
      middleware Scope, resource: :agent_run, action: :write
      arg :run_id, non_null(:id)
      arg :attributes, non_null(:agent_run_upload_attributes)

      resolve &Deployments.create_agent_run_upload/2
    end
  end

  object :agent_queries do
    field :shared_agent_run, :agent_run do
      middleware Authenticated
      middleware Scope,
        resource: :agent,
        action: :read
      arg :id, non_null(:id)

      resolve &Deployments.shared_agent_run/2
    end

    connection field :agent_runtimes, node_type: :agent_runtime do
      middleware Authenticated
      middleware Scope,
        resource: :agent,
        action: :read
      arg :q,    :string
      arg :type, :agent_runtime_type

      resolve &Deployments.agent_runtimes/2
    end

    connection field :agent_runs, node_type: :agent_run do
      middleware Authenticated
      middleware Scope,
        resource: :agent,
        action: :read
      arg :runtime_id, :id
      arg :status,     :agent_run_status, description: "filter runs by status"

      resolve &Deployments.agent_runs/2
    end

    connection field :agent_run_repositories, node_type: :agent_run_repository do
      middleware Authenticated
      middleware Scope,
        resource: :agent,
        action: :read
      arg :q, :string

      resolve &Deployments.agent_run_repositories/2
    end
  end

  object :agent_mutations do
    field :cancel_agent_run, :agent_run do
      middleware Authenticated
      middleware Scope,
        resource: :agent,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.cancel_agent_run/2
    end

    field :approve_agent_run, :agent_run do
      middleware Authenticated
      middleware Scope,
        resource: :agent,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.approve_agent_run/2
    end

    field :create_agent_run, :agent_run do
      middleware Authenticated
      middleware Scope,
        resource: :agent,
        action: :write
      arg :runtime_id, non_null(:id)
      arg :attributes, non_null(:agent_run_attributes)

      resolve &Deployments.create_agent_run/2
    end

    field :create_agent_run_prompt, :agent_prompt_history do
      middleware Authenticated
      middleware Scope,
        resource: :agent,
        action: :write
      arg :id,          non_null(:id)
      arg :prompt,      non_null(:string)
      arg :attachments, list_of(:upload), description: "files to attach to this prompt, only supported for agent runs spawned by a workbench"
      arg :files,       list_of(:string), description: "sandbox paths (eg /workbench/reports/summary.md) of existing workbench files to attach to this prompt, only supported for agent runs spawned by a workbench"

      resolve &Deployments.create_agent_run_prompt/2
    end

    field :share_agent_run, :agent_run do
      middleware Authenticated
      middleware Scope,
        resource: :agent,
        action: :write
      arg :id, non_null(:id)
      arg :shared, non_null(:boolean)

      resolve &Deployments.share_agent_run/2
    end

    field :agent_pull_request, :pull_request do
      middleware Authenticated
      arg :run_id,     non_null(:id)
      arg :attributes, non_null(:agent_pull_request_attributes)

      resolve &Deployments.agent_pull_request/2
    end

    field :agent_pr_review, :pull_request do
      middleware Authenticated
      arg :run_id, non_null(:id)
      arg :attributes, non_null(:agent_pr_review_attributes)

      resolve &Deployments.agent_pr_review/2
    end
  end

  defp upload_url(%AgentRunUpload{} = upload, _, %{definition: %{schema_node: %{identifier: field}}}) do
    upload_url(upload, field)
  end

  defp upload_url(%AgentRunUpload{} = upload, _, %{definition: %{identifier: field}}) do
    upload_url(upload, field)
  end

  defp upload_url(%AgentRunUpload{} = upload, field) do
    case Map.get(upload, field) do
      nil -> {:ok, nil}
      file -> {:ok, Uploads.url({file, upload}, :original, signed: true)}
    end
  end

  object :public_agent_subscriptions do
    field :agent_run_delta, :agent_run_delta do
      middleware Scope, resource: :agent_run, action: :read
      arg :id, non_null(:id)

      config fn args, ctx ->
        ctx = Console.Middleware.Scope.scope_context(ctx, resource: :agent_run, action: :read)
        with {:ok, run} <- Deployments.agent_run(args, ctx),
          do: {:ok, topic: "agent_runs:#{run.id}"}
      end
    end
  end

  object :agent_subscriptions do
    field :agent_message_delta, :agent_message_delta do
      arg :run_id, non_null(:id)

      config fn %{run_id: run_id}, ctx ->
        with {:ok, run} <- Deployments.agent_run(%{id: run_id}, ctx),
          do: {:ok, topic: "agent_runs:msgs:#{run.id}"}
      end
    end

    field :agent_run_delta, :agent_run_delta do
      arg :id, non_null(:id)

      config fn args, ctx ->
        with {:ok, run} <- Deployments.agent_run(args, ctx),
          do: {:ok, topic: "agent_runs:#{run.id}"}
      end
    end

    field :agent_message_output_delta, :agent_message_output_delta do
      arg :run_id, non_null(:id)

      config fn %{run_id: run_id}, ctx ->
        with {:ok, run} <- Deployments.agent_run(%{id: run_id}, ctx),
          do: {:ok, topic: "agent_messages:#{run.id}:outputs"}
      end
    end
  end
end
