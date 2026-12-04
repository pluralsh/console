package agents

import (
	"testing"

	devboxv1 "github.com/pluralsh/console/go/deployment-operator/pkg/devbox/api/v1"

	"github.com/pluralsh/console/go/deployment-operator/pkg/devbox/daemon/acp"
)

// A Codex thread resumed on the proxy still names its ChatGPT-plan model, which the proxy doesn't serve.
func TestModelFallback(t *testing.T) {
	opt := func(cur string, opts ...any) acp.Object {
		return acp.Object{"type": "select", "currentValue": cur, "options": opts}
	}
	m := func(v string) map[string]any { return map[string]any{"value": v} }
	group := map[string]any{"name": "proxy", "options": []any{m("openai/gpt-5")}}

	cases := []struct {
		o    acp.Object
		want string
	}{
		{opt("gpt-6.2-sol", m("openai/gpt-5"), m("openai/gpt-5-mini")), "openai/gpt-5"},
		{opt("openai/gpt-5-mini", m("openai/gpt-5"), m("openai/gpt-5-mini")), ""},
		{opt("gpt-6.2-sol", group), "openai/gpt-5"},
		{opt("anything"), ""},
	}
	for _, c := range cases {
		if got := modelFallback(c.o); got != c.want {
			t.Errorf("modelFallback(%v) = %q, want %q", c.o, got, c.want)
		}
	}
}

func TestFailedSwitchRestoresLaunch(t *testing.T) {
	m := New(Options{}) // no launcher: starting the new connection will fail
	defer m.cancel()
	agent := devboxv1.AgentType_AGENT_TYPE_CODEX
	_, _, err := m.SetAgentBilling(t.Context(), &devboxv1.AgentLaunch{Agent: agent, Billing: devboxv1.BillingMode_BILLING_MODE_SUBSCRIPTION})
	if err == nil || m.Launch(agent).GetBilling() != devboxv1.BillingMode_BILLING_MODE_PROXY {
		t.Fatalf("failed switch left launch %v (err %v)", m.Launch(agent), err)
	}
}
