package core

import (
	"context"
	"testing"

	devboxv1 "github.com/pluralsh/console/go/deployment-operator/pkg/devbox/api/v1"
)

// whether the applied egress policy injects a credential on the console host
func consoleInjects(t *testing.T, h *harness) bool {
	t.Helper()
	p := h.ate.Policy(testAtespace, "dbx-inst-1")
	if p == nil {
		t.Fatal("no egress policy applied")
	}
	for _, r := range p.GetRules() {
		if https := r.GetHttps(); https != nil {
			for _, host := range https.GetHostnames() {
				if host == "console.example.com" {
					return len(https.GetEffects().GetReplaceHeaders()) > 0
				}
			}
		}
	}
	t.Fatal("no console rule in the egress policy")
	return false
}

func TestSetConsoleSignInReappliesEgress(t *testing.T) {
	h := newHarness(t, nil)
	h.running("inst-1")
	ctx := context.Background()
	if !consoleInjects(t, h) {
		t.Fatal("by default egress injects the instance's console credential")
	}

	set := func(enabled bool) {
		if _, err := h.g.SetConsoleSignIn(ctx, &devboxv1.SetConsoleSignInRequest{InstanceId: "inst-1", Enabled: enabled}); err != nil {
			t.Fatal(err)
		}
	}

	set(true)
	if consoleInjects(t, h) {
		t.Fatal("with console sign-in egress leaves the console host to authz")
	}
	info, err := h.g.ResolveActor(ctx, testAtespace+"/dbx-inst-1")
	if err != nil || !info.ConsoleSignIn {
		t.Fatalf("ResolveActor = %+v, %v", info, err)
	}
	rec, err := h.records.Get(ctx, "inst-1")
	if err != nil || !rec.request().GetConsoleSignIn() {
		t.Fatalf("the opt-in isn't persisted: %v, %v", rec, err)
	}

	set(false)
	if !consoleInjects(t, h) {
		t.Fatal("turning it off injects again")
	}
}

func TestSetConsoleSignInUnknownInstance(t *testing.T) {
	h := newHarness(t, nil)
	if _, err := h.g.SetConsoleSignIn(context.Background(), &devboxv1.SetConsoleSignInRequest{InstanceId: "nope", Enabled: true}); err == nil {
		t.Fatal("want an error for an unknown instance")
	}
}
