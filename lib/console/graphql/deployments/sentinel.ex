defmodule Console.GraphQl.Deployments.Sentinel do
  use Console.GraphQl.Schema.Base
  alias Console.Deployments.Sentinels
  alias Console.GraphQl.Resolvers.Deployments

  ecto_enum :sentinel_check_type, Console.Schema.Sentinel.CheckType
  ecto_enum :sentinel_run_status, Console.Schema.SentinelRun.Status
  ecto_enum :sentinel_run_job_status, Console.Schema.SentinelRunJob.Status
  ecto_enum :sentinel_run_job_format, Console.Schema.SentinelRunJob.Format
  ecto_enum :sentinel_integration_test_case_type, Console.Schema.Sentinel.IntegrationTestCaseType
  ecto_enum :sentinel_raw_result, Console.Schema.Sentinel.SentinelRawResult

  input_object :sentinel_attributes do
    field :name,          :string, description: "the name of the sentinel"
    field :description,   :string, description: "the description of the sentinel"
    field :repository_id, :id, description: "the repository to use for this sentinel"
    field :project_id,    :id, description: "the project to use for this sentinel"
    field :git,           :git_ref_attributes, description: "the git repository to use for this sentinel"
    field :crontab,       :string, description: "the crontab schedule for the sentinel"
    field :checks,        list_of(:sentinel_check_attributes), description: "the checks to run for this sentinel"
    field :global,        :boolean, description: "whether this sentinel may target clusters outside of its project, which requires global write access to create or change"
  end

  input_object :sentinel_check_attributes do
    field :type,          non_null(:sentinel_check_type), description: "the type of check to run"
    field :name,          non_null(:string), description: "the name of the check"
    field :rule_file,     :string, description: "the rule file to use for this check"
    field :configuration, :sentinel_check_configuration_attributes, description: "the configuration to use for this check"
  end

  input_object :sentinel_check_configuration_attributes do
    field :log,              :sentinel_check_log_configuration_attributes, description: "the log configuration to use for this check"
    field :kubernetes,       :sentinel_check_kubernetes_configuration_attributes, description: "the kubernetes configuration to use for this check"
    field :integration_test, :sentinel_check_integration_test_configuration_attributes, description: "the integration test configuration to use for this check"
  end

  input_object :sentinel_check_log_configuration_attributes do
    field :namespaces, list_of(:string), description: "the namespaces to run the query against"
    field :query,      non_null(:string), description: "a search query this will run against the logs"
    field :cluster_id, :id, description: "the cluster to run the query against"
    field :duration,   non_null(:string), description: "The duration of the log analysis run"
    field :facets,     list_of(:log_facet_input), description: "the log facets to run the query against"
  end

  input_object :sentinel_check_kubernetes_configuration_attributes do
    field :group,      :string, description: "the api group to use when fetching this resource"
    field :version,    non_null(:string), description: "the api version to use when fetching this resource"
    field :kind,       non_null(:string), description: "the kind to use when fetching this resource"
    field :name,       non_null(:string), description: "the name to use when fetching this resource"
    field :namespace,  :string, description: "the namespace to use when fetching this resource"
    field :cluster_id, non_null(:id), description: "the cluster to run the query against"
  end

  input_object :sentinel_check_integration_test_configuration_attributes do
    field :repository_id,        :id, description: "the repository to use for this check"
    field :git,                  :git_ref_attributes, description: "the git repository to use for this check"
    field :job,                  :gate_job_attributes, description: "the job to run for this check"
    field :distro,               :cluster_distro, description: "the distro to run the check on"
    field :tags,                 :json, description: "the cluster tags to select where to run this job"
    field :format,               non_null(:sentinel_run_job_format), description: "the format of the job output"
    field :gotestsum,            :sentinel_check_gotestsum_attributes, description: "the gotestsum configuration to use for this check"
    field :default,              :sentinel_check_integration_test_default_attributes, description: "default configuration for integration test runs: default test cases and global behavior (e.g. namespace labels and annotations for created resources)"
    field :rerun_failures,       :boolean, description: "whether to rerun failed tests"
    field :rerun_failures_count, :integer, description: "how many times to rerun failures"
    field :postrun_script,       :string, description: "a script to run after the integration test job completes"

    field :cases, list_of(:sentinel_check_integration_test_case_attributes), description: "a list of custom test cases to run for this check"

  end

  input_object :sentinel_check_integration_test_default_attributes do
    field :ignore,                 :boolean, description: "whether to ignore disable the default built-in test cases, in case you'd prefer to just use custom cases."
    field :namespace_labels,       :json, description: "labels to apply to created namespaces, temporary namespaces are used for all test cases"
    field :namespace_annotations,  :json, description: "annotations to apply to created namespaces, temporary namespaces are used for all test cases"
    field :registry,               :string, description: "container image registry for test deployments"
    field :resource_annotations, :json, description: "annotations to apply to test deployments, useful if you need to opt out of policy enforcement"
    field :resource_labels,      :json, description: "labels to apply to test deployments, useful if you need to opt out of policy enforcement"
  end

  input_object :sentinel_run_overrides do
    field :tags, :json, description: "extra tags the clusters an integration test runs on must have. These can only narrow the clusters a sentinel targets, so one that conflicts with a tag the test already has is rejected"
  end

  input_object :sentinel_run_job_update_attributes do
    field :status,    :sentinel_run_job_status, description: "the status of the job"
    field :reference, :namespaced_name, description: "the reference to the job that was run"
    field :output,    :string, description: "the output of the job"
    field :error,     :string, description: "a runtime or configuration error encountered while running the job"
  end

  input_object :sentinel_check_gotestsum_attributes do
    field :p,        :string, description: "the value of the p flag for gotestsum"
    field :parallel, :string, description: "the value of the parallel flag for gotestsum"
  end

  input_object :sentinel_check_integration_test_case_attributes do
    field :type,          non_null(:sentinel_integration_test_case_type), description: "the type of test case to run"
    field :name,          non_null(:string), description: "the name of the test case"
    field :coredns,       :sentinel_check_integration_test_case_coredns_attributes, description: "the coredns configuration to use for this test case"
    field :loadbalancer,  :sentinel_check_integration_test_case_loadbalancer_attributes, description: "the loadbalancer configuration to use for this test case"
    field :pvc,           :sentinel_check_integration_test_case_pvc_attributes, description: "the pvc configuration to use for this test case"
    field :raw,           :sentinel_check_integration_test_case_raw_attributes, description: "the raw configuration to use for this test case"
  end

  input_object :sentinel_check_integration_test_case_coredns_attributes do
    field :dial_fqdns, list_of(:string), description: "the fqdns to dial for this test case"
    field :delay,      :string, description: "the delay to use before dialing the fqdns for this test case"
    field :retries,    :integer, description: "the retries to use for this test case"
  end

  input_object :sentinel_check_integration_test_case_loadbalancer_attributes do
    field :namespace,   non_null(:string), description: "the namespace to use for this test case"
    field :name_prefix, non_null(:string), description: "the name prefix to use for this test case"
    field :annotations, :json, description: "the annotations to use for this test case"
    field :labels,      :json, description: "the labels to use for this test case"
    field :dns_probe,   :sentinel_check_integration_test_case_dns_probe_attributes, description: "the dns probe configuration to use for this test case"
  end

  input_object :sentinel_check_integration_test_case_dns_probe_attributes do
    field :fqdn,    non_null(:string), description: "the fqdn to probe for this test case"
    field :delay,   :string, description: "the delay to use before probing the fqdn for this test case"
    field :retries, :integer, description: "the retries to use for this test case"
  end

  input_object :sentinel_check_integration_test_case_pvc_attributes do
    field :name_prefix,   non_null(:string), description: "the name prefix to use for this test case"
    field :size,          non_null(:string), description: "the size of the pvc to use for this test case"
    field :storage_class, non_null(:string), description: "the storage class to use for this test case"
  end

  input_object :sentinel_check_integration_test_case_raw_attributes do
    field :yaml,              non_null(:string), description: "the yaml to use for this test case"
    field :expected_result,   :sentinel_raw_result, description: "the expected result of the test case"
  end

  object :sentinel do
    field :id,           non_null(:string), description: "the id of the sentinel"
    field :name,         non_null(:string), description: "the name of the sentinel"
    field :description, :string, description: "the description of the sentinel"
    field :status,      :sentinel_run_status, description: "the status of the sentinel's last run"
    field :crontab,     :string, description: "the crontab schedule for the sentinel"
    field :next_run_at, :datetime, description: "the next time this sentinel will run"
    field :git,         :git_ref, description: "the git location for rules files from the associated repository"
    field :repository,  :git_repository, resolve: dataloader(Deployments), description: "the git repository to use for fetching rules files for AI enabled analysis"
    field :project,     :project, resolve: dataloader(Deployments), description: "the project of this sentinel"
    field :checks,      list_of(:sentinel_check), description: "the checks to run for this sentinel"
    field :global,      :boolean, description: "whether this sentinel may target clusters outside of its project, otherwise it's confined to the clusters of its own project"
    field :last_run_at, :datetime, description: "the last time this sentinel was run"

    @desc "the runs of this sentinel, do not query w/in list fields"
    connection field :runs, node_type: :sentinel_run do
      resolve &Deployments.sentinel_runs/3
    end

    timestamps()
  end

  object :sentinel_check do
    field :id,            non_null(:string), description: "the id of the check"
    field :name,          non_null(:string), description: "the name of the check"
    field :type,          non_null(:sentinel_check_type), description: "the type of check to run"
    field :rule_file,     :string, description: "the rule file to use for this check"
    field :configuration, :sentinel_check_configuration, description: "the configuration to use for this check"
  end

  object :sentinel_check_configuration do
    field :log,        :sentinel_check_log_configuration, description: "the log configuration to use for this check"
    field :kubernetes, :sentinel_check_kubernetes_configuration, description: "the kubernetes configuration to use for this check"
    field :integration_test, :sentinel_check_integration_test_configuration, description: "the integration test configuration to use for this check"
  end

  object :sentinel_check_log_configuration do
    field :namespaces, list_of(:string), description: "the namespaces to run the query against"
    field :query,      non_null(:string), description: "a search query this will run against the logs"
    field :cluster_id, :id, description: "the cluster to run the query against"
    field :facets,     list_of(:log_facet), description: "the log facets to run the query against"
    field :duration,   non_null(:string), description: "The duration of the log analysis run"
  end

  object :sentinel_check_kubernetes_configuration do
    field :group,     :string, description: "the api group to use when fetching this resource"
    field :version,   non_null(:string), description: "the api version to use when fetching this resource"
    field :kind,      non_null(:string), description: "the kind to use when fetching this resource"
    field :name,      non_null(:string), description: "the name to use when fetching this resource"
    field :namespace, :string, description: "the namespace to use when fetching this resource"
  end

  object :sentinel_check_integration_test_configuration do
    field :repository_id, :id, description: "the repository to use for this check"
    field :git,           :git_ref, description: "the git repository to use for this check"
    field :job,           :job_gate_spec, description: "the job to run for this check"
    field :distro,        :cluster_distro, description: "the distro to run the check on"
    field :tags,          :map, description: "the cluster tags to select where to run this job"
    field :format,        non_null(:sentinel_run_job_format), description: "the format of the job"
    field :gotestsum,     :sentinel_check_gotestsum_configuration, description: "the gotestsum configuration to use for this check"
    field :default,       :sentinel_check_integration_test_default_configuration, description: "default configuration for integration test runs: default test cases and global behavior (e.g. namespace labels and annotations for created resources)"
    field :cases,         list_of(:sentinel_check_integration_test_case_configuration), description: "a list of custom test cases to run for this check"
    field :rerun_failures,       :boolean, description: "whether to rerun failed tests"
    field :rerun_failures_count, :integer, description: "how many times to rerun failures"
    field :postrun_script,       :string, description: "a script to run after the integration test job completes"
  end

  object :sentinel_check_integration_test_default_configuration do
    field :ignore, :boolean, description: "whether to ignore default namespace/deployment labels and annotations"
    field :namespace_labels,       :map, description: "labels to apply to created namespaces"
    field :namespace_annotations,  :map, description: "annotations to apply to created namespaces"
    field :registry,                :string, description: "container image registry for test deployments"
    field :resource_annotations, :map, description: "annotations to apply to test deployments"
    field :resource_labels,      :map, description: "labels to apply to test deployments"
  end

  object :sentinel_check_gotestsum_configuration do
    field :p,        :string, description: "the value of the p flag for gotestsum"
    field :parallel, :string, description: "the value of the parallel flag for gotestsum"
  end

  object :sentinel_check_integration_test_case_configuration do
    field :type,          non_null(:sentinel_integration_test_case_type), description: "the type of test case to run"
    field :name,          non_null(:string), description: "the name of the test case"
    field :coredns,       :sentinel_check_integration_test_case_coredns_configuration, description: "the coredns configuration to use for this test case"
    field :loadbalancer,  :sentinel_check_integration_test_case_loadbalancer_configuration, description: "the loadbalancer configuration to use for this test case"
    field :pvc,           :sentinel_check_integration_test_case_pvc_configuration, description: "the pvc configuration to use for this test case"
    field :raw,           :sentinel_check_integration_test_case_raw_configuration, description: "the raw configuration to use for this test case"
  end

  @desc "test internal kubernetes dns resolution"
  object :sentinel_check_integration_test_case_coredns_configuration do
    field :dial_fqdns, list_of(:string), description: "the fqdns to dial for this test case"
    field :delay,      :string, description: "the delay to use before dialing the fqdns for this test case"
    field :retries,    :integer, description: "the retries to use for this test case"
  end

  @desc "test provisioning a load balancer service"
  object :sentinel_check_integration_test_case_loadbalancer_configuration do
    field :namespace,   non_null(:string), description: "the namespace to use for this test case"
    field :name_prefix, non_null(:string), description: "the name prefix to use for this test case"
    field :annotations, :map, description: "the annotations to use for this test case"
    field :labels,      :map, description: "the labels to use for this test case"

    field :dns_probe,   :sentinel_check_integration_test_case_dns_probe_configuration, description: "the dns probe configuration to use for this test case"
  end

  object :sentinel_check_integration_test_case_dns_probe_configuration do
    field :fqdn,    non_null(:string), description: "the fqdn to probe for this test case"
    field :delay,   :string, description: "the delay to use before probing the fqdn for this test case"
    field :retries, :integer, description: "the retries to use for this test case"
  end

  object :sentinel_check_integration_test_case_pvc_configuration do
    field :name_prefix,   non_null(:string), description: "the name prefix to use for this test case"
    field :size,          non_null(:string), description: "the size of the pvc to use for this test case"
    field :storage_class, non_null(:string), description: "the storage class to use for this test case"
  end

  @desc "test provisioning a raw resource"
  object :sentinel_check_integration_test_case_raw_configuration do
    field :yaml,            non_null(:string), description: "the yaml to use for this test case"
    field :expected_result, :sentinel_raw_result, description: "the expected result of the test case"
  end

  object :sentinel_run do
    field :id,               non_null(:string), description: "the id of the run"
    field :status,           non_null(:sentinel_run_status), description: "the status of the run"
    field :completed_at,     :datetime, description: "the time the run completed"
    field :sentinel,         :sentinel, resolve: dataloader(Deployments), description: "the sentinel that was run"
    field :results,          list_of(:sentinel_run_result), description: "the results of the run"
    field :errors,           list_of(:service_error), description: "the errors of the run", resolve: dataloader(Deployments)

    field :checks, list_of(:sentinel_check), description: "the checks that were run"

    connection field :jobs, node_type: :sentinel_run_job do
      arg :check,  :string
      arg :status, :sentinel_run_job_status

      resolve &Deployments.sentinel_run_jobs/3
    end

    timestamps()
  end

  object :sentinel_run_result do
    field :name,             :string, description: "the name of the check"
    field :status,           non_null(:sentinel_run_status), description: "the status of the result"
    field :reason,           :string, description: "the reason for the result"
    field :job_count,        :integer, description: "the number of jobs that were run"
    field :successful_count, :integer, description: "the number of jobs that were successful"
    field :failed_count,     :integer, description: "the number of jobs that failed"
  end

  object :sentinel_statistic do
    field :status, non_null(:sentinel_run_status), description: "the status of the sentinel"
    field :count,  non_null(:integer), description: "the count of the sentinel"
  end

  object :sentinel_run_job do
    field :id,            non_null(:string), description: "the id of the job"
    field :status,        non_null(:sentinel_run_job_status), description: "the status of the job"
    field :format,        non_null(:sentinel_run_job_format), description: "the format of the job output"
    field :check,         :string, description: "the check that was run"
    field :output,        :string, description: "the output of the job"
    field :error,         :string, description: "a runtime or configuration error encountered while running the job"
    field :completed_at,  :datetime, description: "the time the job completed"
    field :git,           :git_ref, description: "the git repository to use for this job"
    field :uses_git,      :boolean, description: "whether this job uses test code defined in git", resolve: fn
      %Console.Schema.SentinelRunJob{git: %{ref: r}, repository_id: id}, _, _
        when is_binary(r) and is_binary(id) -> {:ok, true}
      _, _, _ -> {:ok, false}
    end

    @desc "the kubernetes job running this gate (should only be fetched lazily as this is a heavy operation)"
    field :job, :job do
      resolve fn run, _, _ -> Sentinels.run_job(run) end
    end

    field :job_spec, :job_gate_spec, description: "the job that was run", resolve: fn
      run, _, _ -> {:ok, Map.get(run, :job)}
    end

    field :reference,     :job_reference, description: "the reference to the job that was run"

    field :repository,    :git_repository, resolve: dataloader(Deployments), description: "the git repository to use for this job"
    field :cluster,       :cluster, resolve: dataloader(Deployments), description: "the cluster that the job was run on"
    field :sentinel_run,  :sentinel_run, resolve: dataloader(Deployments), description: "the run that the job was run on"

    timestamps()
  end

  connection node_type: :sentinel
  connection node_type: :sentinel_run
  connection node_type: :sentinel_run_job

  object :public_sentinel_queries do
    connection field :cluster_sentinel_run_jobs, node_type: :sentinel_run_job do
      middleware ClusterAuthenticated

      resolve &Deployments.cluster_sentinel_run_jobs/2
    end

    field :sentinel_run_job, :sentinel_run_job do
      middleware Authenticated, :cluster
      middleware Scope, resource: :sentinel_run_job, action: :read
      arg :id, non_null(:id)

      resolve &Deployments.sentinel_run_job/2
    end
  end

  object :public_sentinel_mutations do
    field :update_sentinel_run_job, :sentinel_run_job do
      middleware ClusterAuthenticated
      middleware Scope, resource: :sentinel_run_job, action: :write
      arg :id, non_null(:id)
      arg :attributes, :sentinel_run_job_update_attributes

      resolve &Deployments.update_sentinel_run_job/2
    end
  end

  object :sentinel_queries do
    field :sentinel, :sentinel do
      middleware Authenticated
      middleware Scope,
        resource: :sentinel,
        action: :read
      arg :id,   :id
      arg :name, :string

      resolve &Deployments.sentinel/2
    end

    field :sentinel_run, :sentinel_run do
      middleware Authenticated
      middleware Scope,
        resource: :sentinel,
        action: :read
      arg :id, :id

      resolve &Deployments.sentinel_run/2
    end

    connection field :sentinels, node_type: :sentinel do
      middleware Authenticated
      middleware Scope,
        resource: :sentinel,
        action: :read
      arg :q,      :string
      arg :status, :sentinel_run_status

      resolve &Deployments.sentinels/2
    end

    field :sentinel_statistics, list_of(:sentinel_statistic) do
      middleware Authenticated
      arg :q, :string

      resolve &Deployments.sentinel_statistics/2
    end
  end

  object :sentinel_mutations do
    field :create_sentinel, :sentinel do
      middleware Authenticated
      middleware Scope,
        resource: :sentinel,
        action: :write
      arg :attributes, :sentinel_attributes

      resolve &Deployments.create_sentinel/2
    end

    field :update_sentinel, :sentinel do
      middleware Authenticated
      middleware Scope,
        resource: :sentinel,
        action: :write
      arg :id, non_null(:id)
      arg :attributes, :sentinel_attributes

      resolve &Deployments.update_sentinel/2
    end

    field :delete_sentinel, :sentinel do
      middleware Authenticated
      middleware Scope,
        resource: :sentinel,
        action: :write
      arg :id, non_null(:id)

      resolve &Deployments.delete_sentinel/2
    end

    field :run_sentinel, :sentinel_run do
      middleware Authenticated
      middleware Scope,
        resource: :sentinel,
        action: :read
      arg :id,        :id
      arg :name,      :string
      arg :overrides, :sentinel_run_overrides

      resolve &Deployments.run_sentinel/2
    end
  end
end
