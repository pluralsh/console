defmodule Console.GraphQl.Deployments.Stack do
  use Console.GraphQl.Schema.Base
  alias Console.Schema.{Stack, RunStep, StackRun, StackPolicy}
  alias Console.Deployments.Stacks
  alias Console.GraphQl.Resolvers.{Deployments, User}

  ecto_enum :stack_status,       Stack.Status
  ecto_enum :stack_type,         Stack.Type
  ecto_enum :step_status,        RunStep.Status
  ecto_enum :step_stage,         RunStep.Stage
  ecto_enum :policy_engine_type, Stack.PolicyEngine.Type
  ecto_enum :approval_result,    StackRun.ApprovalResult
  ecto_enum :stack_policy_type,  StackPolicy.Type

  input_object :stack_attributes do
    field :name,           non_null(:string), description: "the name of the stack"
    field :type,           non_null(:stack_type), description: "A type for the stack, specifies the tool to use to apply it"
    field :repository_id,  non_null(:id), description: "The repository to source IaC from"
    field :cluster_id,     non_null(:id), description: "The cluster on which the terraform will be applied"
    field :git,            non_null(:git_ref_attributes), description: "reference w/in the repository where the IaC lives"
    field :job_spec,       :gate_job_attributes, description: "optional k8s job configuration for the job that will apply this stack"
    field :configuration,  :stack_configuration_attributes, description: "version/image config for the tool you're using"
    field :approval,       :boolean, description: "whether to require approval"
    field :manage_state,   :boolean, description: "whether you want Plural to manage your terraform state for this stack"
    field :workdir,        :string, description: "the subdirectory you want to run the stack's commands w/in"
    field :actor_id,       :id, description: "user id to use for default Plural authentication in this stack"
    field :project_id,     :id, description: "the project id this stack will belong to"
    field :parent_id,      :id, description: "the parent service this stack was created w/in"
    field :connection_id,  :id, description: "id of an scm connection to use for pr callbacks"
    field :definition_id,  :id, description: "the id of a stack definition to use"
    field :cron,           :stack_cron_attributes, description: "a cron to spawn runs for this stack"
    field :variables,      :json, description: "arbitrary variables to pass into the stack"
    field :policy_engine,  :policy_engine_attributes
    field :agent_id,       :string, description: "the agent id this stack is associated with"
    field :interval,       :string, description: "the interval at which the stack will be reconciled, default is 5m"

    field :read_bindings,  list_of(:policy_binding_attributes)
    field :write_bindings, list_of(:policy_binding_attributes)

    field :tags,               list_of(:tag_attributes)
    field :files,              list_of(:stack_file_attributes)
    field :environment,        list_of(:stack_environment_attributes)
    field :observable_metrics, list_of(:observable_metric_attributes)
  end

  input_object :stack_configuration_attributes do
    field :image,       :string, description: "optional custom image you might want to use"
    field :version,     :string, description: "the semver of the tool you wish to use"
    field :tag,         :string, description: "the docker image tag you wish to use if you're customizing the version"
    field :hooks,       list_of(:stack_hook_attributes), description: "the hooks to customize execution for this stack"
    field :terraform,   :terraform_configuration_attributes, description: "the terraform configuration for this stack"
    field :terragrunt,  :terragrunt_configuration_attributes, description: "the terragrunt configuration for this stack"
    field :pulumi,      :pulumi_configuration_attributes, description: "the pulumi configuration for this stack"
    field :ansible,     :ansible_configuration_attributes, description: "the ansible configuration for this stack"
    field :ai_approval, :ai_approval_attributes, description: "the ai approval configuration for this stack"
  end

  input_object :stack_overrides_attributes do
    field :terraform,  :terraform_configuration_attributes, description: "the terraform configuration for this stack"
    field :terragrunt, :terragrunt_configuration_attributes, description: "the terragrunt configuration for this stack"
    field :pulumi,     :pulumi_configuration_attributes, description: "the pulumi configuration for this stack"
  end

  input_object :stack_hook_attributes do
    field :cmd,          non_null(:string), description: "a script hook to run at a stage"
    field :args,         list_of(:string), description: "args for `cmd`"
    field :after_stage,  non_null(:step_stage), description: "the stage to run this hook before"
  end

  input_object :terraform_configuration_attributes do
    field :parallelism,   :integer, description: "equivalent to the -parallelism flag in terraform"
    field :refresh,       :boolean, description: "equivalent to the -refresh flag in terraform"
    field :approve_empty, :boolean, description: "whether to auto-approve a plan if there are no changes, preventing a stack from being blocked"
    field :tofu, :boolean, description: "whether to use OpenTofu instead of Terraform for this stack"
    field :tofu_registry, :boolean, description: "whether to use the OpenTofu registry for provider and module sources"
  end

  input_object :terragrunt_configuration_attributes do
    field :parallelism,   :integer, description: "equivalent to the -parallelism flag passed through to the underlying terraform/tofu invocation"
    field :refresh,       :boolean, description: "equivalent to the -refresh flag passed through to the underlying terraform/tofu invocation"
    field :approve_empty, :boolean, description: "whether to auto-approve a plan if there are no changes, preventing a stack from being blocked"
    field :run_all,       :boolean, description: "whether to run terragrunt across every unit under the stack folder"
  end

  input_object :pulumi_configuration_attributes do
    field :parallel,      :integer, description: "equivalent to the --parallel flag in pulumi preview, up, and destroy"
    field :refresh,       :boolean, description: "equivalent to the --refresh flag in pulumi preview, up, and destroy"
    field :approve_empty, :boolean, description: "whether to auto-approve a plan if there are no changes, preventing a stack from being blocked"
    field :stack,         :string, description: "equivalent to the --stack flag in pulumi preview, up, and destroy"
    field :backend_url,   :string, description: "optional opaque URL passed to pulumi login for the state backend; when omitted, Pulumi Cloud is used. Supports self-hosted Pulumi Cloud, S3, GCS, Azure Blob, and other Pulumi-supported login URLs"
  end

  input_object :ansible_configuration_attributes do
    field :playbook,         :string, description: "the playbook to run"
    field :inventory,        :string, description: "The ansible inventory file to use. we recommend checking this into git alongside your playbook files"
    field :additional_args,  list_of(:string), description: "additional args for the playbook"
    field :private_key_file, :string, description: "path to the private key file for SSH authentication"
    field :config_file,      :string, description: "path to the ansible config file to use"
    field :supports_check,   :boolean, description: "whether the ansible playbook supports the check flag"
    field :delete_playbook,  :string, description: "the playbook to run when deleting the stack"
  end

  input_object :ai_approval_attributes do
    field :enabled,       non_null(:boolean)
    field :ignore_cancel, non_null(:boolean)
    field :git,           non_null(:git_ref_attributes)
    field :file,          non_null(:string)
  end

  input_object :stack_cron_attributes do
    field :crontab,      non_null(:string), description: "the crontab to use for spawning stack runs"
    field :auto_approve, :boolean, description: "whether you want to auto approve any changes spawned by the cron worker"
    field :overrides,    :stack_overrides_attributes, description: "configuration overrides for the cron run"
    field :track_ref,    :boolean, description: "whether to track the stack's ref exactly on cron runs versus the last detected commit"
  end

  input_object :policy_engine_attributes do
    field :type,              non_null(:policy_engine_type), description: "the policy engine to use with this stack"
    field :custom_policies, :boolean, description: "whether to use custom policies from the repository"
    field :max_severity,      :vuln_severity, description: "the maximum allowed severity without failing the stack run"
    field :repository_id,    :id, description: "optional repository to source policy configuration from"
    field :git,               :git_ref_attributes, description: "git reference within the policy repository or stack repository"
  end

  input_object :stack_run_attributes do
    field :status,              non_null(:stack_status), description: "The status of this run"
    field :job_ref,             :namespaced_name, description: "the reference to the k8s job running this stack"
    field :state,               :stack_state_attributes, description: "The state from this runs plan or apply"
    field :output,              list_of(:stack_output_attributes), description: "Output generated by this run"
    field :errors,              list_of(:service_error_attributes), description: "Any errors detected when trying to run this stack"
    field :cancellation_reason, :string, description: "Why you decided to cancel this run"
    field :violations,          list_of(:stack_policy_violation_attributes), description: "the violations detected by the policy engine"
    field :infracost_resources, list_of(:stack_infracost_resource_attributes), description: "Infracost resource rows to persist for this run"
  end

  input_object :stack_infracost_resource_attributes do
    field :resource_scope,      non_null(:string), description: "breakdown | past_breakdown | diff | free"
    field :project_name,        :string,           description: "Infracost project name this resource belongs to"
    field :name,                non_null(:string)
    field :resource_type,       :string
    field :hourly_cost,         :float
    field :monthly_cost,        :float
    field :monthly_usage_cost,  :float
    field :raw_resource,        :json
  end

  input_object :run_step_attributes do
    field :status, non_null(:step_status)
  end

  input_object :run_log_attributes do
    field :logs, non_null(:string)
  end

  input_object :stack_output_attributes do
    field :name,   non_null(:string)
    field :value,  non_null(:string)
    field :secret, :boolean
  end

  input_object :stack_environment_attributes do
    field :name,   non_null(:string)
    field :value,  non_null(:string)
    field :secret, :boolean
  end

  input_object :stack_file_attributes do
    field :path,    non_null(:string)
    field :content, non_null(:string)
  end

  input_object :stack_state_attributes do
    field :plan,      :string
    field :plan_json, :json, description: "structured plan payload from the stack tool, e.g. terraform show -json"
    field :state,     list_of(:stack_state_resource_attributes)
  end

  input_object :stack_state_resource_attributes do
    field :identifier,    non_null(:string), description: "a string identifier for this resource, different tools will have different conventions"
    field :resource,      non_null(:string), description: "a string name of the resource type"
    field :name,          non_null(:string), description: "the name of the resource within that type"
    field :configuration, :json, description: "arbitrary configuration used to create the resource"
    field :links,         list_of(:string), description: "identifiers this resource is linked to for graphing in the UI"
  end

  input_object :custom_stack_run_attributes do
    field :name,          non_null(:string), description: "human readable name for this custom run"
    field :documentation, :string, description: "extended documentation to explain what this will do"
    field :stack_id,      :id, description: "the stack to attach it to"
    field :commands,      list_of(:command_attributes), description: "the commands for this custom run"
    field :configuration, list_of(:pr_configuration_attributes), description: "self-service configuration which will be presented in UI before triggering"
  end

  input_object :command_attributes do
    field :cmd,     non_null(:string)
    field :args,    list_of(:string)
    field :dir,     :string
    field :approve, :boolean
  end

  input_object :stack_definition_attributes do
    field :name,          non_null(:string)
    field :description,   :string
    field :steps,         list_of(:custom_step_attributes)
    field :delete_steps,  list_of(:custom_step_attributes)
    field :configuration, :stack_configuration_attributes
  end

  input_object :stack_policy_attributes do
    field :policy_id, non_null(:id), description: "the policy to associate with this stack"
    field :type, :stack_policy_type, description: "when this policy is evaluated: approval (after plan) or run (before a run is created). Defaults to APPROVAL"
  end

  input_object :custom_step_attributes do
    field :stage,            :step_stage
    field :cmd,              non_null(:string)
    field :args,             list_of(:string)
    field :require_approval, :boolean
  end

  input_object :stack_policy_violation_attributes do
    field :severity,      non_null(:vuln_severity)
    field :policy_id,     non_null(:string)
    field :policy_url,    :string
    field :policy_module, :string
    field :title,         non_null(:string)
    field :description,   :string
    field :resolution,    :string
    field :causes,        list_of(:stack_violation_cause_attributes)
  end

  input_object :stack_violation_cause_attributes do
    field :resource, non_null(:string)
    field :start,    non_null(:integer)
    field :end,      non_null(:integer)
    field :filename, :string

    field :lines, list_of(:stack_violation_cause_line_attributes)
  end

  input_object :stack_violation_cause_line_attributes do
    field :content, non_null(:string)
    field :line,    non_null(:integer)
    field :first,   :boolean
    field :last,    :boolean
  end

  object :infrastructure_stack do
    field :id,                  :id
    field :name,                non_null(:string), description: "the name of the stack"
    field :type,                non_null(:stack_type), description: "A type for the stack, specifies the tool to use to apply it"
    field :git,                 non_null(:git_ref), description: "reference w/in the repository where the IaC lives"
    field :paused,              :boolean, description: "whether the stack is actively tracking changes in git"
    field :status,              non_null(:stack_status), description: "The status of the last run of the stack"
    field :job_spec,            :job_gate_spec, description: "optional k8s job configuration for the job that will apply this stack"
    field :policy_engine,       :policy_engine
    field :agent_id,            :string, description: "the agent id this stack is associated with"
    field :interval,            :string, description: "the interval at which the stack will be reconciled, default is 5m"
    field :next_poll_at,        :datetime, description: "the next time the stack will be reconciled"

    @desc "version/image config for the tool you're using"
    field :configuration,       non_null(:stack_configuration), resolve: fn
      %{configuration: %{} = conf}, _, _ -> {:ok, conf}
      _, _, _ -> {:ok, %{hooks: []}}
    end

    field :approval,            :boolean, description: "whether to require approval"
    field :deleted_at,          :datetime, description: "whether this stack was previously deleted and is pending cleanup"
    field :cancellation_reason, :string, description: "why this run was cancelled"
    field :workdir,             :string, description: "the subdirectory you want to run the stack's commands w/in"
    field :manage_state,        :boolean, description: "whether you want Plural to manage the state of this stack"
    field :variables, :map, description: "Arbitrary variables to add to a stack run" do
      middleware Nested, check: true, msg: "stack variables cannot be fetched through a policy"
      resolve fn parent, _, context -> Deployments.safe_field(parent, :variables, context) end
    end

    connection field :runs, node_type: :stack_run do
      middleware Nested, check: true, msg: "stack runs cannot be fetched through a policy"
      arg :pull_request_id, :id
      resolve &Deployments.list_stack_runs/3
    end

    connection field :pull_requests, node_type: :pull_request do
      middleware Nested, check: true, msg: "stack pull requests cannot be fetched through a policy"
      resolve &Deployments.list_prs_for_stack/3
    end

    field :files, list_of(:stack_file), description: "files bound to a run of this stack" do
      middleware Nested, check: true, msg: "stack files cannot be fetched through a policy"
      resolve filter_loader(dataloader(Deployments), &Deployments.safe_stack_field/3)
    end

    field :environment, list_of(:stack_environment), description: "environment variables for this stack" do
      middleware Nested, check: true, msg: "stack environment cannot be fetched through a policy"
      resolve filter_loader(dataloader(Deployments), &Deployments.safe_stack_outputs/3)
    end

    field :observable_metrics, list_of(:observable_metric), description: "a list of metrics to poll to determine if a stack run should be cancelled" do
      middleware Nested, check: true, msg: "stack metrics cannot be fetched through a policy"
      resolve dataloader(Deployments)
    end

    field :delete_run, :stack_run, description: "the run that physically destroys the stack" do
      middleware Nested, check: true, msg: "stack deletion runs cannot be fetched through a policy"
      resolve dataloader(Deployments)
    end

    field :output, list_of(:stack_output), description: "the most recent output for this stack" do
      middleware Nested, check: true, msg: "stack output cannot be fetched through a policy"
      resolve filter_loader(dataloader(Deployments), &Deployments.safe_stack_outputs/3)
    end

    field :state, :stack_state, description: "the most recent state of this stack" do
      middleware Nested, check: true, msg: "stack state cannot be fetched through a policy"
      resolve filter_loader(dataloader(Deployments), &Deployments.safe_stack_field/3)
    end

    field :project,    :project,            resolve: dataloader(Deployments), description: "The project this stack belongs to"
    field :cluster,    :cluster,            resolve: dataloader(Deployments), description: "the cluster this stack runs on"
    field :repository, :git_repository,     resolve: dataloader(Deployments), description: "the git repository you're sourcing IaC from"
    field :definition, :stack_definition,   resolve: dataloader(Deployments), description: "the stack definition in-use by this stack"
    field :cron,       :stack_cron,         resolve: dataloader(Deployments), description: "a cron to spawn runs for this stack"
    field :parent,     :service_deployment, resolve: dataloader(Deployments), description: "the service this stack was created w/in"
    field :insight,    :ai_insight,         resolve: dataloader(Deployments), description: "an insight explaining the state of this stack"

    field :actor, :user, resolve: dataloader(User), description: "the actor of this stack (defaults to root console user)"

    connection field :custom_stack_runs, node_type: :custom_stack_run do
      middleware Nested, check: true, msg: "custom stack runs cannot be fetched through a policy"
      resolve &Deployments.list_custom_runs/3
    end

    connection field :stack_policies, node_type: :stack_policy do
      middleware Nested, check: true, msg: "stack policies cannot be fetched through a policy"
      resolve &Deployments.list_stack_policies/3
    end

    field :tags, list_of(:tag), resolve: dataloader(Deployments), description: "key/value tags to filter stacks"

    @desc "Infracost resource rows attached to this stack (newest first), only fetchable for a single stack"
    connection field :infracost_resources, node_type: :stack_infracost_resource do
      middleware Nested, check: true, msg: "stack cost data cannot be fetched through a policy"
      middleware Console.Graphql.Middleware.SingleItem, msg: "infracostResources can only be fetched for a single stack"
      arg :resource_scope, :string, description: "only rows of this scope (breakdown | past_breakdown | diff | free)"

      complexity &Console.GraphQl.Complexity.paginated/2
      resolve &Deployments.list_stack_infracost_resources/3
    end

    field :read_bindings,  list_of(:policy_binding), resolve: dataloader(Deployments)
    field :write_bindings, list_of(:policy_binding), resolve: dataloader(Deployments)

    timestamps()
  end

  object :stack_cron do
    field :crontab, non_null(:string), description: "the crontab used to independently spawn runs for this stack"
    field :auto_approve, :boolean, description: "whether you want any cron-derived runs to automatically approve changes"
    field :overrides,    :stack_overrides, description: "configuration overrides for the cron run"
    field :track_ref,    :boolean, description: "whether to track the stack's ref exactly on cron runs versus the last detected commit"
  end

  @desc "grab-bag of state configuration urls for supported tools"
  object :state_urls do
    field :terraform, :terraform_state_urls
  end

  @desc "Configuration overrides for a stack cron run"
  object :stack_overrides do
    field :terraform,  :terraform_configuration, description: "the terraform configuration for this stack"
    field :terragrunt, :terragrunt_configuration, description: "the terragrunt configuration for this stack"
    field :pulumi,     :pulumi_configuration, description: "the pulumi configuration for this stack"
  end

  @desc "Urls for configuring terraform HTTP remote state"
  object :terraform_state_urls do
    field :address, :string, description: "GET and POST urls for uploadnig state"
    field :lock,    :string, description: "POST url to lock state"
    field :unlock,  :string, description: "POST url to unlock state"
  end

  @desc "temporary credentials for the user attached to this stack"
  object :plural_creds do
    field :token, :string, description: "authentication token to use for gql requests"
    field :url,   :string, description: "the api url of this instance"
  end

  object :stack_configuration do
    field :image,       :string, description: "optional custom image you might want to use"
    field :version,     :string, description: "the semver of the tool you wish to use"
    field :tag,         :string, description: "the docker image tag you wish to use if you're customizing the version"
    field :hooks,       list_of(:stack_hook), description: "the hooks to customize execution for this stack"
    field :terraform,   :terraform_configuration, description: "the terraform configuration for this stack"
    field :terragrunt,  :terragrunt_configuration, description: "the terragrunt configuration for this stack"
    field :pulumi,      :pulumi_configuration, description: "the pulumi configuration for this stack"
    field :ansible,     :ansible_configuration, description: "the ansible configuration for this stack"
    field :ai_approval, :ai_approval_configuration, description: "the ai approval configuration for this stack"
  end

  @desc "Configuration for ai approval of a stack run"
  object :ai_approval_configuration do
    field :enabled,       non_null(:boolean), description: "whether ai approval is enabled for this stack"
    field :ignore_cancel, :boolean, description: "whether to ignore the cancellation of a stack run by ai, this allows human approval to override"
    field :git,           non_null(:git_ref), description: "the git reference to use for the ai approval rules"
    field :file,          non_null(:string), description: "the rules file to use alongside the git reference"
  end

  @desc "Configuration for applying policy enforcement to a stack"
  object :policy_engine do
    field :type,            non_null(:policy_engine_type), description: "the policy engine to use with this stack"
    field :custom_policies, :boolean, description: "whether to use custom policies from the repository"
    field :max_severity,    :vuln_severity, description: "the maximum allowed severity without failing the stack run"
  end

  object :stack_hook do
    field :cmd,          non_null(:string), description: "a script hook to run at a stage"
    field :args,         list_of(:string), description: "args for `cmd`"
    field :after_stage,  non_null(:step_stage), description: "the stage to run this hook before"
  end

  object :terraform_configuration do
    field :parallelism,   :integer, description: "equivalent to the -parallelism flag in terraform"
    field :refresh,       :boolean, description: "equivalent to the -refresh flag in terraform"
    field :approve_empty, :boolean, description: "whether to auto-approve a plan if there are no changes, preventing a stack from being blocked"
    field :tofu,          :boolean, description: "whether to use OpenTofu instead of Terraform for this stack"
    field :tofu_registry, :boolean, description: "whether to use the OpenTofu registry for provider and module sources"
  end

  object :terragrunt_configuration do
    field :parallelism,   :integer, description: "equivalent to the -parallelism flag passed through to the underlying terraform/tofu invocation"
    field :refresh,       :boolean, description: "equivalent to the -refresh flag passed through to the underlying terraform/tofu invocation"
    field :approve_empty, :boolean, description: "whether to auto-approve a plan if there are no changes, preventing a stack from being blocked"
    field :run_all,       :boolean, description: "whether to run terragrunt across every unit under the stack folder"
  end

  object :pulumi_configuration do
    field :parallel,      :integer, description: "equivalent to the --parallel flag in pulumi preview, up, and destroy"
    field :refresh,       :boolean, description: "equivalent to the --refresh flag in pulumi preview, up, and destroy"
    field :approve_empty, :boolean, description: "whether to auto-approve a plan if there are no changes, preventing a stack from being blocked"
    field :stack,         :string, description: "equivalent to the --stack flag in pulumi preview, up, and destroy"
    field :backend_url,   :string, description: "optional opaque URL passed to pulumi login for the state backend; when omitted, Pulumi Cloud is used. Supports self-hosted Pulumi Cloud, S3, GCS, Azure Blob, and other Pulumi-supported login URLs"
  end

  object :ansible_configuration do
    field :playbook,         :string, description: "The playbook to run"
    field :inventory,        :string, description: "The ansible inventory file to use. we recommend checking this into git alongside your playbook files"
    field :additional_args,  list_of(:string), description: "Additional args for the playbook"
    field :private_key_file, :string, description: "path to the private key file for SSH authentication"
    field :config_file,      :string, description: "path to the ansible config file to use"
    field :supports_check,   :boolean, description: "whether the ansible playbook supports the check flag"
    field :delete_playbook,  :string, description: "the playbook to run when deleting the stack"
  end

  object :stack_run do
    field :id,                  non_null(:id)
    field :status,              non_null(:stack_status), description: "The status of this run"
    field :type,                non_null(:stack_type), description: "A type for the stack, specifies the tool to use to apply it"
    field :git,                 non_null(:git_ref), description: "reference w/in the repository where the IaC lives"
    field :dry_run,             non_null(:boolean), description: "whether this run is a dry run"
    field :destroy,             :boolean, description: "whether this run is a destroy run"
    field :job_spec,            :job_gate_spec,
      description: "optional k8s job configuration for the job that will apply this stack",
      resolve: &Deployments.job_spec/3
    field :policy_engine,       :policy_engine

    @desc "version/image config for the tool you're using"
    field :configuration,       non_null(:stack_configuration), resolve: fn
      %{configuration: %{} = conf}, _, _ -> {:ok, conf}
      _, _, _ -> {:ok, %{hooks: []}}
    end

    field :approval,            :boolean, description: "whether to require approval"
    field :message,             :string, description: "the commit message"
    field :committer,           :string, description: "the committer email of the commit that spawned this run"
    field :approved_at,         :datetime, description: "when this run was approved"
    field :workdir,             :string, description: "the subdirectory you want to run the stack's commands w/in"
    field :manage_state,        :boolean, description: "whether you want Plural to manage the state of this stack"
    field :approval_result,     :stack_run_approval_result, description: "the result of the approval decision by stack policy or ai"
    field :variables,           :map, description: "Arbitrary variables to add to a stack run", resolve: fn
      parent, _, context -> Deployments.safe_field(parent, :variables, context)
    end

    field :cancellation_reason, :string, description: "explanation for why this run was cancelled"

    field :state_urls, :state_urls, resolve: fn
      run, _, _ -> {:ok, Stacks.state_urls(run)}
    end

    @desc "the kubernetes job for this run (useful for debugging if issues arise)"
    field :job, :job do
      resolve fn run, _, _ -> Console.Deployments.Stacks.run_job(run) end
    end

    field :plural_creds, :plural_creds, resolve: &Deployments.plural_creds/3, description: "temporary plural creds usable for terraform authentication"

    field :tarball, non_null(:string), resolve: &Deployments.stack_tarball/3, description: "https url to fetch the latest tarball of stack IaC"

    field :pull_request, :pull_request, resolve: dataloader(Deployments), description: "the pull request this stack belongs to"

    field :approver, :user, resolve: dataloader(User), description: "the approver of this job"
    field :actor, :user, resolve: dataloader(User), description: "the actor of this run (defaults to root console user)"

    field :steps, list_of(:run_step), resolve: dataloader(Deployments), description: "The steps to perform when running this stack"

    field :files, list_of(:stack_file),
      resolve: filter_loader(dataloader(Deployments), &Deployments.safe_stack_field/3),
      description: "files bound to a run of this stack"
    field :environment, list_of(:stack_environment),
      resolve: filter_loader(dataloader(Deployments), &Deployments.safe_stack_outputs/3),
      description: "environment variables for this stack"

    field :stack,   :infrastructure_stack, resolve: dataloader(Deployments), description: "the stack attached to this run"
    field :output,  list_of(:stack_output),
      resolve: filter_loader(dataloader(Deployments), &Deployments.safe_stack_outputs/3),
      description: "the most recent output for this stack"
    field :state,   :stack_state,
      resolve: filter_loader(dataloader(Deployments), &Deployments.safe_stack_field/3),
      description: "the most recent state of this stack"
    field :errors,  list_of(:service_error),
      resolve: dataloader(Deployments),
      description: "a list of errors generated by the deployment operator"
    field :insight, :ai_insight, resolve: dataloader(Deployments), description: "an insight explaining the state of this stack run"

    field :cluster,         :cluster, resolve: dataloader(Deployments), description: "the cluster this stack runs on"
    field :repository,      :git_repository, resolve: dataloader(Deployments), description: "the git repository you're sourcing IaC from"
    field :violations,      list_of(:stack_policy_violation), resolve: dataloader(Deployments), description: "policy violations for this stack"

    @desc "Infracost resource rows attached to this run (most expensive first), only fetchable for a single run"
    connection field :infracost_resources, node_type: :stack_infracost_resource do
      middleware Console.Graphql.Middleware.SingleItem, msg: "infracostResources can only be fetched for a single run, use stackRun instead"
      arg :resource_scope, :string, description: "only rows of this scope (breakdown | past_breakdown | diff | free)"

      complexity &Console.GraphQl.Complexity.paginated/2
      resolve &Deployments.list_stack_run_infracost_resources/3
    end

    timestamps()
  end

  object :stack_infracost_resource do
    field :id,             non_null(:id)
    field :resource_scope, non_null(:string), description: "breakdown | past_breakdown | diff | free"
    field :project_name,   :string,           description: "Infracost project name this resource belongs to"
    field :name,           non_null(:string)
    field :resource_type,  :string

    field :hourly_cost,        :float, resolve: fn p, _, _ -> {:ok, decimal_float(p.hourly_cost)} end
    field :monthly_cost,       :float, resolve: fn p, _, _ -> {:ok, decimal_float(p.monthly_cost)} end
    field :monthly_usage_cost, :float, resolve: fn p, _, _ -> {:ok, decimal_float(p.monthly_usage_cost)} end

    field :raw_resource, :map

    field :stack_run, :stack_run, resolve: dataloader(Deployments)

    timestamps()
  end

  defp decimal_float(nil), do: nil
  defp decimal_float(%Decimal{} = d), do: Decimal.to_float(d)
  defp decimal_float(_), do: nil

  object :run_step do
    field :id,               non_null(:id)
    field :status,           non_null(:step_status)
    field :stage,            non_null(:step_stage)
    field :name,             non_null(:string)
    field :cmd,              non_null(:string)
    field :args,             list_of(non_null(:string))
    field :require_approval, :boolean
    field :index,            non_null(:integer)

    field :logs, list_of(:run_logs), resolve: dataloader(Deployments)

    timestamps()
  end

  object :run_logs do
    field :id,   non_null(:id)
    field :logs, non_null(:string)

    timestamps()
  end

  object :stack_output do
    field :name,   non_null(:string)
    field :value,  non_null(:string), resolve: fn
      %{value: v}, _, _ when is_binary(v) -> {:ok, v}
      _, _, _ -> {:ok, ""}
    end
    field :secret, :boolean
  end

  object :stack_environment do
    field :name,   non_null(:string)
    field :value,  non_null(:string)
    field :secret, :boolean
  end

  object :stack_file do
    field :path,    non_null(:string)
    field :content, non_null(:string)
  end

  object :stack_state do
    field :id,        non_null(:id)
    field :plan,      :string
    field :plan_json, :map, description: "structured plan payload from the stack tool, e.g. terraform show -json"
    field :state,     list_of(:stack_state_resource)

    field :insight, :ai_insight, resolve: dataloader(Deployments),
      description: "an insight explaining the state of this stack state, eg the terraform plan it represents"

    timestamps()
  end

  object :stack_state_resource do
    field :identifier,    non_null(:string), description: "a string identifier for this resource, different tools will have different conventions"
    field :resource,      non_null(:string), description: "a string name of the resource type"
    field :name,          non_null(:string), description: "the name of the resource within that type"
    field :configuration, :map, description: "arbitrary configuration used to create the resource"
    field :links,         list_of(:string), description: "identifiers this resource is linked to for graphing in the UI"
  end

  object :custom_stack_run do
    field :id,            non_null(:id)
    field :name,          non_null(:string), description: "Name of the custom stack run"
    field :documentation, :string, description: "Documentation to explain to users what this will do"
    field :commands,      list_of(:stack_command), description: "the list of commands that will be executed"
    field :configuration, list_of(:pr_configuration), description: "self-service configuration fields presented in the UI to configure how this run executes"

    field :stack, :infrastructure_stack, resolve: dataloader(Deployments)

    timestamps()
  end

  object :stack_definition do
    field :id,          non_null(:id)
    field :name,        non_null(:string)
    field :description, :string

    field :configuration, non_null(:stack_configuration)

    field :steps,        list_of(:custom_run_step)
    field :delete_steps, list_of(:custom_run_step)

    timestamps()
  end

  object :stack_policy do
    field :id, non_null(:id)
    field :type, non_null(:stack_policy_type), description: "when this policy is evaluated: approval (after plan) or run (before a run is created)"

    field :policy, :policy, resolve: dataloader(Deployments)
    field :stack,  :infrastructure_stack, resolve: dataloader(Deployments)

    timestamps()
  end

  object :stack_run_approval_result do
    field :reason, :string, description: "the reason for the approval decision by stack policy or ai"
    field :result, :approval_result, description: "the result of the approval decision by stack policy or ai"
  end

  object :custom_run_step do
    field :cmd,              non_null(:string)
    field :args,             list_of(:string)
    field :stage,            non_null(:step_stage)
    field :require_approval, :boolean
  end

  object :stack_command do
    field :cmd,     non_null(:string), description: "the executable to call"
    field :args,    list_of(:string), description: "cli args to pass"
    field :dir,     :string, description: "working directory for this command (not required)"
    field :approve, :boolean, description: "whether this command requires approval before running"
  end

  object :stack_policy_violation do
    field :id,              non_null(:id)
    field :severity,        non_null(:vuln_severity)
    field :policy_id,       non_null(:string)
    field :policy_url,      :string
    field :policy_module,   :string
    field :title,           non_null(:string)
    field :description,     :string
    field :resolution,      :string

    field :causes, list_of(:stack_violation_cause), resolve: dataloader(Deployments),
      description: "the causes of this violation line-by-line in code"

    timestamps()
  end

  object :stack_violation_cause do
    field :resource, non_null(:string)
    field :start,    non_null(:integer)
    field :end,      non_null(:integer)
    field :filename, :string

    field :lines, list_of(:stack_violation_cause_line)
  end

  object :stack_violation_cause_line do
    field :content, non_null(:string)
    field :line,    non_null(:integer)
    field :first,   :boolean
    field :last,    :boolean
  end

  connection node_type: :infrastructure_stack
  connection node_type: :stack_run
  connection node_type: :custom_stack_run
  connection node_type: :stack_definition
  connection node_type: :stack_policy
  connection node_type: :stack_infracost_resource

  delta :run_logs
  delta :run_step
  delta :infrastructure_stack
  delta :stack_run

  object :public_stack_queries do
    field :custom_stack_run, :custom_stack_run do
      middleware Authenticated
      arg :id, non_null(:id)

      resolve &Deployments.resolve_custom_stack_run/2
    end

    connection field :cluster_stack_runs, node_type: :stack_run do
      middleware ClusterAuthenticated

      resolve &Deployments.stack_runs_for_cluster/2
    end

    field :stack_run, :stack_run do
      middleware Authenticated, :cluster
      middleware Scope, resource: :stack_run, action: :read
      arg :id, non_null(:id)

      resolve &Deployments.resolve_stack_run/2
    end
  end

  object :public_stack_mutations do
    field :update_stack_run, :stack_run do
      middleware Authenticated, :cluster
      middleware Scope, resource: :stack_run, action: :write
      arg :id,         non_null(:id)
      arg :attributes, non_null(:stack_run_attributes)

      resolve &Deployments.update_stack_run/2
    end

    field :complete_stack_run, :stack_run do
      middleware Authenticated, :cluster
      middleware Scope, resource: :stack_run, action: :write
      arg :id,         non_null(:id)
      arg :attributes, non_null(:stack_run_attributes)

      resolve &Deployments.complete_stack_run/2
    end

    field :update_run_step, :run_step do
      middleware ClusterAuthenticated
      middleware Scope, resource: :stack_run, action: :write
      arg :id,         non_null(:id)
      arg :attributes, non_null(:run_step_attributes)

      resolve &Deployments.update_run_step/2
    end

    field :add_run_logs, :run_logs do
      middleware ClusterAuthenticated
      middleware Scope, resource: :stack_run, action: :write
      arg :step_id,    non_null(:id)
      arg :attributes, non_null(:run_log_attributes)

      resolve &Deployments.add_run_logs/2
    end
  end

  object :stack_queries do
    field :infrastructure_stack, :infrastructure_stack do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :read
      arg :id,   :id
      arg :name, :string

      resolve &Deployments.resolve_stack/2
    end

    field :stack_definition, :stack_definition do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :read
      arg :id, non_null(:id)

      resolve &Deployments.resolve_stack_definition/2
    end

    field :stack_policy, :stack_policy do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :read
      arg :id, non_null(:id)

      resolve &Deployments.resolve_stack_policy/2
    end

    connection field :stack_definitions, node_type: :stack_definition do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :read

      resolve &Deployments.list_stack_definitions/2
    end

    connection field :infrastructure_stacks, node_type: :infrastructure_stack do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :read
      arg :q,          :string
      arg :project_id, :id
      arg :tag_query,  :tag_query
      arg :status,     :stack_status, description: "filter stacks by status"

      resolve &Deployments.list_stacks/2
    end

    @desc "fetches the files from a stack's git tarball"
    field :stack_tarball, list_of(:service_file) do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.stack_files/2
    end
  end

  object :stack_mutations do
    field :create_stack, :infrastructure_stack do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :write
      arg :attributes, non_null(:stack_attributes)

      resolve &Deployments.create_stack/2
    end

    field :update_stack, :infrastructure_stack do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :write
      arg :id,         non_null(:id)
      arg :attributes, non_null(:stack_attributes)

      resolve &Deployments.update_stack/2
    end

    field :delete_stack, :infrastructure_stack do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.delete_stack/2
    end

    field :detach_stack, :infrastructure_stack do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.detach_stack/2
    end

    field :create_stack_policy, :stack_policy do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :write
      arg :stack_id, non_null(:id), description: "the stack to associate with this policy"
      arg :attributes, non_null(:stack_policy_attributes)

      resolve &Deployments.create_stack_policy/2
    end

    field :update_stack_policy, :stack_policy do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :write
      arg :id,         non_null(:id)
      arg :attributes, non_null(:stack_policy_attributes)

      resolve &Deployments.update_stack_policy/2
    end

    field :delete_stack_policy, :stack_policy do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.delete_stack_policy/2
    end

    @desc "un-deletes a stack and cancels the destroy run that was spawned to remove its managed infrastructure"
    field :restore_stack, :infrastructure_stack do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.restore_stack/2
    end

    @desc "refresh the source repo of this stack, and potentially create a fresh run"
    field :kick_stack, :stack_run do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.kick_stack/2
    end

    @desc "refresh the source repo of this stack, and potentially create a fresh run for this pr"
    field :kick_stack_pull_request, :stack_run do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.kick_stack_pr/2
    end

    field :approve_stack_run, :stack_run do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.approve_stack_run/2
    end

    field :restart_stack_run, :stack_run do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.restart_stack_run/2
    end

    field :create_custom_stack_run, :custom_stack_run do
      middleware Authenticated
      arg :attributes, non_null(:custom_stack_run_attributes)

      resolve &Deployments.create_custom_stack_run/2
    end

    field :update_custom_stack_run, :custom_stack_run do
      middleware Authenticated
      arg :id,         non_null(:id)
      arg :attributes, non_null(:custom_stack_run_attributes)

      resolve &Deployments.update_custom_stack_run/2
    end

    field :delete_custom_stack_run, :custom_stack_run do
      middleware Authenticated
      arg :id, non_null(:id)

      resolve &Deployments.delete_custom_stack_run/2
    end

    field :create_stack_definition, :stack_definition do
      middleware Authenticated
      arg :attributes, non_null(:stack_definition_attributes)

      resolve &Deployments.create_stack_definition/2
    end

    field :update_stack_definition, :stack_definition do
      middleware Authenticated
      arg :id,         non_null(:id)
      arg :attributes, non_null(:stack_definition_attributes)

      resolve &Deployments.update_stack_definition/2
    end

    field :delete_stack_definition, :stack_definition do
      middleware Authenticated
      arg :id, non_null(:id)

      resolve &Deployments.delete_stack_definition/2
    end

    @desc "Creates a custom run, with the given command list, to execute w/in the stack's environment"
    field :on_demand_run, :stack_run do
      middleware Authenticated
      arg :stack_id, non_null(:id)
      arg :run_name, :string
      arg :commands, list_of(:command_attributes)
      arg :context,  :json

      resolve &Deployments.create_stack_run/2
    end

    @desc "start a new run from the newest sha in the stack's run history"
    field :trigger_run, :stack_run do
      middleware Authenticated
      middleware Scope,
        resource: :stack,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.trigger_run/2
    end
  end

  object :stack_subscriptions do
    @desc "Changes to any stack the current user can read, including status changes from its runs"
    field :infrastructure_stack_delta, :infrastructure_stack_delta do
      middleware Scope,
        resource: :stack,
        action: :read
      middleware Console.Middleware.SubscriptionPolicy, policy: Console.Deployments.Policies

      config fn
        _, %{context: %{current_user: %Console.Schema.User{}}} -> {:ok, topic: "stacks"}
        _, _ -> {:error, "unauthenticated"}
      end
    end

    @desc "Changes to the runs of a stack, authorized once against the stack when subscribing"
    field :stack_run_delta, :stack_run_delta do
      arg :stack_id, non_null(:id)

      config fn %{stack_id: id}, %{context: ctx} ->
        ctx = Console.Middleware.Scope.scope_context(ctx, resource: :stack, action: :read)
        with {:ok, stack} <- Deployments.resolve_stack(%{id: id}, %{context: ctx}),
          do: {:ok, topic: "stacks:#{stack.id}:runs"}
      end
    end

    @desc "Status changes to the steps of a run, its logs stream separately through runLogsDelta"
    field :run_step_delta, :run_step_delta do
      arg :run_id, non_null(:id)

      config fn %{run_id: run_id}, ctx ->
        with {:ok, run} <- Deployments.resolve_stack_run(%{id: run_id}, ctx),
          do: {:ok, topic: "stack_runs:#{run.id}:steps"}
      end
    end

    field :run_logs_delta, :run_logs_delta do
      arg :step_id, non_null(:id)

      config fn %{step_id: step_id}, ctx ->
        with {:ok, step} <- Deployments.resolve_run_step(step_id, ctx),
          do: {:ok, topic: "steps:#{step.id}"}
      end
    end
  end
end
