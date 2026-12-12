defmodule Console.Deployments.PubSub.PreviewTest do
  use Console.DataCase, async: true
  use Mimic
  alias Console.{PubSub, Repo}
  alias Console.Deployments.PubSub.Preview

  setup do
    {:ok, bot: bot("console")}
  end

  describe "PullRequestCreated" do
    test "it will create a preview instance" do
      flow = insert(:flow)
      pr = insert(:pull_request, status: :open, flow: flow, commit_sha: "pr-123", preview: "test")
      service = insert(:service, namespace: "test", flow: flow)
      template = insert(:preview_environment_template,
        name: "test",
        flow: flow,
        reference_service: service,
        template: build(:service_template,
          namespace: "test-{{ commitSha }}",
          helm: %{values: """
            image:
              tag: {{ commitSha }}
            """
          },
          name: "test-{{ commitSha }}"
        )
      )

      event = %PubSub.PullRequestCreated{item: pr}
      {:ok, inst} = Preview.handle_event(event)

      assert inst.pull_request_id == pr.id
      assert inst.template_id == template.id

      %{service: svc} = Repo.preload(inst, :service)
      assert svc.namespace == "test-pr-123"
      assert svc.name == "test-pr-123"
      assert svc.repository_id == service.repository_id
      assert Jason.decode!(Console.Schema.Service.Helm.values(svc.helm)) == %{"image" => %{"tag" => "pr-123"}}
    end

    test "it will set preview_expires_at from the template ttl" do
      flow = insert(:flow)
      pr = insert(:pull_request, status: :open, flow: flow, commit_sha: "pr-123", preview: "test")
      service = insert(:service, namespace: "test", flow: flow)
      template = insert(:preview_environment_template,
        name: "test",
        flow: flow,
        preview_ttl: 3600,
        reference_service: service,
        template: build(:service_template,
          namespace: "test-{{ commitSha }}",
          name: "test-{{ commitSha }}"
        )
      )

      event = %PubSub.PullRequestCreated{item: pr}
      {:ok, inst} = Preview.handle_event(event)

      assert inst.template_id == template.id
      assert inst.preview_expires_at
      assert DateTime.diff(inst.preview_expires_at, DateTime.utc_now()) in 3590..3605
    end

    test "it will not set preview_expires_at when the template ttl is nil" do
      flow = insert(:flow)
      pr = insert(:pull_request, status: :open, flow: flow, commit_sha: "pr-123", preview: "test")
      service = insert(:service, namespace: "test", flow: flow)
      template = insert(:preview_environment_template,
        name: "test",
        flow: flow,
        reference_service: service,
        template: build(:service_template,
          namespace: "test-{{ commitSha }}",
          name: "test-{{ commitSha }}"
        )
      )
      {:ok, _} = template |> Ecto.Changeset.change(%{preview_ttl: nil}) |> Repo.update()

      event = %PubSub.PullRequestCreated{item: pr}
      {:ok, inst} = Preview.handle_event(event)

      refute inst.preview_expires_at
    end

    @tag :capture_log
    test "it will not create a preview instance when the flow is at max previews" do
      flow = insert(:flow, max_previews: 1)
      pr = insert(:pull_request, status: :open, flow: flow, commit_sha: "pr-123", preview: "test")
      service = insert(:service, namespace: "test", flow: flow)
      template = insert(:preview_environment_template,
        name: "test",
        flow: flow,
        reference_service: service,
        template: build(:service_template,
          namespace: "test-{{ commitSha }}",
          name: "test-{{ commitSha }}"
        )
      )
      insert(:preview_environment_instance, template: template)

      event = %PubSub.PullRequestCreated{item: pr}
      {:error, msg} = Preview.handle_event(event)

      assert msg =~ "maximum of 1 preview"
      refute Repo.get_by(Console.Schema.PreviewEnvironmentInstance, pull_request_id: pr.id)
    end

    test "it ignores deleted preview services when enforcing max previews" do
      flow = insert(:flow, max_previews: 1)
      pr = insert(:pull_request, status: :open, flow: flow, commit_sha: "pr-123", preview: "test")
      service = insert(:service, namespace: "test", flow: flow)
      template = insert(:preview_environment_template,
        name: "test",
        flow: flow,
        reference_service: service,
        template: build(:service_template,
          namespace: "test-{{ commitSha }}",
          name: "test-{{ commitSha }}"
        )
      )
      insert(:preview_environment_instance,
        template: template,
        service: insert(:service, deleted_at: Timex.now())
      )

      event = %PubSub.PullRequestCreated{item: pr}
      {:ok, inst} = Preview.handle_event(event)

      assert inst.pull_request_id == pr.id
      assert inst.template_id == template.id
    end

    test "it will can intelligently merge a helm preview instance" do
      flow = insert(:flow)
      pr = insert(:pull_request, status: :open, flow: flow, commit_sha: "pr-123", preview: "test")
      service = insert(:service, namespace: "test", flow: flow, helm: %{url: "https://helm.sh/repo", chart: "test", version: "1.0.0"})
      template = insert(:preview_environment_template,
        name: "test",
        flow: flow,
        reference_service: service,
        template: build(:service_template,
          namespace: "test-{{ commitSha }}",
          helm: %{values: """
            image:
              tag: {{ commitSha }}
            """
          },
          name: "test-{{ commitSha }}"
        )
      )

      event = %PubSub.PullRequestCreated{item: pr}
      {:ok, inst} = Preview.handle_event(event)

      assert inst.pull_request_id == pr.id
      assert inst.template_id == template.id

      %{service: svc} = Repo.preload(inst, :service)
      assert svc.namespace == "test-pr-123"
      assert svc.name == "test-pr-123"
      assert svc.repository_id == service.repository_id
      assert svc.helm.url == "https://helm.sh/repo"
      assert svc.helm.chart == "test"
      assert svc.helm.version == "1.0.0"
      assert Jason.decode!(Console.Schema.Service.Helm.values(svc.helm)) == %{"image" => %{"tag" => "pr-123"}}
    end
  end

  describe "PullRequestUpdated" do
    test "it will update a preview instance" do
      flow = insert(:flow)
      pr = insert(:pull_request, status: :closed, flow: flow, commit_sha: "123", preview: "test")
      ref = insert(:service, namespace: "test", flow: flow)
      template = insert(:preview_environment_template,
        name: "test",
        flow: flow,
        reference_service: ref,
        template: build(:service_template,
          namespace: "test-{{ commitSha }}",
          helm: %{values: """
            image:
              tag: {{ commitSha }}
            """
          },
          name: "test-{{ commitSha }}"
        )
      )
      service = insert(:service, namespace: "test-123", name: "test-123", flow: flow)
      insert(:preview_environment_instance,
        pull_request: pr,
        template: template,
        service: service
      )

      event = %PubSub.PullRequestUpdated{item: pr}
      {:ok, service} = Preview.handle_event(event)
      assert refetch(service).deleted_at
    end
  end

  describe "PreviewEnvironmentInstanceCreated" do
    test "it will create a preview instance" do
      insert(:scm_connection, name: "github", type: :github, token: "token", default: true)
      flow = insert(:flow)
      pr = insert(:pull_request,
        status: :open,
        flow: flow,
        commit_sha: "123",
        preview: "test",
        url: "https://github.com/pluralsh/console/pull/123"
      )

      ref = insert(:service, namespace: "test", flow: flow)
      template = insert(:preview_environment_template,
        name: "test",
        flow: flow,
        reference_service: ref,
        template: build(:service_template,
          namespace: "test-{{ commitSha }}",
          helm: %{values: """
            image:
              tag: {{ commitSha }}
            """
          },
          name: "test-{{ commitSha }}"
        )
      )
      service = insert(:service, namespace: "test-123", name: "test-123", flow: flow)
      inst = insert(:preview_environment_instance,
        pull_request: pr,
        template: template,
        service: service
      )
      expect(Tentacat.Pulls.Reviews, :create, fn _, _, _, _, _ -> {:ok, %{"id" => "id"}, :ok} end)

      event = %PubSub.PreviewEnvironmentInstanceCreated{item: inst}
      {:ok, inst} = Preview.handle_event(event)

      assert inst.status.comment_id == "id"
    end
  end

  describe "ServiceUpdated" do
    test "it will update the comment on a service" do
      insert(:scm_connection, name: "github", type: :github, token: "token", default: true)
      flow = insert(:flow)
      pr = insert(:pull_request,
        status: :open,
        flow: flow,
        commit_sha: "123",
        preview: "test",
        url: "https://github.com/pluralsh/console/pull/123"
      )

      ref = insert(:service, namespace: "test", flow: flow)
      template = insert(:preview_environment_template,
        name: "test",
        flow: flow,
        reference_service: ref,
        template: build(:service_template,
          namespace: "test-{{ commitSha }}",
          helm: %{values: """
            image:
              tag: {{ commitSha }}
            """
          },
          name: "test-{{ commitSha }}"
        )
      )
      service = insert(:service, namespace: "test-123", name: "test-123", flow: flow)
      insert(:preview_environment_instance,
        pull_request: pr,
        template: template,
        service: service,
        status: %{comment_id: "id"}
      )
      expect(Tentacat, :put, fn _, _, _ -> {:ok, %{"id" => "id"}, :ok} end)

      event = %PubSub.ServiceUpdated{item: service}
      {:ok, "id"} = Preview.handle_event(event)
    end

    test "it can backfill updates on preview template services" do
      flow = insert(:flow)
      pr = insert(:pull_request, status: :open, flow: flow, commit_sha: "pr-123", preview: "test")
      service = insert(:service, namespace: "test", flow: flow)
      template = insert(:preview_environment_template,
        name: "test",
        flow: flow,
        reference_service: service,
        template: build(:service_template,
          namespace: "test-{{ commitSha }}",
          helm: %{values: """
            image:
              tag: {{ commitSha }}
            """
          },
          name: "test-{{ commitSha }}"
        )
      )
      preview_service = insert(:service, namespace: "test-123", name: "test-123", flow: flow)
      insert(:preview_environment_instance,
        pull_request: pr,
        template: template,
        service: preview_service,
        status: %{comment_id: "id"}
      )

      event = %PubSub.ServiceUpdated{item: service}
      :ok = Preview.handle_event(event)

      %{"image" => %{"tag" => "pr-123"}} = Jason.decode!(Console.Schema.Service.Helm.values(refetch(preview_service).helm))
    end
  end
end
