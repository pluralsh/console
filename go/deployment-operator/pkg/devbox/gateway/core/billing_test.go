package core

import (
	"context"
	"testing"

	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"

	devboxv1 "github.com/pluralsh/console/go/deployment-operator/pkg/devbox/api/v1"
)

// A switch the daemon rejects leaves the gateway's launch (and with it the egress policy) on the old billing, as
// console restores its own.
func TestRejectedBillingSwitchRestoresLaunch(t *testing.T) {
	h := newHarness(t, nil)
	inst := h.running("inst-1")
	_, err := h.g.SetAgentBilling(context.Background(), &devboxv1.SetAgentBillingRequest{
		InstanceId: "inst-1",
		Agent:      &devboxv1.AgentLaunch{Agent: devboxv1.AgentType_AGENT_TYPE_CLAUDE, Billing: devboxv1.BillingMode_BILLING_MODE_SUBSCRIPTION},
	})
	if err == nil {
		t.Fatal("expected the fake daemon to reject the switch")
	}
	agents := inst.request().GetAgents()
	if len(agents) != 1 || agents[0].GetBilling() != devboxv1.BillingMode_BILLING_MODE_PROXY {
		t.Fatalf("agents after a rejected switch = %v", agents)
	}
}

func TestBillingSwitchUndecided(t *testing.T) {
	answered, _ := status.New(codes.Unavailable, "codex credentials").WithDetails(&devboxv1.ErrorDetail{Message: "could not fetch the credential"})
	cases := map[error]bool{
		status.Error(codes.DeadlineExceeded, "late"): true,
		status.Error(codes.Unavailable, "transport"): true,
		answered.Err(): false,
		status.Error(codes.FailedPrecondition, "refused"): false,
	}
	for err, want := range cases {
		if got := billingSwitchUndecided(err); got != want {
			t.Errorf("billingSwitchUndecided(%v) = %v, want %v", err, got, want)
		}
	}
}
