defmodule ConsoleWeb.WebhookControllerTest do
  use ConsoleWeb.ConnCase, async: true

  describe "#cluster/2" do
    test "it can handle a dashboard cluster id request", %{conn: conn} do
      cluster = insert(:cluster)
      user = insert(:user)

      {:ok, token, _} = Console.Guardian.encode_and_sign(user, %{})

      resp =
        conn
        |> put_req_header("authorization", "Bearer plrl:#{cluster.id}:#{token}")
        |> get("/v1/dashboard/cluster")
        |> response(200)

      assert resp == cluster.id
    end

    test "it accepts a temporary credential's jwt, but only for its own cluster", %{conn: conn} do
      cluster = insert(:cluster)
      other = insert(:cluster)
      user = insert(:user)

      {:ok, token, _} = Console.Guardian.encode_and_sign(user, %{},
        token_type: Console.Guardian.jit_typ(),
        ttl: {10, :minute},
        jit: %{cluster_id: cluster.id, group: "plrl:jit:ops", request_id: Ecto.UUID.generate()}
      )

      resp =
        conn
        |> put_req_header("authorization", "Bearer plrl:#{cluster.id}:#{token}")
        |> get("/v1/dashboard/cluster")
        |> response(200)
      assert resp == cluster.id

      build_conn()
      |> put_req_header("authorization", "Bearer plrl:#{other.id}:#{token}")
      |> get("/v1/dashboard/cluster")
      |> response(400)

      # a sudo jwt is no good either
      {:ok, sudo, _} = Console.Guardian.encode_and_sign(user, %{}, token_type: Console.Guardian.sudo_typ(), ttl: {10, :minute})
      build_conn()
      |> put_req_header("authorization", "Bearer plrl:#{cluster.id}:#{sudo}")
      |> get("/v1/dashboard/cluster")
      |> response(400)
    end
  end

  describe "#teams/2" do
    test "it ignores requests for unknown chat connections", %{conn: conn} do
      conn
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/teams/#{Ecto.UUID.generate()}", Jason.encode!(%{"type" => "message"}))
      |> json_response(200)
      |> then(&assert(&1["ignored"]))
    end

    test "it rejects requests without a valid bot framework token", %{conn: conn} do
      chat = insert(:chat_connection,
        type: :teams,
        configuration: %{teams: %{client_id: "cid", client_secret: "secret", tenant_id: "tid"}}
      )

      conn
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer not-a-real-jwt")
      |> post("/ext/v1/webhooks/teams/#{chat.id}", Jason.encode!(%{"type" => "message"}))
      |> response(401)
    end
  end

  describe "#scm/2" do
    test "it returns 403 for azure devops webhook without valid basic auth", %{conn: conn} do
      hook = insert(:scm_webhook, type: :azure_devops)
      payload = Jason.encode!(%{})

      conn
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/azure_devops/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it returns 200 for azure devops webhook with valid basic auth", %{conn: conn} do
      hook = insert(:scm_webhook, type: :azure_devops)
      payload = Jason.encode!(%{})

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.hmac))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/azure_devops/#{hook.external_id}", payload)
      |> response(200)
    end

    test "it ignores azure devops webhook with pull request payload and empty reviewers", %{conn: conn} do
      hook = insert(:scm_webhook, type: :azure_devops)

      payload =
        Jason.encode!(%{
          "eventType" => "git.pullrequest.created",
          "resource" => %{
            "pullRequestId" => 77,
            "title" => "Refactor release pipeline",
            "description" => "Simplifies promotion orchestration.",
            "status" => "active",
            "url" => "https://dev.azure.com/org/project/_git/repo/pullrequest/77",
            "reviewers" => []
          }
        })

      result =
        conn
        |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.hmac))
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/azure_devops/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["ignored"]
    end

    test "it ignores azure devops webhook when repository webUrl is missing", %{conn: conn} do
      hook = insert(:scm_webhook, type: :azure_devops)

      payload =
        Jason.encode!(%{
          "eventType" => "git.pullrequest.created",
          "resource" => %{
            "pullRequestId" => 77,
            "title" => "Refactor release pipeline",
            "description" => "Simplifies promotion orchestration.",
            "status" => "active",
            "reviewers" => [%{"displayName" => "Reviewer", "vote" => 10}]
          }
        })

      result =
        conn
        |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.hmac))
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/azure_devops/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["ignored"]
    end

    test "it can handle group memberships", %{conn: conn} do
      hook = insert(:scm_webhook, type: :github)
      group = insert(:group, name: "some-org:some-group")
      user = insert(:user)

      payload = Jason.encode!(%{
        "action" => "membership",
        "organization" => %{"name" => "some-org"},
        "team" => %{"name" => "some-group"},
        "member" => %{"email" => user.email}
      })
      hmac = :crypto.mac(:hmac, :sha256, hook.hmac, payload)
             |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature-256", "sha256=#{hmac}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/github/#{hook.external_id}", payload)
      |> response(200)

      assert Console.Services.Users.get_group_member(group.id, user.id)
    end

    test "it will ignore if the group membership if the group isn't precreated", %{conn: conn} do
      hook = insert(:scm_webhook, type: :github)
      insert(:user)

      payload = Jason.encode!(%{
        "action" => "membership",
        "organization" => %{"name" => "some-org"},
        "team" => %{"name" => "some-group"}
      })
      hmac = :crypto.mac(:hmac, :sha256, hook.hmac, payload)
             |> Base.encode16(case: :lower)

      result =
        conn
        |> put_req_header("x-hub-signature-256", "sha256=#{hmac}")
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/github/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["ignored"]
    end

    test "it can process a github pr webhook", %{conn: conn} do
      hook = insert(:scm_webhook)
      pr = insert(:pull_request)

      payload = Jason.encode!(%{"pull_request" => %{"html_url" => pr.url, "merged" => true}})
      hmac = :crypto.mac(:hmac, :sha256, hook.hmac, payload)
             |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature-256", "sha256=#{hmac}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/github/#{hook.external_id}", payload)
      |> response(200)

      assert refetch(pr).status == :merged

      assert_receive {:event, %Console.PubSub.ScmWebhook{item: %{"pull_request" => %{}}, actor: sender}}
      assert sender.id == hook.id
    end

    test "it can associate a flow with a pr and preview environment", %{conn: conn} do
      hook = insert(:scm_webhook)
      pr   = insert(:pull_request)
      flow = insert(:flow)

      payload = Jason.encode!(%{
        "pull_request" => %{
          "html_url" => pr.url,
          "body" => """
          Plural Flow: #{flow.name}
          Plural Preview: test
          """
        }
      })
      hmac = :crypto.mac(:hmac, :sha256, hook.hmac, payload)
             |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature-256", "sha256=#{hmac}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/github/#{hook.external_id}", payload)
      |> response(200)

      pr = refetch(pr)
      assert pr.flow_id == flow.id
      assert pr.preview == "test"
    end

    test "it can detect and create stack prs", %{conn: conn} do
      stack = insert(:stack)
      hook = insert(:scm_webhook)
      url = "https://github.com/pr/url"

      payload = Jason.encode!(%{"pull_request" => %{
        "html_url" => url,
        "title" => "some title",
        "head" => %{"ref" => "plrl/stack/#{stack.name}"}
      }})
      hmac = :crypto.mac(:hmac, :sha256, hook.hmac, payload)
             |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature-256", "sha256=#{hmac}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/github/#{hook.external_id}", payload)
      |> response(200)

      %{id: id} = pr = Console.Repo.get_by(Console.Schema.PullRequest, url: url)
      assert pr.stack_id == stack.id

      assert_receive {:event, %Console.PubSub.PullRequestCreated{item: %{id: ^id}}}
    end

    test "it can detect and create flow prs", %{conn: conn} do
      flow = insert(:flow, name: "flow-test")
      hook = insert(:scm_webhook)
      url = "https://github.com/pr/url"

      payload = Jason.encode!(%{"pull_request" => %{
        "html_url" => url,
        "title" => "some title",
        "body" => "some body\nPlural Flow: flow-test",
        "head" => %{"ref" => "some-branch"}
      }})
      hmac = :crypto.mac(:hmac, :sha256, hook.hmac, payload)
             |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature-256", "sha256=#{hmac}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/github/#{hook.external_id}", payload)
      |> response(200)

      %{id: id} = pr = Console.Repo.get_by(Console.Schema.PullRequest, url: url)
      assert pr.flow_id == flow.id

      assert_receive {:event, %Console.PubSub.PullRequestCreated{item: %{id: ^id}}}
    end

    test "it can detect merge crons", %{conn: conn} do
      hook = insert(:scm_webhook)
      url = "https://github.com/pr/url"
      pr = insert(:pull_request, url: url)

      payload = Jason.encode!(%{"pull_request" => %{
        "html_url" => url,
        "title" => "some title",
        "body" => "some body\nPlural merge cron: 0 0 * * *",
        "head" => %{"ref" => "some-branch"}
      }})
      hmac = :crypto.mac(:hmac, :sha256, hook.hmac, payload)
             |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature-256", "sha256=#{hmac}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/github/#{hook.external_id}", payload)
      |> response(200)

      updated = refetch(pr)
      assert updated.merge_cron == "0 0 * * *"
      assert updated.merge_attempt_at
    end
  end

  describe "#observability/2" do
    test "it will ignore if no associated plural resource is found (grafana)", %{conn: conn} do
      hook = insert(:observability_webhook, type: :grafana)

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/observability/grafana/#{hook.external_id}", String.trim(Console.conf(:grafana_webhook_payload)))
      |> response(200)

      [] = Console.Repo.all(Console.Schema.Alert)
    end

    test "it will ignore if no associated plural resource is found (pagerduty)", %{conn: conn} do
      hook = insert(:observability_webhook, type: :pagerduty)
      payload = String.trim(Console.conf(:pagerduty_webhook_payload))

      # Calculate the signature (see https://developer.pagerduty.com/docs/verifying-webhook-signatures)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)
                  |> then(fn sig -> "v1=#{sig}" end)

      conn
      |> put_req_header("x-pagerduty-signature", signature)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/observability/pagerduty/#{hook.external_id}", payload)
      |> response(200)

      [] = Console.Repo.all(Console.Schema.Alert)
    end

    test "it will ignore if no associated plural resource is found (datadog)", %{conn: conn} do
      hook = insert(:observability_webhook, type: :datadog)

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/observability/datadog/#{hook.external_id}", String.trim(Console.conf(:datadog_webhook_firing_payload)))
      |> response(200)

      [] = Console.Repo.all(Console.Schema.Alert)
    end

    test "it will ignore if no associated plural resource is found (newrelic)", %{conn: conn} do
      hook = insert(:observability_webhook, type: :newrelic)

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/observability/newrelic/#{hook.external_id}", String.trim(Console.conf(:newrelic_webhook_payload)))
      |> response(200)

      [] = Console.Repo.all(Console.Schema.Alert)
    end

    test "it will ignore if no associated plural resource is found (alertops)", %{conn: conn} do
      hook = insert(:observability_webhook, type: :alertops)

      payload = String.trim(Console.conf(:alertops_webhook_payload))
                |> Jason.decode!()
                |> Map.drop(["plrl_project", "plrl_cluster", "plrl_service"])
                |> Jason.encode!()

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/observability/alertops/#{hook.external_id}", payload)
      |> response(200)

      [] = Console.Repo.all(Console.Schema.Alert)
    end

    test "it rejects alertops payloads with the wrong basic auth secret", %{conn: conn} do
      hook = insert(:observability_webhook, type: :alertops)
      payload = String.trim(Console.conf(:alertops_webhook_payload))

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", "wrong-secret"))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/observability/alertops/#{hook.external_id}", payload)
      |> response(403)

      [] = Console.Repo.all(Console.Schema.Alert)
    end

    test "it can handle payloads with text in body (grafana)", %{conn: conn} do
      hook = insert(:observability_webhook, type: :grafana)
      svc = insert(:service)

      %{"alerts" => [alert | _]} = webhook = String.trim(Console.conf(:grafana_webhook_payload)) |> Jason.decode!()
      alert = put_in(alert["annotations"]["summary"], "alert on\nPlural Service: #{svc.name}\nPlural Cluster: #{svc.cluster.handle}")
      webhook = Map.put(webhook, "alerts", [alert])

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/observability/grafana/#{hook.external_id}", Jason.encode!(webhook))
      |> response(200)

      [alert] = Console.Repo.all(Console.Schema.Alert)

      assert alert.service_id == svc.id
      assert_receive {:event, %Console.PubSub.AlertCreated{}}
    end

    test "it can handle payloads with text in body (pagerduty)", %{conn: conn} do
      hook = insert(:observability_webhook, type: :pagerduty)
      svc = insert(:service)

      webhook = String.trim(Console.conf(:pagerduty_webhook_payload)) |> Jason.decode!()

      # Add custom details to the PagerDuty payload
      webhook = put_in(webhook, ["event", "data", "custom_details"], %{
        "plrl_service" => svc.name,
        "plrl_cluster" => svc.cluster.handle,
        "plrl_project" => "test-project"
      })

      # Convert to JSON string
      payload = Jason.encode!(webhook)

      # Calculate the signature (see https://developer.pagerduty.com/docs/verifying-webhook-signatures)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)
                  |> then(fn sig -> "v1=#{sig}" end)

      conn
      |> put_req_header("x-pagerduty-signature", signature)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/observability/pagerduty/#{hook.external_id}", payload)
      |> response(200)

      [alert] = Console.Repo.all(Console.Schema.Alert)

      assert alert.service_id == svc.id
      assert_receive {:event, %Console.PubSub.AlertCreated{}}
    end

    test "it can handle payloads with text in body (datadog)", %{conn: conn} do
      hook = insert(:observability_webhook, type: :datadog)
      proj = insert(:project, name: "test-project")
      cluster = insert(:cluster, handle: "test-cluster")
      svc = insert(:service, name: "test-service", cluster: cluster)

      webhook = String.trim(Console.conf(:datadog_webhook_firing_payload)) |> Jason.decode!()

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/observability/datadog/#{hook.external_id}", Jason.encode!(webhook))
      |> response(200)

      [alert] = Console.Repo.all(Console.Schema.Alert)
                |> Enum.map(&Console.Repo.preload(&1, :tags))

      assert alert.service_id == svc.id
      assert alert.cluster_id == cluster.id
      assert alert.project_id == proj.id

      assert_receive {:event, %Console.PubSub.AlertCreated{}}
    end
  end

  test "it can handle payloads with text in body (newrelic)", %{conn: conn} do
    hook = insert(:observability_webhook, type: :newrelic)
    proj = insert(:project, name: "test-project")
    cluster = insert(:cluster, handle: "test-cluster")
    svc = insert(:service, name: "test-service", cluster: cluster)

    webhook = String.trim(Console.conf(:newrelic_webhook_payload)) |> Jason.decode!()

    conn
    |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
    |> put_req_header("content-type", "application/json")
    |> post("/ext/v1/webhooks/observability/newrelic/#{hook.external_id}", Jason.encode!(webhook))
    |> response(200)

    [alert] = Console.Repo.all(Console.Schema.Alert)
              |> Enum.map(&Console.Repo.preload(&1, :tags))

    assert alert.service_id == svc.id
    assert alert.cluster_id == cluster.id
    assert alert.project_id == proj.id

    assert_receive {:event, %Console.PubSub.AlertCreated{}}
  end

  test "it can handle payloads with text in body (alertops)", %{conn: conn} do
    hook = insert(:observability_webhook, type: :alertops)
    proj = insert(:project, name: "test-project")
    cluster = insert(:cluster, handle: "test-cluster")
    svc = insert(:service, name: "test-service", cluster: cluster)

    payload = String.trim(Console.conf(:alertops_webhook_payload))

    conn
    |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
    |> put_req_header("content-type", "application/json")
    |> post("/ext/v1/webhooks/observability/alertops/#{hook.external_id}", payload)
    |> response(200)

    [alert] = Console.Repo.all(Console.Schema.Alert)
              |> Enum.map(&Console.Repo.preload(&1, :tags))

    assert alert.type == :alertops
    assert alert.state == :firing
    assert alert.severity == :critical
    assert alert.fingerprint == "1527895AF1235DE"
    assert alert.title == "Server CPU Alert"
    assert alert.url == "http://myaccount.alertops.com/incidents"
    assert alert.service_id == svc.id
    assert alert.cluster_id == cluster.id
    assert alert.project_id == proj.id

    assert_receive {:event, %Console.PubSub.AlertCreated{}}
  end

  test "it resolves alertops payloads with an OK IncidentStatus", %{conn: conn} do
    hook = insert(:observability_webhook, type: :alertops)
    _proj = insert(:project, name: "test-project")
    cluster = insert(:cluster, handle: "test-cluster")
    _svc = insert(:service, name: "test-service", cluster: cluster)

    payload = String.trim(Console.conf(:alertops_webhook_payload))
              |> Jason.decode!()
              |> Map.put("IncidentStatus", "OK")
              |> Jason.encode!()

    conn
    |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
    |> put_req_header("content-type", "application/json")
    |> post("/ext/v1/webhooks/observability/alertops/#{hook.external_id}", payload)
    |> response(200)

    [alert] = Console.Repo.all(Console.Schema.Alert)

    assert alert.state == :resolved
  end

  test "it can handle sentry webhooks", %{conn: conn} do
    hook = insert(:observability_webhook, type: :sentry)
    flow = insert(:flow, name: "test-flow")
    webhook = String.trim(Console.conf(:sentry_webhook_payload))

    signature = :crypto.mac(:hmac, :sha256, hook.secret, webhook)
                  |> Base.encode16(case: :lower)

    conn
    |> put_req_header("sentry-hook-signature", signature)
    |> put_req_header("sentry-hook-resource", "event_alert")
    |> put_req_header("content-type", "application/json")
    |> post("/ext/v1/webhooks/observability/sentry/#{hook.external_id}", webhook)
    |> json_response(200)

    [alert] = Console.Repo.all(Console.Schema.Alert)

    assert alert.flow_id == flow.id
  end

  describe "#issue/2 (Linear)" do
    test "it returns 403 when linear-signature is missing", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :linear)
      payload = Jason.encode!(%{"type" => "Issue", "data" => %{"id" => "linear-123", "title" => "Bug", "url" => "https://linear.app/issue/123", "description" => "Desc", "state" => %{"name" => "Open"}}})

      conn
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/linear/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it returns 403 when linear-signature is invalid", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :linear)
      payload = Jason.encode!(%{"type" => "Issue", "data" => %{"id" => "linear-123", "title" => "Bug", "url" => "https://linear.app/issue/123", "description" => "Desc", "state" => %{"name" => "Open"}}})

      conn
      |> put_req_header("linear-signature", "invalid-signature")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/linear/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it will ignore if payload is invalid (wrong type)", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :linear)
      payload = Jason.encode!(%{"type" => "Comment", "data" => %{}})
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      result =
        conn
        |> put_req_header("linear-signature", signature)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/linear/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["ignored"]
      [] = Console.Repo.all(Console.Schema.Issue)
    end

    test "it will ignore if payload is invalid (missing data)", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :linear)
      payload = Jason.encode!(%{"type" => "Issue"})
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      result =
        conn
        |> put_req_header("linear-signature", signature)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/linear/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["ignored"]
      [] = Console.Repo.all(Console.Schema.Issue)
    end

    test "it can handle a valid Linear issue webhook and creates the issue", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :linear)
      insert(:issue, provider: :linear, external_id: "linear-issue-ext-123")
      linear_issue = %{
        "id" => "linear-issue-ext-123",
        "title" => "Fix login bug",
        "url" => "https://linear.app/team/issue/123",
        "description" => "Users cannot log in on mobile",
        "state" => %{"name" => "In Progress"}
      }
      payload = Jason.encode!(%{"type" => "Issue", "data" => linear_issue})
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      result =
        conn
        |> put_req_header("linear-signature", signature)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/linear/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["message"] == "persisted issue"
      refute result["ignored"]

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.provider == :linear
      assert issue.external_id == "linear-issue-ext-123"
      assert issue.title == "Fix login bug"
      assert issue.url == "https://linear.app/team/issue/123"
      assert issue.body == "Users cannot log in on mobile"
      assert issue.status == :in_progress
    end

    test "it can associate issue with flow when body contains Plural Flow", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :linear)
      flow = insert(:flow, name: "my-flow")
      linear_issue = %{
        "id" => "linear-issue-with-flow",
        "title" => "Task",
        "url" => "https://linear.app/team/issue/456",
        "description" => "Plural Flow: my-flow",
        "state" => %{"name" => "Done"}
      }
      payload = Jason.encode!(%{"type" => "Issue", "data" => linear_issue})
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("linear-signature", signature)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/linear/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.flow_id == flow.id
      assert issue.status == :completed
    end

    test "it upserts issue when external_id already exists", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :linear)
      external_id = "linear-upsert-me"
      insert(:issue, external_id: external_id, provider: :linear, title: "Old title", url: "https://linear.app/old", body: "Old body", status: :open)
      linear_issue = %{
        "id" => external_id,
        "title" => "Updated title",
        "url" => "https://linear.app/team/issue/789",
        "description" => "Updated body",
        "state" => %{"name" => "Done"}
      }
      payload = Jason.encode!(%{"type" => "Issue", "data" => linear_issue})
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("linear-signature", signature)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/linear/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == external_id
      assert issue.title == "Updated title"
      assert issue.url == "https://linear.app/team/issue/789"
      assert issue.body == "Updated body"
      assert issue.status == :completed
    end

    test "it matches workbench substring on non-first line in linear description", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :linear)
      wh = insert(:workbench_webhook, issue_webhook: hook, matches: %{substring: "match-me"})

      linear_issue = %{
        "id" => "linear-multiline-substring",
        "title" => "Investigate webhook filtering",
        "url" => "https://linear.app/team/issue/999",
        "description" => "first line\nmatch-me on second line",
        "state" => %{"name" => "Open"}
      }

      payload = Jason.encode!(%{"type" => "Issue", "data" => linear_issue})

      signature =
        :crypto.mac(:hmac, :sha256, hook.secret, payload)
        |> Base.encode16(case: :lower)

      conn
      |> put_req_header("linear-signature", signature)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/linear/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.workbench_id == wh.workbench_id
      assert issue.workbench_webhook_id == wh.id
    end
  end

  describe "#issue/2 (Jira)" do
    test "it accepts admin webhooks signed with x-hub-signature", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :jira)
      insert(:workbench_webhook, issue_webhook: hook, matches: %{substring: "Checkout"})
      payload = Jason.encode!(%{
        "webhookEvent" => "jira:issue_created",
        "issue" => %{
          "key" => "OPS-42",
          "self" => "https://mycompany.atlassian.net/rest/api/2/issue/10001",
          "fields" => %{"summary" => "Checkout is down", "description" => "500s", "status" => %{"name" => "To Do"}}
        }
      })
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload) |> Base.encode16(case: :lower)

      result =
        conn
        |> put_req_header("x-hub-signature", "sha256=#{signature}")
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/jira/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["message"] == "persisted issue"
      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == "OPS-42"
      assert issue.url == "https://mycompany.atlassian.net/browse/OPS-42"
    end

    test "it rejects an invalid x-hub-signature even with a valid secret header", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :jira)
      payload = Jason.encode!(%{"issue" => %{"key" => "PROJ-1"}})

      conn
      |> put_req_header("x-hub-signature", "sha256=deadbeef")
      |> put_req_header("x-atlassian-webhook-secret", hook.secret)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/jira/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it rejects x-hub-signature with an unsupported method", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :jira)
      payload = Jason.encode!(%{"issue" => %{"key" => "PROJ-1"}})
      signature = :crypto.mac(:hmac, :md5, hook.secret, payload) |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature", "md5=#{signature}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/jira/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it returns 403 when x-atlassian-webhook-secret is missing", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :jira)
      payload = Jason.encode!(%{"issue" => %{"key" => "PROJ-123", "fields" => %{"summary" => "Bug", "description" => "Desc", "status" => %{"name" => "Open"}}, "self" => "https://mycompany.atlassian.net/rest/api/2/issue/123"}})

      conn
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/jira/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it returns 403 when x-atlassian-webhook-secret is invalid", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :jira)
      payload = Jason.encode!(%{"issue" => %{"key" => "PROJ-123", "fields" => %{"summary" => "Bug", "description" => "Desc", "status" => %{"name" => "Open"}}, "self" => "https://mycompany.atlassian.net/rest/api/2/issue/123"}})

      conn
      |> put_req_header("x-atlassian-webhook-secret", "invalid-secret")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/jira/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it will ignore if payload is invalid (missing issue)", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :jira)
      payload = Jason.encode!(%{"webhookEvent" => "jira:issue_created"})

      result =
        conn
        |> put_req_header("x-atlassian-webhook-secret", hook.secret)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/jira/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["ignored"]
      [] = Console.Repo.all(Console.Schema.Issue)
    end

    test "it can handle a valid Jira issue webhook and creates the issue", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :jira)
      insert(:workbench_webhook, issue_webhook: hook, matches: %{substring: "Fix"})
      jira_payload = %{
        "issue" => %{
          "key" => "PROJ-456",
          "self" => "https://mycompany.atlassian.net/rest/api/2/issue/10001",
          "fields" => %{
            "summary" => "Fix authentication issue",
            "description" => "Users are getting 401 errors",
            "status" => %{"name" => "In Progress"}
          }
        }
      }
      payload = Jason.encode!(jira_payload)

      result =
        conn
        |> put_req_header("x-atlassian-webhook-secret", hook.secret)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/jira/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["message"] == "persisted issue"
      refute result["ignored"]

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.provider == :jira
      assert issue.external_id == "PROJ-456"
      assert issue.title == "Fix authentication issue"
      assert issue.url == "https://mycompany.atlassian.net/browse/PROJ-456"
      assert issue.body == "Users are getting 401 errors"
      assert issue.status == :in_progress
    end

    test "it can handle Jira Cloud ADF description format", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :jira)
      insert(:workbench_webhook, issue_webhook: hook, matches: %{substring: "Issue"})
      jira_payload = %{
        "issue" => %{
          "key" => "PROJ-ADF",
          "self" => "https://mycompany.atlassian.net/rest/api/3/issue/10004",
          "fields" => %{
            "summary" => "Issue with ADF description",
            "description" => %{
              "type" => "doc",
              "version" => 1,
              "content" => [
                %{
                  "type" => "paragraph",
                  "content" => [
                    %{"type" => "text", "text" => "This is the first paragraph."}
                  ]
                },
                %{
                  "type" => "paragraph",
                  "content" => [
                    %{"type" => "text", "text" => "Second paragraph with "},
                    %{"type" => "text", "text" => "bold text", "marks" => [%{"type" => "strong"}]},
                    %{"type" => "text", "text" => "."}
                  ]
                }
              ]
            },
            "status" => %{"name" => "Open"}
          }
        }
      }
      payload = Jason.encode!(jira_payload)

      result =
        conn
        |> put_req_header("x-atlassian-webhook-secret", hook.secret)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/jira/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["message"] == "persisted issue"

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.body == "This is the first paragraph.\nSecond paragraph with bold text."
    end

    test "it can associate issue with flow when body contains Plural Flow", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :jira)
      flow = insert(:flow, name: "jira-flow")
      jira_payload = %{
        "issue" => %{
          "key" => "PROJ-789",
          "self" => "https://mycompany.atlassian.net/rest/api/2/issue/10002",
          "fields" => %{
            "summary" => "Task with flow",
            "description" => "Some work\nPlural Flow: jira-flow",
            "status" => %{"name" => "Done"}
          }
        }
      }
      payload = Jason.encode!(jira_payload)

      conn
      |> put_req_header("x-atlassian-webhook-secret", hook.secret)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/jira/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.flow_id == flow.id
      assert issue.status == :completed
    end

    test "it upserts issue when external_id already exists", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :jira)
      external_id = "PROJ-UPSERT"
      insert(:issue, external_id: external_id, provider: :jira, title: "Old title", url: "https://mycompany.atlassian.net/browse/PROJ-UPSERT", body: "Old body", status: :open)
      jira_payload = %{
        "issue" => %{
          "key" => external_id,
          "self" => "https://mycompany.atlassian.net/rest/api/2/issue/10003",
          "fields" => %{
            "summary" => "Updated Jira title",
            "description" => "Updated Jira body",
            "status" => %{"name" => "Resolved"}
          }
        }
      }
      payload = Jason.encode!(jira_payload)

      conn
      |> put_req_header("x-atlassian-webhook-secret", hook.secret)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/jira/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == external_id
      assert issue.title == "Updated Jira title"
      assert issue.body == "Updated Jira body"
      assert issue.status == :completed
    end
  end

  describe "#issue/2 (Asana)" do
    test "it answers the handshake by echoing x-hook-secret and records it", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :asana)

      conn =
        conn
        |> put_req_header("x-hook-secret", "asana-handshake-secret")
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/asana/#{hook.external_id}", "{}")

      assert response(conn, 200)
      assert get_resp_header(conn, "x-hook-secret") == ["asana-handshake-secret"]
      assert Console.Deployments.Integrations.get_issue_webhook!(hook.id).handshake_secret == "asana-handshake-secret"
    end

    test "it rejects a second handshake without overwriting the recorded secret", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :asana, handshake_secret: "original")

      conn
      |> put_req_header("x-hook-secret", "attacker")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/asana/#{hook.external_id}", "{}")
      |> response(403)

      assert Console.Deployments.Integrations.get_issue_webhook!(hook.id).handshake_secret == "original"
    end

    test "it does not treat x-hook-secret as a handshake for other providers", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :linear)

      conn =
        conn
        |> put_req_header("x-hook-secret", "whatever")
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/linear/#{hook.external_id}", "{}")

      assert response(conn, 403)
      assert get_resp_header(conn, "x-hook-secret") == []
      refute Console.Deployments.Integrations.get_issue_webhook!(hook.id).handshake_secret
    end

    test "it accepts events signed with the recorded handshake secret", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :asana, handshake_secret: "asana-handshake-secret")
      insert(:workbench_webhook, issue_webhook: hook, matches: %{substring: "checkout"})
      payload = Jason.encode!(%{
        "task" => %{
          "gid" => "asana-handshake-task",
          "name" => "checkout is down",
          "notes" => "500s",
          "permalink_url" => "https://app.asana.com/0/project/handshake",
          "completed" => false
        }
      })
      signature = :crypto.mac(:hmac, :sha256, "asana-handshake-secret", payload)
                  |> Base.encode16(case: :lower)

      result =
        conn
        |> put_req_header("x-hook-signature", signature)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/asana/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["message"] == "persisted issue"
    end

    test "it acknowledges a heartbeat signed with the handshake secret", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :asana, handshake_secret: "asana-handshake-secret")
      payload = Jason.encode!(%{"events" => []})
      signature = :crypto.mac(:hmac, :sha256, "asana-handshake-secret", payload)
                  |> Base.encode16(case: :lower)

      result =
        conn
        |> put_req_header("x-hook-signature", signature)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/asana/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["ignored"]
    end

    test "it returns 403 when x-hook-signature is missing", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :asana)
      payload = Jason.encode!(%{"events" => [%{"action" => "changed", "resource" => %{"gid" => "123", "resource_type" => "task"}}]})

      conn
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/asana/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it returns 403 when x-hook-signature is invalid", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :asana)
      payload = Jason.encode!(%{"events" => [%{"action" => "changed", "resource" => %{"gid" => "123", "resource_type" => "task"}}]})

      conn
      |> put_req_header("x-hook-signature", "invalid-signature")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/asana/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it will ignore if payload is invalid (empty events)", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :asana)
      payload = Jason.encode!(%{"events" => []})
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      result =
        conn
        |> put_req_header("x-hook-signature", signature)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/asana/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["ignored"]
      [] = Console.Repo.all(Console.Schema.Issue)
    end

    @tag :skip
    test "it can handle native Asana events webhook format", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :asana)
      asana_payload = %{
        "events" => [
          %{
            "action" => "changed",
            "resource" => %{"gid" => "1234567890", "resource_type" => "task"},
            "type" => "task"
          }
        ]
      }
      payload = Jason.encode!(asana_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      result =
        conn
        |> put_req_header("x-hook-signature", signature)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/asana/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["message"] == "persisted issue"
      refute result["ignored"]

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.provider == :asana
      assert issue.external_id == "1234567890"
      assert issue.title == "Asana Task 1234567890"
      assert issue.url == "https://app.asana.com/0/0/1234567890"
      assert issue.body == "{webhook event}"
      assert issue.status == :open
    end

    test "it can handle enriched Asana task webhook with full data", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :asana)
      insert(:workbench_webhook, issue_webhook: hook, matches: %{substring: "API integration"})
      asana_payload = %{
        "task" => %{
          "gid" => "asana-task-123",
          "name" => "Complete API integration",
          "notes" => "Integrate with the new payment API",
          "permalink_url" => "https://app.asana.com/0/project/task",
          "completed" => false
        }
      }
      payload = Jason.encode!(asana_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      result =
        conn
        |> put_req_header("x-hook-signature", signature)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/asana/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["message"] == "persisted issue"
      refute result["ignored"]

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.provider == :asana
      assert issue.external_id == "asana-task-123"
      assert issue.title == "Complete API integration"
      assert issue.url == "https://app.asana.com/0/project/task"
      assert issue.body == "Integrate with the new payment API"
      assert issue.status == :open
    end

    test "it marks issue as completed when task is completed", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :asana)
      insert(:issue, provider: :asana, external_id: "asana-completed-task")
      asana_payload = %{
        "task" => %{
          "gid" => "asana-completed-task",
          "name" => "Finished task",
          "notes" => "All done",
          "permalink_url" => "https://app.asana.com/0/project/task2",
          "completed" => true
        }
      }
      payload = Jason.encode!(asana_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hook-signature", signature)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/asana/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.status == :completed
    end

    test "it marks issue as cancelled for deleted events", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :asana)
      insert(:issue, provider: :asana, external_id: "deleted-task-123")
      asana_payload = %{
        "events" => [
          %{
            "action" => "deleted",
            "resource" => %{"gid" => "deleted-task-123", "resource_type" => "task"},
            "type" => "task"
          }
        ]
      }
      payload = Jason.encode!(asana_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hook-signature", signature)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/asana/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.status == :cancelled
    end

    test "it can associate issue with flow when notes contains Plural Flow", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :asana)
      flow = insert(:flow, name: "asana-flow")
      asana_payload = %{
        "task" => %{
          "gid" => "asana-flow-task",
          "name" => "Task with flow",
          "notes" => "Work item\nPlural Flow: asana-flow",
          "permalink_url" => "https://app.asana.com/0/project/task3",
          "completed" => false
        }
      }
      payload = Jason.encode!(asana_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hook-signature", signature)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/asana/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.flow_id == flow.id
    end

    test "it upserts issue when external_id already exists", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :asana)
      external_id = "asana-upsert-me"
      insert(:issue, external_id: external_id, provider: :asana, title: "Old Asana title", url: "https://app.asana.com/old", body: "Old notes", status: :open)
      asana_payload = %{
        "task" => %{
          "gid" => external_id,
          "name" => "Updated Asana title",
          "notes" => "Updated notes",
          "permalink_url" => "https://app.asana.com/0/project/updated",
          "completed" => true
        }
      }
      payload = Jason.encode!(asana_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hook-signature", signature)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/asana/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == external_id
      assert issue.title == "Updated Asana title"
      assert issue.body == "Updated notes"
      assert issue.status == :completed
    end
  end

  describe "#issue/2 (GitHub)" do
    test "it returns 403 when x-hub-signature-256 is missing", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :github)
      payload = Jason.encode!(%{"issue" => %{"id" => 123, "title" => "Bug", "body" => "Desc", "html_url" => "https://github.com/org/repo/issues/1", "state" => "open"}})

      conn
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/github/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it returns 403 when x-hub-signature-256 is invalid", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :github)
      payload = Jason.encode!(%{"issue" => %{"id" => 123, "title" => "Bug", "body" => "Desc", "html_url" => "https://github.com/org/repo/issues/1", "state" => "open"}})

      conn
      |> put_req_header("x-hub-signature-256", "sha256=invalid-signature")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/github/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it will ignore if payload is invalid (missing issue)", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :github)
      payload = Jason.encode!(%{"action" => "opened"})
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      result =
        conn
        |> put_req_header("x-hub-signature-256", "sha256=#{signature}")
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/github/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["ignored"]
      [] = Console.Repo.all(Console.Schema.Issue)
    end

    test "it can handle a valid GitHub issue webhook and creates the issue", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :github)
      wh = insert(:workbench_webhook, issue_webhook: hook, matches: %{substring: "Application crashes on startup"})
      github_payload = %{
        "action" => "opened",
        "issue" => %{
          "id" => 12345678,
          "title" => "Bug: Application crashes on startup",
          "body" => "Steps to reproduce: 1. Start app 2. See crash",
          "html_url" => "https://github.com/myorg/myrepo/issues/42",
          "state" => "open"
        }
      }
      payload = Jason.encode!(github_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      result =
        conn
        |> put_req_header("x-hub-signature-256", "sha256=#{signature}")
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/github/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["message"] == "persisted issue"
      refute result["ignored"]

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.provider == :github
      assert issue.workbench_id == wh.workbench.id
      assert issue.external_id == "myorg/myrepo:issue:12345678"
      assert issue.title == "Bug: Application crashes on startup"
      assert issue.url == "https://github.com/myorg/myrepo/issues/42"
      assert issue.body == "Steps to reproduce: 1. Start app 2. See crash"
      assert issue.status == :open
    end

    test "it marks issue as completed when closed with completed reason", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :github)
      insert(:issue, provider: :github, external_id: "myorg/myrepo:issue:12345679")
      github_payload = %{
        "action" => "closed",
        "issue" => %{
          "id" => 12345679,
          "title" => "Closed issue",
          "body" => "Fixed now",
          "html_url" => "https://github.com/myorg/myrepo/issues/43",
          "state" => "closed",
          "state_reason" => "completed"
        }
      }
      payload = Jason.encode!(github_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature-256", "sha256=#{signature}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/github/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.status == :completed
    end

    test "it marks issue as cancelled when closed with not_planned reason", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :github)
      insert(:issue, provider: :github, external_id: "myorg/myrepo:issue:12345680")
      github_payload = %{
        "action" => "closed",
        "issue" => %{
          "id" => 12345680,
          "title" => "Won't fix issue",
          "body" => "Not going to fix this",
          "html_url" => "https://github.com/myorg/myrepo/issues/44",
          "state" => "closed",
          "state_reason" => "not_planned"
        }
      }
      payload = Jason.encode!(github_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature-256", "sha256=#{signature}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/github/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.status == :cancelled
    end

    test "it can associate issue with flow when body contains Plural Flow", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :github)
      flow = insert(:flow, name: "github-flow")
      github_payload = %{
        "action" => "opened",
        "issue" => %{
          "id" => 12345681,
          "title" => "Issue with flow",
          "body" => "Some work\nPlural Flow: github-flow",
          "html_url" => "https://github.com/myorg/myrepo/issues/45",
          "state" => "open"
        }
      }
      payload = Jason.encode!(github_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature-256", "sha256=#{signature}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/github/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.flow_id == flow.id
    end

    test "it upserts issue when external_id already exists", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :github)
      external_id = "myorg/myrepo:issue:99999999"
      insert(:issue, external_id: external_id, provider: :github, title: "Old GitHub title", url: "https://github.com/old/issue", body: "Old body", status: :open)
      github_payload = %{
        "action" => "edited",
        "issue" => %{
          "id" => 99999999,
          "title" => "Updated GitHub title",
          "body" => "Updated GitHub body",
          "html_url" => "https://github.com/myorg/myrepo/issues/99",
          "state" => "closed",
          "state_reason" => "completed"
        }
      }
      payload = Jason.encode!(github_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature-256", "sha256=#{signature}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/github/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == external_id
      assert issue.title == "Updated GitHub title"
      assert issue.body == "Updated GitHub body"
      assert issue.status == :completed
    end

    test "it handles GitHub pull request payloads", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :github)
      insert(:workbench_webhook,
        issue_webhook: hook,
        matches: %{substring: "Add retries for flaky tests\nThis adds retry handling for CI flakes."}
      )

      github_payload = %{
        "action" => "opened",
        "pull_request" => %{
          "id" => 22334455,
          "title" => "Add retries for flaky tests",
          "body" => "This adds retry handling for CI flakes.",
          "html_url" => "https://github.com/myorg/myrepo/pull/101",
          "state" => "open"
        }
      }

      payload = Jason.encode!(github_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature-256", "sha256=#{signature}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/github/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == "myorg/myrepo:pull_request:22334455"
      assert issue.title == "Add retries for flaky tests"
      assert issue.body == "This adds retry handling for CI flakes."
      assert issue.url == "https://github.com/myorg/myrepo/pull/101"
      assert issue.status == :open
    end

    test "it marks all records for a merged GitHub pull request as completed", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :github)
      workbench_webhook = insert(:workbench_webhook,
        issue_webhook: hook,
        matches: %{substring: "Only match the original review comment"}
      )
      comment_url = "https://github.com/myorg/myrepo/issues/202"
      pull_request_url = "https://github.com/myorg/myrepo/pull/202"
      insert(:issue,
        provider: :github,
        external_id: "myorg/myrepo:comment:99887766",
        url: comment_url,
        status: :open,
        workbench: workbench_webhook.workbench,
        workbench_webhook: workbench_webhook
      )

      github_payload = %{
        "action" => "closed",
        "pull_request" => %{
          "id" => 55667788,
          "title" => "Refactor deployment worker",
          "body" => "Moves side effects behind a service boundary.",
          "html_url" => pull_request_url,
          "state" => "closed",
          "merged" => true
        }
      }

      payload = Jason.encode!(github_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature-256", "sha256=#{signature}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/github/#{hook.external_id}", payload)
      |> response(200)

      issues = Console.Repo.all(Console.Schema.Issue)
      assert length(issues) == 2
      assert Enum.all?(issues, & &1.status == :completed)
      assert Enum.any?(issues, & &1.external_id == "myorg/myrepo:pull_request:55667788")
      assert Enum.any?(issues, & &1.url == comment_url)
      assert Enum.any?(issues, & &1.url == pull_request_url)
    end

    test "it marks a closed unmerged GitHub pull request as cancelled", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :github)
      insert(:workbench_webhook,
        issue_webhook: hook,
        matches: %{substring: "Drop obsolete deployment path"}
      )

      github_payload = %{
        "action" => "closed",
        "pull_request" => %{
          "id" => 66778899,
          "title" => "Drop obsolete deployment path",
          "body" => "Superseded by another approach.",
          "html_url" => "https://github.com/myorg/myrepo/pull/203",
          "state" => "closed",
          "merged" => false
        }
      }

      payload = Jason.encode!(github_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature-256", "sha256=#{signature}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/github/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.status == :cancelled
    end

    test "it handles GitHub pull request review comment payloads", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :github)
      insert(:workbench_webhook,
        issue_webhook: hook,
        matches: %{substring: "Comment on PR: Refactor deployment worker (#99887766)\nCan we add a test for the rollback path?"}
      )

      github_payload = %{
        "action" => "created",
        "pull_request" => %{
          "id" => 55667788,
          "title" => "Refactor deployment worker",
          "body" => "Moves side effects behind a service boundary.",
          "html_url" => "https://github.com/myorg/myrepo/pull/202",
          "state" => "open"
        },
        "comment" => %{
          "id" => 99887766,
          "body" => "Can we add a test for the rollback path?"
        }
      }

      payload = Jason.encode!(github_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature-256", "sha256=#{signature}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/github/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == "myorg/myrepo:comment:99887766"
      assert issue.title == "Comment on PR: Refactor deployment worker (#99887766)"
      assert issue.body == "Can we add a test for the rollback path?"
      assert issue.url == "https://github.com/myorg/myrepo/pull/202"
      assert issue.status == :open
    end
  end

  describe "#issue/2 (GitLab)" do
    test "it returns 403 when x-gitlab-token is missing", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :gitlab)
      payload = Jason.encode!(%{"object_kind" => "issue", "object_attributes" => %{"iid" => 1, "title" => "Bug", "description" => "Desc", "url" => "https://gitlab.com/group/project/-/issues/1", "state" => "opened"}})

      conn
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/gitlab/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it returns 403 when x-gitlab-token is invalid", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :gitlab)
      payload = Jason.encode!(%{"object_kind" => "issue", "object_attributes" => %{"iid" => 1, "title" => "Bug", "description" => "Desc", "url" => "https://gitlab.com/group/project/-/issues/1", "state" => "opened"}})

      conn
      |> put_req_header("x-gitlab-token", "invalid-token")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/gitlab/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it will ignore if a merge request payload is missing required fields", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :gitlab)
      payload = Jason.encode!(%{"object_kind" => "merge_request", "object_attributes" => %{}})

      result =
        conn
        |> put_req_header("x-gitlab-token", hook.secret)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/gitlab/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["ignored"]
      [] = Console.Repo.all(Console.Schema.Issue)
    end

    test "it will ignore if payload is invalid (missing object_attributes)", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :gitlab)
      payload = Jason.encode!(%{"object_kind" => "issue"})

      result =
        conn
        |> put_req_header("x-gitlab-token", hook.secret)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/gitlab/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["ignored"]
      [] = Console.Repo.all(Console.Schema.Issue)
    end

    test "it can handle a valid GitLab issue webhook and creates the issue", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :gitlab)
      wh = insert(:workbench_webhook,
        issue_webhook: hook,
        matches: %{substring: "Fix CI pipeline failure\nThe pipeline fails on the test stage"}
      )
      gitlab_payload = %{
        "object_kind" => "issue",
        "object_attributes" => %{
          "iid" => 42,
          "title" => "Fix CI pipeline failure",
          "description" => "The pipeline fails on the test stage",
          "url" => "https://gitlab.com/mygroup/myproject/-/issues/42",
          "state" => "opened"
        }
      }
      payload = Jason.encode!(gitlab_payload)

      result =
        conn
        |> put_req_header("x-gitlab-token", hook.secret)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/gitlab/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["message"] == "persisted issue"
      refute result["ignored"]

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.provider == :gitlab
      assert issue.external_id == "mygroup/myproject:issue:42"
      assert issue.title == "Fix CI pipeline failure"
      assert issue.url == "https://gitlab.com/mygroup/myproject/-/issues/42"
      assert issue.body == "The pipeline fails on the test stage"
      assert issue.status == :open
      assert issue.workbench_webhook_id == wh.id
    end

    test "it matches GitLab work item URLs delivered as issue events", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :gitlab)
      wh = insert(:workbench_webhook,
        issue_webhook: hook,
        matches: %{substring: "plural fix this"}
      )
      gitlab_payload = %{
        "changes" => %{
          "description" => %{"current" => "plural fix this", "previous" => nil},
          "iid" => %{"current" => 5, "previous" => nil},
          "title" => %{"current" => "double the size of the grafana database", "previous" => nil}
        },
        "event_type" => "issue",
        "labels" => [],
        "object_attributes" => %{
          "action" => "open",
          "description" => "plural fix this",
          "id" => 192678093,
          "iid" => 5,
          "state" => "opened",
          "title" => "double the size of the grafana database",
          "type" => "Issue",
          "url" => "https://gitlab.com/pluralsh/infra/docs/-/work_items/5"
        },
        "object_kind" => "issue",
        "project" => %{
          "path_with_namespace" => "pluralsh/infra/docs"
        }
      }
      payload = Jason.encode!(gitlab_payload)

      result =
        conn
        |> put_req_header("x-gitlab-token", hook.secret)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/gitlab/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["message"] == "persisted issue"
      refute result["ignored"]

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == "pluralsh/infra/docs:issue:5"
      assert issue.title == "double the size of the grafana database"
      assert issue.body == "plural fix this"
      assert issue.url == "https://gitlab.com/pluralsh/infra/docs/-/work_items/5"
      assert issue.workbench_webhook_id == wh.id
    end

    test "it extracts current values from GitLab issue change objects", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :gitlab)
      wh = insert(:workbench_webhook,
        issue_webhook: hook,
        matches: %{substring: "plural fix this"}
      )
      gitlab_payload = %{
        "changes" => %{
          "description" => %{"current" => "plural fix this", "previous" => nil},
          "iid" => %{"current" => 5, "previous" => nil},
          "title" => %{"current" => "double the size of the grafana database", "previous" => nil}
        },
        "event_type" => "issue",
        "object_attributes" => %{
          "action" => "open",
          "description" => %{"current" => "plural fix this", "previous" => nil},
          "iid" => %{"current" => 5, "previous" => nil},
          "state" => "opened",
          "title" => %{"current" => "double the size of the grafana database", "previous" => nil},
          "type" => "Issue",
          "url" => "https://gitlab.com/pluralsh/infra/docs/-/work_items/5"
        },
        "object_kind" => "issue",
        "project" => %{
          "path_with_namespace" => "pluralsh/infra/docs"
        }
      }
      payload = Jason.encode!(gitlab_payload)

      conn
      |> put_req_header("x-gitlab-token", hook.secret)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/gitlab/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == "pluralsh/infra/docs:issue:5"
      assert issue.title == "double the size of the grafana database"
      assert issue.body == "plural fix this"
      assert issue.workbench_webhook_id == wh.id
    end

    test "it can handle a valid GitLab work item webhook and creates the issue", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :gitlab)
      wh = insert(:workbench_webhook,
        issue_webhook: hook,
        matches: %{substring: "plural fix this"}
      )
      gitlab_payload = %{
        "object_kind" => "work_item",
        "event_type" => "work_item",
        "project" => %{
          "path_with_namespace" => "mygroup/myproject"
        },
        "object_attributes" => %{
          "id" => 301,
          "iid" => 101,
          "title" => "Provision demo database",
          "description" => "plural fix this by wiring the database bootstrap",
          "type" => "Task",
          "url" => "https://gitlab.com/mygroup/myproject/-/work_items/101",
          "state" => "opened",
          "action" => "open"
        }
      }
      payload = Jason.encode!(gitlab_payload)

      result =
        conn
        |> put_req_header("x-gitlab-token", hook.secret)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/gitlab/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["message"] == "persisted issue"
      refute result["ignored"]

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.provider == :gitlab
      assert issue.external_id == "mygroup/myproject:work_item:101"
      assert issue.title == "Provision demo database"
      assert issue.url == "https://gitlab.com/mygroup/myproject/-/work_items/101"
      assert issue.body == "plural fix this by wiring the database bootstrap"
      assert issue.status == :open
      assert issue.payload == gitlab_payload
      assert issue.workbench_webhook_id == wh.id
    end

    test "it matches workbench webhook using title and body format", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :gitlab)
      wh = insert(:workbench_webhook,
        issue_webhook: hook,
        matches: %{substring: "Improve release process\nRelease pipeline fails when tag is missing."}
      )

      gitlab_payload = %{
        "object_kind" => "issue",
        "object_attributes" => %{
          "iid" => 460,
          "title" => "Improve release process",
          "description" => "Release pipeline fails when tag is missing.",
          "url" => "https://gitlab.com/mygroup/myproject/-/issues/460",
          "state" => "opened"
        }
      }

      payload = Jason.encode!(gitlab_payload)

      conn
      |> put_req_header("x-gitlab-token", hook.secret)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/gitlab/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == "mygroup/myproject:issue:460"
      assert issue.workbench_webhook_id == wh.id
    end

    test "it marks issue as completed when state is closed", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :gitlab)
      insert(:issue, provider: :gitlab, external_id: "mygroup/myproject:issue:43")
      gitlab_payload = %{
        "object_kind" => "issue",
        "object_attributes" => %{
          "iid" => 43,
          "title" => "Closed issue",
          "description" => "This was fixed",
          "url" => "https://gitlab.com/mygroup/myproject/-/issues/43",
          "state" => "closed"
        }
      }
      payload = Jason.encode!(gitlab_payload)

      conn
      |> put_req_header("x-gitlab-token", hook.secret)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/gitlab/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.status == :completed
    end

    test "it handles reopened issues", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :gitlab)
      insert(:issue, provider: :gitlab, external_id: "mygroup/myproject:issue:44")
      gitlab_payload = %{
        "object_kind" => "issue",
        "object_attributes" => %{
          "iid" => 44,
          "title" => "Reopened issue",
          "description" => "Still needs work",
          "url" => "https://gitlab.com/mygroup/myproject/-/issues/44",
          "state" => "reopened"
        }
      }
      payload = Jason.encode!(gitlab_payload)

      conn
      |> put_req_header("x-gitlab-token", hook.secret)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/gitlab/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.status == :open
    end

    test "it can associate issue with flow when description contains Plural Flow", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :gitlab)
      flow = insert(:flow, name: "gitlab-flow")
      gitlab_payload = %{
        "object_kind" => "issue",
        "object_attributes" => %{
          "iid" => 45,
          "title" => "Issue with flow",
          "description" => "Some work\nPlural Flow: gitlab-flow",
          "url" => "https://gitlab.com/mygroup/myproject/-/issues/45",
          "state" => "opened"
        }
      }
      payload = Jason.encode!(gitlab_payload)

      conn
      |> put_req_header("x-gitlab-token", hook.secret)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/gitlab/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.flow_id == flow.id
    end

    test "it upserts issue when external_id already exists", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :gitlab)
      external_id = "mygroup/myproject:issue:999"
      insert(:issue, external_id: external_id, provider: :gitlab, title: "Old GitLab title", url: "https://gitlab.com/old/issue", body: "Old body", status: :open)
      gitlab_payload = %{
        "object_kind" => "issue",
        "object_attributes" => %{
          "iid" => 999,
          "title" => "Updated GitLab title",
          "description" => "Updated GitLab body",
          "url" => "https://gitlab.com/mygroup/myproject/-/issues/999",
          "state" => "closed"
        }
      }
      payload = Jason.encode!(gitlab_payload)

      conn
      |> put_req_header("x-gitlab-token", hook.secret)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/gitlab/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == external_id
      assert issue.title == "Updated GitLab title"
      assert issue.body == "Updated GitLab body"
      assert issue.status == :completed
    end

    test "it handles GitLab merge request note payloads", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :gitlab)
      wh = insert(:workbench_webhook,
        issue_webhook: hook,
        matches: %{substring: "Can we add a test for the rollback path?"}
      )

      gitlab_payload = %{
        "object_kind" => "note",
        "object_attributes" => %{
          "id" => 99887766,
          "note" => "Can we add a test for the rollback path?",
          "noteable_type" => "MergeRequest",
          "url" => "https://gitlab.com/mygroup/myproject/-/merge_requests/202#note_99887766"
        },
        "merge_request" => %{
          "iid" => 202,
          "title" => "Refactor deployment worker",
          "description" => "Moves side effects behind a service boundary.",
          "url" => "https://gitlab.com/mygroup/myproject/-/merge_requests/202",
          "state" => "opened"
        }
      }

      payload = Jason.encode!(gitlab_payload)

      conn
      |> put_req_header("x-gitlab-token", hook.secret)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/gitlab/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == "mygroup/myproject:comment:99887766"
      assert issue.title == "Comment on MR: Refactor deployment worker (#99887766)"
      assert issue.body == "Can we add a test for the rollback path?"
      assert issue.url == "https://gitlab.com/mygroup/myproject/-/merge_requests/202#note_99887766"
      assert issue.status == :open
      assert issue.workbench_webhook_id == wh.id
    end
  end

  describe "#issue/2 (Bitbucket)" do
    test "it returns 403 when x-hub-signature is missing", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :bitbucket)
      payload = Jason.encode!(%{"issue" => %{"id" => 1, "title" => "Bug"}})

      conn
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/bitbucket/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it returns 403 when x-hub-signature is invalid", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :bitbucket)
      payload = Jason.encode!(%{"issue" => %{"id" => 1, "title" => "Bug"}})

      conn
      |> put_req_header("x-hub-signature", "sha256=invalid-signature")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/bitbucket/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it will ignore if payload is invalid (missing issue and pullrequest)", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :bitbucket)
      payload = Jason.encode!(%{"actor" => %{"display_name" => "test"}})
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      result =
        conn
        |> put_req_header("x-hub-signature", "sha256=#{signature}")
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/bitbucket/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["ignored"]
      [] = Console.Repo.all(Console.Schema.Issue)
    end

    test "it can handle a valid Bitbucket issue webhook and creates the issue", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :bitbucket)
      wh = insert(:workbench_webhook, issue_webhook: hook, matches: %{substring: "Fix deployment failure\nSteps to reproduce deployment failure"})
      bitbucket_payload = %{
        "issue" => %{
          "id" => 42,
          "title" => "Fix deployment failure",
          "content" => %{"raw" => "Steps to reproduce deployment failure"},
          "links" => %{"html" => %{"href" => "https://bitbucket.org/myorg/myrepo/issues/42"}},
          "state" => "open"
        },
        "repository" => %{"full_name" => "myorg/myrepo"}
      }
      payload = Jason.encode!(bitbucket_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      result =
        conn
        |> put_req_header("x-hub-signature", "sha256=#{signature}")
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/bitbucket/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["message"] == "persisted issue"
      refute result["ignored"]

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.provider == :bitbucket
      assert issue.external_id == "myorg/myrepo:issue:42"
      assert issue.title == "Fix deployment failure"
      assert issue.url == "https://bitbucket.org/myorg/myrepo/issues/42"
      assert issue.body == "Steps to reproduce deployment failure"
      assert issue.status == :open
      assert issue.workbench_webhook_id == wh.id
    end

    test "it maps resolved issue state to completed", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :bitbucket)
      insert(:issue, provider: :bitbucket, external_id: "myorg/myrepo:issue:43")
      bitbucket_payload = %{
        "issue" => %{
          "id" => 43,
          "title" => "Closed issue",
          "content" => %{"raw" => "Done"},
          "links" => %{"html" => %{"href" => "https://bitbucket.org/myorg/myrepo/issues/43"}},
          "state" => "resolved"
        },
        "repository" => %{"full_name" => "myorg/myrepo"}
      }
      payload = Jason.encode!(bitbucket_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature", "sha256=#{signature}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/bitbucket/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.status == :completed
    end

    test "it handles Bitbucket pull request payloads", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :bitbucket)
      insert(:workbench_webhook,
        issue_webhook: hook,
        matches: %{substring: "Refactor release pipeline\nSimplifies promotion orchestration."}
      )
      bitbucket_payload = %{
        "pullrequest" => %{
          "id" => 77,
          "title" => "Refactor release pipeline",
          "description" => "Simplifies promotion orchestration.",
          "state" => "OPEN",
          "links" => %{"html" => %{"href" => "https://bitbucket.org/myorg/myrepo/pull-requests/77"}}
        },
        "repository" => %{"full_name" => "myorg/myrepo"}
      }

      payload = Jason.encode!(bitbucket_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature", "sha256=#{signature}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/bitbucket/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == "myorg/myrepo:pull_request:77"
      assert issue.title == "Refactor release pipeline"
      assert issue.body == "Simplifies promotion orchestration."
      assert issue.url == "https://bitbucket.org/myorg/myrepo/pull-requests/77"
      assert issue.status == :open
    end

    test "it handles Bitbucket pull request comment payloads", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :bitbucket)
      insert(:workbench_webhook,
        issue_webhook: hook,
        matches: %{substring: "Comment on PR: Refactor release pipeline (#551)\nPlease add test coverage for rollback handling."}
      )
      bitbucket_payload = %{
        "comment" => %{
          "id" => 551,
          "content" => %{"raw" => "Please add test coverage for rollback handling."},
          "links" => %{"html" => %{"href" => "https://bitbucket.org/myorg/myrepo/pull-requests/77#comment-551"}}
        },
        "pullrequest" => %{
          "id" => 77,
          "title" => "Refactor release pipeline",
          "description" => "Simplifies promotion orchestration.",
          "state" => "OPEN",
          "links" => %{"html" => %{"href" => "https://bitbucket.org/myorg/myrepo/pull-requests/77"}}
        },
        "repository" => %{"full_name" => "myorg/myrepo"}
      }

      payload = Jason.encode!(bitbucket_payload)
      signature = :crypto.mac(:hmac, :sha256, hook.secret, payload)
                  |> Base.encode16(case: :lower)

      conn
      |> put_req_header("x-hub-signature", "sha256=#{signature}")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/bitbucket/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == "myorg/myrepo:comment:551"
      assert issue.title == "Comment on PR: Refactor release pipeline (#551)"
      assert issue.body == "Please add test coverage for rollback handling."
      assert issue.url == "https://bitbucket.org/myorg/myrepo/pull-requests/77#comment-551"
      assert issue.status == :open
    end
  end

  describe "#issue/2 (Bitbucket Data Center)" do
    test "it returns 403 without basic auth", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :bitbucket_datacenter)
      payload = Jason.encode!(%{"pullRequest" => %{"id" => 1, "title" => "PR"}})

      conn
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/bitbucket_datacenter/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it returns 403 with invalid basic auth password", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :bitbucket_datacenter)
      payload = Jason.encode!(%{"pullRequest" => %{"id" => 1, "title" => "PR"}})

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", "wrong-secret"))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/bitbucket_datacenter/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it will ignore if payload is invalid (missing pullRequest)", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :bitbucket_datacenter)
      payload = Jason.encode!(%{"actor" => %{"name" => "admin"}})

      result =
        conn
        |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/bitbucket_datacenter/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["ignored"]
      [] = Console.Repo.all(Console.Schema.Issue)
    end

    test "it can handle a valid Bitbucket Data Center pull request webhook", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :bitbucket_datacenter)
      wh = insert(:workbench_webhook, issue_webhook: hook, matches: %{substring: "Refactor release pipeline\nSimplifies promotion orchestration."})

      payload = Jason.encode!(%{
        "eventKey" => "pr:opened",
        "pullRequest" => %{
          "id" => 77,
          "title" => "Refactor release pipeline",
          "description" => "Simplifies promotion orchestration.",
          "state" => "OPEN",
          "toRef" => %{"repository" => %{"slug" => "repo", "project" => %{"key" => "PROJ"}}},
          "links" => %{"self" => [%{"href" => "https://bbdc.example.com/projects/PROJ/repos/repo/pull-requests/77"}]}
        }
      })

      result =
        conn
        |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/bitbucket_datacenter/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["message"] == "persisted issue"
      refute result["ignored"]

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.provider == :bitbucket_datacenter
      assert issue.external_id == "PROJ/repo:pull_request:77"
      assert issue.title == "Refactor release pipeline"
      assert issue.body == "Simplifies promotion orchestration."
      assert issue.url == "https://bbdc.example.com/projects/PROJ/repos/repo/pull-requests/77"
      assert issue.status == :open
      assert issue.workbench_webhook_id == wh.id
    end

    test "it handles Bitbucket Data Center PR comment payloads", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :bitbucket_datacenter)
      insert(:workbench_webhook,
        issue_webhook: hook,
        matches: %{substring: "Comment on PR: Refactor release pipeline (#551)\nPlease add test coverage for rollback handling."}
      )

      payload = Jason.encode!(%{
        "eventKey" => "pr:comment:added",
        "pullRequest" => %{
          "id" => 77,
          "title" => "Refactor release pipeline",
          "description" => "Simplifies promotion orchestration.",
          "state" => "OPEN",
          "toRef" => %{"repository" => %{"slug" => "repo", "project" => %{"key" => "PROJ"}}},
          "links" => %{"self" => [%{"href" => "https://bbdc.example.com/projects/PROJ/repos/repo/pull-requests/77"}]}
        },
        "comment" => %{
          "id" => 551,
          "text" => "Please add test coverage for rollback handling."
        }
      })

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/bitbucket_datacenter/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == "PROJ/repo:comment:551"
      assert issue.title == "Comment on PR: Refactor release pipeline (#551)"
      assert issue.body == "Please add test coverage for rollback handling."
      assert issue.url == "https://bbdc.example.com/projects/PROJ/repos/repo/pull-requests/77#comment-551"
      assert issue.status == :open
    end

    test "it maps merged and declined states", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :bitbucket_datacenter)
      insert(:issue, provider: :bitbucket_datacenter, external_id: "PROJ/repo:pull_request:77")

      merged = Jason.encode!(%{
        "eventKey" => "pr:merged",
        "pullRequest" => %{
          "id" => 77,
          "title" => "Merged PR",
          "description" => "done",
          "state" => "MERGED",
          "toRef" => %{"repository" => %{"slug" => "repo", "project" => %{"key" => "PROJ"}}},
          "links" => %{"self" => [%{"href" => "https://bbdc.example.com/projects/PROJ/repos/repo/pull-requests/77"}]}
        }
      })

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/bitbucket_datacenter/#{hook.external_id}", merged)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.status == :completed

      declined = Jason.encode!(%{
        "eventKey" => "pr:declined",
        "pullRequest" => %{
          "id" => 77,
          "title" => "Declined PR",
          "description" => "no",
          "state" => "DECLINED",
          "toRef" => %{"repository" => %{"slug" => "repo", "project" => %{"key" => "PROJ"}}},
          "links" => %{"self" => [%{"href" => "https://bbdc.example.com/projects/PROJ/repos/repo/pull-requests/77"}]}
        }
      })

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/bitbucket_datacenter/#{hook.external_id}", declined)
      |> response(200)

      [updated] = Console.Repo.all(Console.Schema.Issue)
      assert updated.status == :cancelled
    end
  end

  describe "#issue/2 (ServiceNow)" do
    test "it returns 403 without a secret or signature", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :service_now)

      conn
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/service_now/#{hook.external_id}", Jason.encode!(service_now_payload()))
      |> response(403)
    end

    test "it returns 403 when the shared secret is invalid", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :service_now)

      conn
      |> put_req_header("x-plural-webhook-secret", "invalid-secret")
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/service_now/#{hook.external_id}", Jason.encode!(service_now_payload()))
      |> response(403)
    end

    test "an invalid signature is rejected even with a valid shared secret", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :service_now)

      conn
      |> put_req_header("x-plural-signature", "invalid")
      |> put_req_header("x-plural-webhook-secret", hook.secret)
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/service_now/#{hook.external_id}", Jason.encode!(service_now_payload()))
      |> response(403)
    end

    test "it persists an incident authenticated with the shared secret", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :service_now)
      insert(:workbench_webhook, issue_webhook: hook, matches: %{substring: "Checkout"})

      result =
        conn
        |> put_req_header("x-plural-webhook-secret", hook.secret)
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/service_now/#{hook.external_id}", Jason.encode!(service_now_payload()))
        |> json_response(200)

      assert result["message"] == "persisted issue"

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.provider == :service_now
      assert issue.external_id == "#{hook.id}:incident:0123456789abcdef0123456789abcdef"
      assert issue.title == "Checkout is down"
      assert issue.body == "500s from the payments service"
      assert issue.status == :in_progress
      assert issue.url ==
               "https://example.service-now.com/nav_to.do?uri=incident.do%3Fsys_id%3D0123456789abcdef0123456789abcdef"
    end

    for encoding <- [:hex, :base64] do
      test "it accepts a #{encoding} HMAC-SHA256 signature", %{conn: conn} do
        hook = insert(:issue_webhook, provider: :service_now)
        insert(:workbench_webhook, issue_webhook: hook, matches: %{substring: "Checkout"})
        payload = Jason.encode!(service_now_payload(%{"state" => %{"value" => "6", "display_value" => "Resolved"}}))
        mac = :crypto.mac(:hmac, :sha256, hook.secret, payload)
        signature = if unquote(encoding) == :hex, do: Base.encode16(mac, case: :lower), else: Base.encode64(mac)

        result =
          conn
          |> put_req_header("x-plural-signature", signature)
          |> put_req_header("content-type", "application/json")
          |> post("/ext/v1/webhooks/issues/service_now/#{hook.external_id}", payload)
          |> json_response(200)

        refute result["ignored"]
        [issue] = Console.Repo.all(Console.Schema.Issue)
        assert issue.status == :completed
      end
    end

    test "it ignores tables outside the ticket tables", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :service_now)

      result =
        conn
        |> put_req_header("x-plural-webhook-secret", hook.secret)
        |> put_req_header("content-type", "application/json")
        |> post(
          "/ext/v1/webhooks/issues/service_now/#{hook.external_id}",
          Jason.encode!(service_now_payload(%{"table" => "sys_user"}))
        )
        |> json_response(200)

      assert result["ignored"]
      [] = Console.Repo.all(Console.Schema.Issue)
    end
  end

  describe "#issue/2 (Azure DevOps)" do
    test "it returns 403 without basic auth", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :azure_devops)
      payload = Jason.encode!(azure_workitem_payload())

      conn
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/azure_devops/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it returns 403 when basic auth password is invalid", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :azure_devops)
      payload = Jason.encode!(azure_workitem_payload())

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("user", "wrong-secret"))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/azure_devops/#{hook.external_id}", payload)
      |> response(403)
    end

    test "it will ignore if payload is not a work item event", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :azure_devops)
      payload = Jason.encode!(%{"eventType" => "git.push", "resource" => %{}})

      result =
        conn
        |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/azure_devops/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["ignored"]
      [] = Console.Repo.all(Console.Schema.Issue)
    end

    test "it can handle a valid workitem.updated webhook and creates the issue", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :azure_devops)
      insert(:workbench_webhook, issue_webhook: hook, matches: %{substring: "Fix pipeline"})

      ado_payload = azure_workitem_payload()
      payload = Jason.encode!(ado_payload)

      result =
        conn
        |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
        |> put_req_header("content-type", "application/json")
        |> post("/ext/v1/webhooks/issues/azure_devops/#{hook.external_id}", payload)
        |> json_response(200)

      assert result["message"] == "persisted issue"
      refute result["ignored"]

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.provider == :azure_devops
      assert issue.external_id == "00000000-0000-0000-0000-000000000000:workitem:42"
      assert issue.title == "Fix pipeline failure"
      assert issue.url == "https://dev.azure.com/org/project/_workitems/edit/42"

      assert issue.body == "## Description\n\nSteps to reproduce the failure."

      assert issue.status == :in_progress
    end

    test "it maps Closed state to completed", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :azure_devops)
      insert(:issue, provider: :azure_devops, external_id: "00000000-0000-0000-0000-000000000000:workitem:99")

      closed =
        azure_workitem_payload()
        |> put_in(["resource", "id"], 99)
        |> put_in(["resource", "fields", "System.State"], "Closed")

      payload = Jason.encode!(closed)

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/azure_devops/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.status == :completed
    end

    test "it upserts issue when external_id already exists", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :azure_devops)
      workitem_id = 100
      external_id = "00000000-0000-0000-0000-000000000000:workitem:#{workitem_id}"

      insert(:issue,
        external_id: external_id,
        provider: :azure_devops,
        title: "Old",
        url: "https://dev.azure.com/old",
        body: "Old",
        status: :open
      )

      updated =
        azure_workitem_payload()
        |> put_in(["resource", "id"], workitem_id)
        |> put_in(["resource", "fields", "System.Title"], "New title")
        |> put_in(["resource", "fields", "System.Description"], "New body")
        |> put_in(["resource", "fields", "System.State"], "Resolved")

      payload = Jason.encode!(updated)

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/azure_devops/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == external_id
      assert issue.title == "New title"

      assert issue.body == "## Description\n\nNew body"

      assert issue.status == :in_progress
    end

    test "it handles pull request webhooks", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :azure_devops)
      insert(:workbench_webhook, issue_webhook: hook, matches: %{substring: "Refactor release pipeline\nSimplifies promotion orchestration."})

      payload = Jason.encode!(azure_pull_request_payload())

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/azure_devops/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == "00000000-0000-0000-0000-000000000000:pull_request:77"
      assert issue.title == "Refactor release pipeline"
      assert issue.body == "Simplifies promotion orchestration."
      assert issue.status == :open
    end

    test "it handles pull request comment webhooks", %{conn: conn} do
      hook = insert(:issue_webhook, provider: :azure_devops)
      insert(:workbench_webhook, issue_webhook: hook, matches: %{substring: "Comment on PR: Refactor release pipeline (#551)\nPlease add test coverage for rollback handling."})

      payload = Jason.encode!(azure_pull_request_comment_payload())

      conn
      |> put_req_header("authorization", Plug.BasicAuth.encode_basic_auth("plrl", hook.secret))
      |> put_req_header("content-type", "application/json")
      |> post("/ext/v1/webhooks/issues/azure_devops/#{hook.external_id}", payload)
      |> response(200)

      [issue] = Console.Repo.all(Console.Schema.Issue)
      assert issue.external_id == "00000000-0000-0000-0000-000000000000:comment:551"
      assert issue.title == "Comment on PR: Refactor release pipeline (#551)"
      assert issue.body == "Please add test coverage for rollback handling."
      assert issue.status == :open
    end
  end

  defp azure_workitem_payload do
    %{
      "subscriptionId" => "00000000-0000-0000-0000-000000000000",
      "notificationId" => 1,
      "eventType" => "workitem.updated",
      "resourceContainers" => %{
        "project" => %{"id" => "00000000-0000-0000-0000-000000000000"}
      },
      "resource" => %{
        "id" => 42,
        "rev" => 3,
        "url" => "https://dev.azure.com/org/project/_apis/wit/workItems/42",
        "_links" => %{
          "html" => %{"href" => "https://dev.azure.com/org/project/_workitems/edit/42"}
        },
        "fields" => %{
          "System.Title" => "Fix pipeline failure",
          "System.Description" => "Steps to reproduce the failure.",
          "System.State" => "Active",
          "System.WorkItemType" => "Bug"
        }
      }
    }
  end

  defp azure_pull_request_payload do
    %{
      "eventType" => "git.pullrequest.created",
      "resourceContainers" => %{
        "project" => %{"id" => "00000000-0000-0000-0000-000000000000"}
      },
      "resource" => %{
        "pullRequest" => %{
          "pullRequestId" => 77,
          "title" => "Refactor release pipeline",
          "description" => "Simplifies promotion orchestration.",
          "status" => "active",
          "url" => "https://dev.azure.com/org/project/_git/repo/pullrequest/77"
        }
      }
    }
  end

  defp azure_pull_request_comment_payload do
    %{
      "eventType" => "git.pullrequest.commented",
      "resourceContainers" => %{
        "project" => %{"id" => "00000000-0000-0000-0000-000000000000"}
      },
      "resource" => %{
        "comment" => %{
          "id" => 551,
          "content" => "Please add test coverage for rollback handling.",
          "_links" => %{
            "html" => %{"href" => "https://dev.azure.com/org/project/_git/repo/pullrequest/77?discussionId=12"}
          }
        },
        "pullRequest" => %{
          "pullRequestId" => 77,
          "title" => "Refactor release pipeline",
          "description" => "Simplifies promotion orchestration.",
          "status" => "active",
          "url" => "https://dev.azure.com/org/project/_git/repo/pullrequest/77"
        }
      }
    }
  end

  defp service_now_payload(attrs \\ %{}) do
    Map.merge(
      %{
        "table" => "incident",
        "instance_url" => "https://example.service-now.com/",
        "sys_id" => "0123456789abcdef0123456789abcdef",
        "number" => "INC0010001",
        "short_description" => "Checkout is down",
        "description" => "500s from the payments service",
        "state" => "2"
      },
      attrs
    )
  end
end
