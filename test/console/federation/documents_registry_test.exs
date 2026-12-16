defmodule Console.Federation.DocumentsRegistryTest do
  use ExUnit.Case, async: true
  alias Console.Federation.Documents
  alias Console.Federation.Documents.Registry

  @config Registry.load()

  describe "priv/federation/workload_documents.json" do
    test "registers every scoped document the Go client generates" do
      missing = Map.keys(Registry.scoped(@config, Registry.current())) -- Map.keys(@config["documents"])
      assert missing == [], "#{length(missing)} scoped persisted documents aren't registered, run `mix federation.documents`"
    end

    test "keys every document by the Go client's hash of it" do
      for {hash, body} <- @config["documents"], do: assert(Registry.hash(body) == hash, "#{hash} doesn't hash its body")
    end

    test "only registers documents some scope may run" do
      for {hash, body} <- @config["documents"],
        do: assert(Registry.scopes_for(@config, body) != [], "#{hash} isn't covered by any scope")
    end

    test "is canonically encoded, so diffs only show what changed" do
      assert File.read!(Registry.path()) == Registry.encode(@config)
    end
  end

  describe "register/2" do
    test "adds new scoped documents, keeps every existing entry and ignores unscoped ones" do
      config = %{@config | "documents" => %{"sha256:old" => "query Old { agentRun(id: $id) { id } }"}}
      scoped = "query New($id: ID!) { agentRun(id: $id) { id status } }"
      unscoped = "query Clusters { clusters { edges { node { id } } } }"

      registered = Registry.register(config, %{Registry.hash(scoped) => scoped, Registry.hash(unscoped) => unscoped})

      assert Map.keys(registered["documents"]) |> Enum.sort() == Enum.sort(["sha256:old", Registry.hash(scoped)])
    end
  end

  describe "operators built before a document changed" do
    # agent runs on an operator built from 3d1da84 (after federation, before #4819 changed these documents) failed with
    # "token scopes not satisfied" once the console was upgraded
    @pre_4819 %{
      "GetAgentRun" => "sha256:ac1fbe20aefe634d9d6f19bb8eb390591bab29237bcf5f0558f5b249e784e087",
      "GetAgentRunStatus" => "sha256:cccf3e0f71887480884fc524a827781c5808dbfcc91a0bcff55b55ca88b22a27"
    }

    test "can still run their persisted documents, within their scope" do
      for {name, hash} <- @pre_4819 do
        assert Documents.allowed_http?(["agent_run.write"], hash, nil), "#{name} is refused"
        refute Documents.allowed_http?(["stack_run.write"], hash, nil)
        refute Documents.allowed_http?(["cluster.self"], hash, nil)
      end
    end

    test "can still open their agent run subscription, as can current operators" do
      for doc <- [
        "subscription ($id:ID!){agentRunDelta(id: $id){payload{id,status,approvedAt,headBranch,prompts{id,seq}}}}",
        "subscription ($id:ID!){agentRunDelta(id: $id){payload{id,runnerType,status,approvedAt,headBranch,prompts{id,seq}}}}"
      ] do
        assert Documents.allowed_subscription?(["agent_run.write"], doc)
        refute Documents.allowed_subscription?(["stack_run.write"], doc)
      end
    end

    test "resolve to their registered text, whatever text the request carries" do
      for {name, hash} <- @pre_4819 do
        assert Console.GraphQl.PersistedQuery.__absinthe_plug_doc__(:compiled, hash), "#{name} doesn't resolve"
      end
    end

    test "naming an approved document with other text is refused" do
      hash = @pre_4819["GetAgentRun"]
      body = Registry.load()["documents"][hash]
      assert Documents.allowed_http?(["agent_run.write"], hash, body)
      refute Documents.allowed_http?(["agent_run.write"], hash, "query($id: ID!) { agentRun(id: $id) { runtime { cluster { id } } } }")
    end

    test "a document nobody registered is still refused" do
      refute Documents.allowed_http?(["agent_run.write"], "sha256:" <> String.duplicate("0", 64), nil)
      refute Documents.allowed_http?(["agent_run.write"], nil, "query { agentRun(id: \"x\") { id user { email } } }")
    end
  end
end
