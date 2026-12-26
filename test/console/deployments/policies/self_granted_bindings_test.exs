defmodule Console.Deployments.Policies.SelfGrantedBindingsTest do
  @moduledoc """
  Bindings sent with a create or an update never authorize it: a new record's are cleared before the check, and a
  saved record is checked against the bindings it already has
  """
  use Console.DataCase, async: true
  alias Console.Deployments.{Integrations, Observability}

  setup do
    user = insert(:user)
    {:ok, user: user, me: [%{user_id: user.id}]}
  end

  describe "updates and upserts of existing records" do
    test "issue webhooks", %{user: user, me: me} do
      webhook = insert(:issue_webhook)

      {:error, _} = Integrations.update_issue_webhook(%{write_bindings: me}, webhook.id, user)
    end

    test "observability webhooks", %{user: user, me: me} do
      webhook = insert(:observability_webhook)

      {:error, _} = Observability.upsert_webhook(%{name: webhook.name, type: webhook.type, write_bindings: me}, user)
    end

    test "chat connections", %{user: user, me: me} do
      conn = insert(:chat_connection)

      {:error, _} = Integrations.upsert_chat_connection(%{
        name: conn.name,
        type: :slack,
        configuration: %{slack: %{app_token: "mine", bot_token: "mine", bot_id: "mine"}},
        write_bindings: me
      }, user)
    end

    test "a writer can still change a record's bindings, including dropping their own", %{user: user, me: me} do
      webhook = insert(:issue_webhook, write_bindings: me)

      {:ok, updated} = Integrations.update_issue_webhook(%{write_bindings: []}, webhook.id, user)
      assert Console.Repo.preload(updated, :write_bindings, force: true).write_bindings == []
    end
  end
end
