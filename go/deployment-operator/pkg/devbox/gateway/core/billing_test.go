package core

import (
	"context"
	"errors"
	"sync/atomic"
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

func TestBillingUncertaintySurvivesGatewayGRPC(t *testing.T) {
	for _, code := range []codes.Code{codes.Unavailable, codes.Canceled, codes.Aborted} {
		t.Run(code.String(), func(t *testing.T) {
			h := newHarness(t, nil)
			h.daemon.billing = func() error { return status.Error(code, "uncertain daemon outcome") }
			inst := h.running("inst-1")
			client := gatewayClient(t, h.g, ServerOptions()...)
			_, err := client.SetAgentBilling(t.Context(), subscriptionSwitch(inst.ID))
			if status.Code(err) != codes.Aborted {
				t.Fatalf("switch returned %v, want Aborted", err)
			}
			if got := inst.request().GetAgents()[0].GetBilling(); got != devboxv1.BillingMode_BILLING_MODE_SUBSCRIPTION {
				t.Fatalf("staged gateway billing = %v", got)
			}
		})
	}
}

type billingTestRecords struct {
	Records
	fail atomic.Bool
}

func (r *billingTestRecords) Put(ctx context.Context, rec *Record) error {
	if r.fail.Load() {
		return errors.New("record store unavailable")
	}
	return r.Records.Put(ctx, rec)
}

func TestBillingRollbackFailureRemainsUncertain(t *testing.T) {
	h := newHarness(t, nil)
	records := &billingTestRecords{Records: h.records}
	h.g.deps.Records = records
	h.daemon.billing = func() error {
		records.fail.Store(true)
		return status.Error(codes.FailedPrecondition, "switch rejected")
	}
	inst := h.running("inst-1")
	client := gatewayClient(t, h.g, ServerOptions()...)
	if _, err := client.SetAgentBilling(t.Context(), subscriptionSwitch(inst.ID)); status.Code(err) != codes.Aborted {
		t.Fatalf("switch returned %v, want Aborted", err)
	}
	saved, err := records.Get(t.Context(), inst.ID)
	if err != nil {
		t.Fatal(err)
	}
	if got := saved.request().GetAgents()[0].GetBilling(); got != devboxv1.BillingMode_BILLING_MODE_SUBSCRIPTION {
		t.Fatalf("persisted billing = %v, expected failed rollback to leave requested billing", got)
	}
}

func TestBillingWaitsForRunningDaemon(t *testing.T) {
	h := newHarness(t, nil)
	h.daemon.billing = func() error { return nil }
	inst := h.running("inst-1")
	client := gatewayClient(t, h.g, ServerOptions()...)
	action := &devboxv1.InstanceActionRequest{InstanceId: inst.ID}
	if _, err := client.SuspendInstance(t.Context(), action); err != nil {
		t.Fatal(err)
	}
	if _, err := client.SetAgentBilling(t.Context(), subscriptionSwitch(inst.ID)); status.Code(err) != codes.Aborted {
		t.Fatalf("suspended switch returned %v, want Aborted", err)
	}
	if _, err := client.ResumeInstance(t.Context(), action); err != nil {
		t.Fatal(err)
	}
	if _, err := client.SetAgentBilling(t.Context(), subscriptionSwitch(inst.ID)); err != nil {
		t.Fatal(err)
	}
}

func subscriptionSwitch(id string) *devboxv1.SetAgentBillingRequest {
	return &devboxv1.SetAgentBillingRequest{
		InstanceId: id,
		Agent:      &devboxv1.AgentLaunch{Agent: devboxv1.AgentType_AGENT_TYPE_CLAUDE, Billing: devboxv1.BillingMode_BILLING_MODE_SUBSCRIPTION},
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
