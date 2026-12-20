package main

import (
	"os"
	"testing"

	"github.com/spf13/pflag"
	"github.com/stretchr/testify/mock"
	"github.com/stretchr/testify/require"

	"github.com/pluralsh/console/go/deployment-operator/pkg/agentrun-harness/environment"
	"github.com/pluralsh/console/go/deployment-operator/pkg/test/mocks"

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

func TestDevboxSidecarUsesOnlyBabysitterCredentials(t *testing.T) {
	for name, value := range map[string]string{"console-url": "http://console.test"} {
		old, err := pflag.CommandLine.GetString(name)
		require.NoError(t, err)
		require.NoError(t, pflag.Set(name, value))
		t.Cleanup(func() { _ = pflag.Set(name, old) })
	}
	t.Setenv(environment.EnvGitAccessToken, "")
	for _, babysit := range []bool{false, true} {
		c := mocks.NewClientMock(t)
		if babysit {
			c.EXPECT().GetDevboxAgentRunSCM(mock.Anything, "run").Return(&consoleclient.ScmCredentialFragment{Token: "repo-token"}, nil).Once()
		}
		server, credentials, err := serversForRun(t.Context(), c, &consoleclient.AgentRunFragment{
			ID: "run", RunnerType: consoleclient.AgentRunnerTypeDevbox, Babysit: &babysit,
		}, func() string { return "workload-token" })
		require.NoError(t, err)
		require.NotNil(t, server)
		require.Empty(t, credentials.pluralToken.Load())
		require.Equal(t, babysit, credentials.scmCredential.Load().(scmCredential).token == "repo-token")
		require.Empty(t, os.Getenv(environment.EnvGitAccessToken))
	}
}

func TestMgmtAPIURL(t *testing.T) {
	mgmt := "https://mgmt.example.com/gql"

	if got := mgmtAPIURL(&consoleclient.PluralCredsFragment{URL: &mgmt}); got != mgmt {
		t.Fatalf("expected console provided url %q, got %q", mgmt, got)
	}
}
