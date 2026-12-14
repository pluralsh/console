package v1

import (
	"strings"
	"testing"

	"github.com/samber/lo"
	"github.com/stretchr/testify/require"

	gqlclient "github.com/pluralsh/console/go/client"
)

type fakeProxy struct{}

func (fakeProxy) Rewrite(raw string) string {
	return strings.Replace(raw, "https://console.example.com", "http://127.0.0.1:41000", 1)
}

func TestUseProxyForStateOnlyMovesTheStateBackend(t *testing.T) {
	run := (&StackRun{}).FromStackRunBaseFragment(&gqlclient.StackRunBaseFragment{
		PluralCreds: &gqlclient.StackRunBaseFragment_PluralCreds{
			URL:   lo.ToPtr("https://console.example.com/gql"),
			Token: lo.ToPtr("actor-token"),
		},
		StateUrls: &gqlclient.StackRunBaseFragment_StateUrls{
			Terraform: &gqlclient.StackRunBaseFragment_StateUrls_Terraform{
				Address: lo.ToPtr("https://console.example.com/ext/v1/states/terraform/stack-id"),
				Lock:    lo.ToPtr("https://console.example.com/ext/v1/states/terraform/stack-id/lock"),
				Unlock:  lo.ToPtr("https://console.example.com/ext/v1/states/terraform/stack-id/unlock"),
			},
		},
	})

	run.UseProxyForState(fakeProxy{})

	// the state backend, which holds a credential for the whole run, goes through the proxy which renews it
	require.Equal(t, "http://127.0.0.1:41000/ext/v1/states/terraform/stack-id", lo.FromPtr(run.StateUrls.Terraform.Address))
	require.Equal(t, "http://127.0.0.1:41000/ext/v1/states/terraform/stack-id/lock", lo.FromPtr(run.StateUrls.Terraform.Lock))
	require.Equal(t, "http://127.0.0.1:41000/ext/v1/states/terraform/stack-id/unlock", lo.FromPtr(run.StateUrls.Terraform.Unlock))

	// and nothing the tools are given: the terraform provider installs the operator of a cluster it creates with this url,
	// so it must be the console's, not one only this pod can reach
	require.Equal(t, "https://console.example.com/gql", run.ConsoleURL)
	require.Equal(t, "actor-token", run.ConsoleToken)
	env := run.Env()
	require.Contains(t, env, "PLURAL_CONSOLE_URL=https://console.example.com/gql")
	require.Contains(t, env, "PLURAL_ACCESS_TOKEN=actor-token")
	for _, e := range env {
		require.NotContains(t, e, "127.0.0.1", e)
	}
}
