package console

import (
	"context"

	pb "github.com/pluralsh/console/go/nexus/internal/proto"
)

// UsageReporter reports llm token usage to Console, which bills it when this is a Plural Cloud
// instance still routed through Plural's ai proxy.
type UsageReporter interface {
	MeterAiUsage(ctx context.Context, usages []*pb.AiUsage) error
}

// PaymentRequiredError is returned by ProxyAuthentication when the token is valid but Console has
// blocked ai usage until billing is enabled, eg a Plural Cloud trial that exhausted its usage.
type PaymentRequiredError struct {
	Reason string
}

func (e *PaymentRequiredError) Error() string {
	return e.Reason
}
