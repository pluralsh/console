package agents

import (
	"testing"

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
