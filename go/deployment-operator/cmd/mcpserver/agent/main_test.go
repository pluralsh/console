package main

import (
	"testing"

	consoleclient "github.com/pluralsh/console/go/client"
	"github.com/pluralsh/console/go/deployment-operator/internal/mcpserver/agent/tool"
)

func TestExcludeFollowupTools(t *testing.T) {
	followup := true
	toolMap := map[tool.ID]tool.Tool{
		tool.CreateBranchTool:      nil,
		tool.CreateCommitTool:      nil,
		tool.CreatePullRequestTool: nil,
	}

	excludeFollowupTools(toolMap, &consoleclient.AgentRunFragment{Followup: &followup})

	if _, ok := toolMap[tool.CreateBranchTool]; ok {
		t.Fatal("expected createBranch to be excluded for follow-up runs")
	}
	if _, ok := toolMap[tool.CreatePullRequestTool]; ok {
		t.Fatal("expected agentPullRequest to be excluded for follow-up runs")
	}
	if _, ok := toolMap[tool.CreateCommitTool]; !ok {
		t.Fatal("expected createCommit to remain available for follow-up runs")
	}
}

func TestExcludeFollowupToolsLeavesRegularRunTools(t *testing.T) {
	followup := false
	toolMap := map[tool.ID]tool.Tool{
		tool.CreateBranchTool:      nil,
		tool.CreateCommitTool:      nil,
		tool.CreatePullRequestTool: nil,
	}

	excludeFollowupTools(toolMap, &consoleclient.AgentRunFragment{Followup: &followup})

	for _, toolID := range []tool.ID{
		tool.CreateBranchTool,
		tool.CreateCommitTool,
		tool.CreatePullRequestTool,
	} {
		if _, ok := toolMap[toolID]; !ok {
			t.Fatalf("expected %s to remain available for regular runs", toolID)
		}
	}
}

func TestUserApiURL(t *testing.T) {
	fallback := "https://console.example.com/gql"
	ext := "https://console.example.com/ext/run/gql"

	if got := userApiURL(&consoleclient.PluralCredsFragment{URL: &ext}, fallback); got != ext {
		t.Fatalf("console's url not used: %s", got)
	}
	if got := userApiURL(&consoleclient.PluralCredsFragment{}, fallback); got != fallback {
		t.Fatalf("fallback not used without a url: %s", got)
	}
	empty := ""
	if got := userApiURL(&consoleclient.PluralCredsFragment{URL: &empty}, fallback); got != fallback {
		t.Fatalf("fallback not used with an empty url: %s", got)
	}
	if got := userApiURL(nil, fallback); got != fallback {
		t.Fatalf("fallback not used without creds: %s", got)
	}
}
