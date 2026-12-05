package console

import (
	"context"

	pb "github.com/pluralsh/console/go/nexus/internal/proto"
)

// UsageReporter reports llm token usage to Console, which bills it when this is a Plural Cloud
// instance still routed through Plural's ai proxy.  The id identifies the report: resending a
// report with the same id is safe, as Console ignores ids it has already recorded.
type UsageReporter interface {
	MeterAiUsage(ctx context.Context, id string, usages []*pb.AiUsage) error
}

// PaymentRequiredError is returned by ProxyAuthentication when the token is valid but Console has
// blocked ai usage until billing is enabled, eg a Plural Cloud trial that exhausted its usage.
type PaymentRequiredError struct {
	Reason string
}

func (e *PaymentRequiredError) Error() string {
	return e.Reason
}
