defmodule Console.Schema.Sentinel do
  use Console.Schema.Base
  alias Console.Schema.{
    SentinelRun,
    SentinelRunJob,
    GitRepository,
    Service,
    Cluster,
    Project,
    PolicyBinding,
    User,
    Gates.JobSpec
  }
  alias Console.Deployments.Policies.Rbac

  defenum CheckType, log: 0, kubernetes: 1, integration_test: 2
  defenum IntegrationTestCaseType, coredns: 0, loadbalancer: 1, raw: 2, pvc: 3
  defenum SentinelRawResult, success: 0, failed: 1

  schema "sentinels" do
    field :name,        :string
    field :status,      SentinelRun.Status, default: :pending
    field :description, :string
    field :last_run_at, :utc_datetime_usec
    field :crontab,     :string
    field :next_run_at, :utc_datetime_usec
    # whether this sentinel may target clusters outside its own project, which takes global access to set or change
    field :global,      :boolean, default: false

    belongs_to :repository, GitRepository
    belongs_to :project,    Project

    embeds_one :git, Service.Git, on_replace: :update

    embeds_many :checks, SentinelCheck, on_replace: :delete do
      field :type,      CheckType
      field :name,      :string
      field :rule_file, :string

      embeds_one :configuration, CheckConfiguration, on_replace: :update do
        embeds_one :log, LogConfiguration, on_replace: :update do
          field :query,      :string
          field :cluster_id, :binary_id
          field :namespaces, {:array, :string}
          field :duration,   :string

          embeds_many :facets, Facet, on_replace: :delete do
            field :key,  :string
            field :value, :string
          end
        end

        embeds_one :kubernetes, KubernetesConfiguration, on_replace: :update do
          field :group,      :string
          field :version,    :string
          field :kind,       :string
          field :name,       :string
          field :namespace,  :string
          field :cluster_id, :binary_id
        end

        embeds_one :integration_test, IntegrationTestConfiguration, on_replace: :update do
          embeds_one :job, JobSpec, on_replace: :update

          field :rerun_failures,       :boolean, default: false
          field :rerun_failures_count, :integer, default: 2
          field :postrun_script,       :string

          embeds_one :gotestsum, GoTestSum, on_replace: :update do
            field :p,        :string
            field :parallel, :string
          end

          embeds_one :default, DefaultConfiguration, on_replace: :update do
            field :ignore,                :boolean, default: false
            field :namespace_labels,      :map
            field :namespace_annotations, :map

            field :registry,               :string
            field :resource_annotations, :map
            field :resource_labels,      :map
          end

          embeds_many :cases, IntegrationTestCase, on_replace: :delete do
            field :type, IntegrationTestCaseType
            field :name, :string

            embeds_one :coredns, CoreDNSConfiguration, on_replace: :update do
              field :dial_fqdns, {:array, :string}
              field :delay,      :string
              field :retries,    :integer
            end

            embeds_one :loadbalancer, LoadBalancerConfiguration, on_replace: :update do
              field :namespace,   :string
              field :name_prefix, :string
              field :annotations, :map
              field :labels,      :map

              embeds_one :dns_probe, DNSProbeConfiguration, on_replace: :update do
                field :fqdn,    :string
                field :delay,   :string
                field :retries, :integer
              end
            end

            embeds_one :pvc, PVCConfiguration, on_replace: :update do
              field :name_prefix,   :string
              field :size,          :string
              field :storage_class, :string
            end

            embeds_one :raw, RawConfiguration, on_replace: :update do
              field :yaml,            :string
              field :expected_result, SentinelRawResult, default: :success
            end
          end

          embeds_one :git, Service.Git, on_replace: :update
          field :repository_id, :binary_id

          field :format, SentinelRunJob.Format, default: :junit
          field :tags,   :map
          field :distro, Cluster.Distro
        end
      end
    end

    timestamps()
  end

  @doc "The cluster a check reads from directly (log and kubernetes checks), if it names one"
  def check_cluster_id(%{type: :log, configuration: %{log: %{cluster_id: id}}}), do: id
  def check_cluster_id(%{type: :kubernetes, configuration: %{kubernetes: %{cluster_id: id}}}), do: id
  def check_cluster_id(_), do: nil

  @doc "Every cluster the checks of a sentinel read from directly"
  def cluster_ids(%__MODULE__{checks: checks}),
    do: (checks || []) |> Enum.map(&check_cluster_id/1) |> Enum.filter(&is_binary/1) |> Enum.uniq()

  def for_status(query \\ __MODULE__, status) do
    from(s in query, where: s.status == ^status)
  end

  def for_user(query \\ __MODULE__, %User{} = user) do
    Rbac.globally_readable(query, user, fn query, id, groups ->
      from(f in query,
        join: p in assoc(f, :project),
        left_join: b in PolicyBinding,
          on: b.policy_id == p.read_policy_id or b.policy_id == p.write_policy_id,
        where: b.user_id == ^id or b.group_id in ^groups,
        distinct: true
      )
    end)
  end

  def pollable(query \\ __MODULE__) do
    from(s in query, where: not is_nil(s.next_run_at) and s.next_run_at < ^DateTime.utc_now())
  end

  def search(query \\ __MODULE__, search) do
    from(s in query, where: ilike(s.name, ^"%#{search}%"))
  end

  def statuses(query \\ __MODULE__) do
    from(s in query, group_by: s.status, select: %{status: s.status, count: count(s.id, :distinct)})
  end

  def ordered(query \\ __MODULE__, order \\ [asc: :name]) do
    from(s in query, order_by: ^order)
  end

  def limit(query \\ __MODULE__, limit) do
    from(s in query, limit: ^limit)
  end

  @valid ~w(name description status last_run_at repository_id project_id crontab global)a

  def changeset(model, attrs \\ %{}) do
    model
    |> cast(attrs, @valid)
    |> cast_embed(:git)
    |> cast_embed(:checks, with: &check_changeset/2)
    |> determine_next_run()
    |> unique_constraint(:name, message: "a sentinel with this name already exists")
    |> validate_length(:name, max: 255)
    |> validate_required([:name, :status])
  end

  def check_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(type name rule_file)a)
    |> cast_embed(:configuration, with: &configuration_changeset/2)
    |> validate_required([:type, :name])
  end

  defp configuration_changeset(model, attrs) do
    model
    |> cast(attrs, [])
    |> cast_embed(:log, with: &log_changeset/2)
    |> cast_embed(:kubernetes, with: &kubernetes_changeset/2)
    |> cast_embed(:integration_test, with: &integration_test_changeset/2)
  end

  defp log_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(query cluster_id namespaces duration)a)
    |> cast_embed(:facets, with: &facet_changeset/2)
    |> validate_required(~w(duration query)a)
  end

  defp facet_changeset(model, attrs) do
    cast(model, attrs, ~w(key value)a)
    |> validate_required(~w(key value)a)
  end

  defp kubernetes_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(group version kind name namespace cluster_id)a)
    |> validate_required(~w(version kind name cluster_id)a)
  end

  defp integration_test_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(tags distro format repository_id rerun_failures postrun_script rerun_failures_count)a)
    |> cast_embed(:job)
    |> cast_embed(:git)
    |> cast_embed(:gotestsum, with: &gotestsum_changeset/2)
    |> cast_embed(:cases, with: &integration_test_case_changeset/2)
    |> cast_embed(:default, with: &default_changeset/2)
    |> validate_required(~w(format)a)
  end

  defp gotestsum_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(p parallel)a)
  end

  defp integration_test_case_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(type name)a)
    |> cast_embed(:coredns, with: &coredns_changeset/2)
    |> cast_embed(:loadbalancer, with: &loadbalancer_changeset/2)
    |> cast_embed(:raw, with: &raw_changeset/2)
    |> cast_embed(:pvc, with: &pvc_changeset/2)
    |> validate_required(~w(type name)a)
  end

  defp default_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(ignore namespace_labels namespace_annotations registry resource_annotations resource_labels)a)
  end

  defp coredns_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(dial_fqdns delay retries)a)
    |> validate_required(~w(dial_fqdns)a)
    |> kubernetes_duration(:delay)
  end

  defp loadbalancer_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(namespace name_prefix annotations labels)a)
    |> validate_required(~w(namespace name_prefix)a)
    |> cast_embed(:dns_probe, with: &dns_probe_changeset/2)
  end

  defp raw_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(yaml expected_result)a)
    |> validate_required(~w(yaml expected_result)a)
  end

  defp dns_probe_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(fqdn delay retries)a)
    |> validate_required(~w(fqdn delay retries)a)
    |> kubernetes_duration(:delay)
  end

  defp pvc_changeset(model, attrs) do
    model
    |> cast(attrs, ~w(name_prefix size storage_class)a)
    |> validate_required(~w(name_prefix size storage_class)a)
  end
end
