// Package usage meters the llm tokens proxied through nexus and reports them to Console, which bills
// them when this is a Plural Cloud instance still routed through Plural's ai proxy.  Every request
// nexus serves is metered, since its api can be hit directly rather than only via Console.
package usage

import (
	"context"
	"sync"
	"time"

	"go.uber.org/zap"

	"github.com/pluralsh/console/go/nexus/internal/console"
	"github.com/pluralsh/console/go/nexus/internal/log"
	pb "github.com/pluralsh/console/go/nexus/internal/proto"
)

// DefaultInterval is how often aggregated usage is reported to Console
const DefaultInterval = 15 * time.Second

// Tokens is the token usage of a single llm call
type Tokens struct {
	Input     int64
	Output    int64
	Cached    int64
	Reasoning int64
}

func (t Tokens) empty() bool {
	return t.Input <= 0 && t.Output <= 0
}

type key struct {
	provider string
	model    string
}

// Meter aggregates token usage per provider and model, and periodically reports it to Console.
// Usage that fails to report is kept and retried on the next flush.
type Meter struct {
	mu       sync.Mutex
	pending  map[key]*pb.AiUsage
	reporter console.UsageReporter
	interval time.Duration
	logger   *zap.Logger
	stop     chan struct{}
	done     chan struct{}
}

// NewMeter creates a meter reporting to the given reporter every interval
func NewMeter(reporter console.UsageReporter, interval time.Duration) *Meter {
	return &Meter{
		pending:  map[key]*pb.AiUsage{},
		reporter: reporter,
		interval: interval,
		logger:   log.Logger().With(zap.String("component", "usage-meter")),
		stop:     make(chan struct{}),
		done:     make(chan struct{}),
	}
}

// Record adds the tokens of a single llm call to the pending report
func (m *Meter) Record(provider, model string, tokens Tokens) {
	if tokens.empty() {
		return
	}

	m.mu.Lock()
	defer m.mu.Unlock()
	m.add(&pb.AiUsage{
		Provider:        provider,
		Model:           model,
		InputTokens:     max(tokens.Input, 0),
		OutputTokens:    max(tokens.Output, 0),
		CachedTokens:    max(tokens.Cached, 0),
		ReasoningTokens: max(tokens.Reasoning, 0),
	})
}

// add merges a usage into the pending report, the caller must hold the lock
func (m *Meter) add(usage *pb.AiUsage) {
	k := key{provider: usage.Provider, model: usage.Model}
	existing, ok := m.pending[k]
	if !ok {
		m.pending[k] = usage
		return
	}

	existing.InputTokens += usage.InputTokens
	existing.OutputTokens += usage.OutputTokens
	existing.CachedTokens += usage.CachedTokens
	existing.ReasoningTokens += usage.ReasoningTokens
}

// Flush reports all pending usage to Console, restoring it if the report fails
func (m *Meter) Flush(ctx context.Context) error {
	m.mu.Lock()
	pending := m.pending
	m.pending = map[key]*pb.AiUsage{}
	m.mu.Unlock()

	if len(pending) == 0 {
		return nil
	}

	usages := make([]*pb.AiUsage, 0, len(pending))
	for _, usage := range pending {
		usages = append(usages, usage)
	}

	if err := m.reporter.MeterAiUsage(ctx, usages); err != nil {
		m.mu.Lock()
		for _, usage := range usages {
			m.add(usage)
		}
		m.mu.Unlock()
		return err
	}

	return nil
}

// Start reports usage every interval until Stop is called
func (m *Meter) Start() {
	go func() {
		defer close(m.done)
		ticker := time.NewTicker(m.interval)
		defer ticker.Stop()

		for {
			select {
			case <-ticker.C:
				if err := m.Flush(context.Background()); err != nil {
					m.logger.Error("failed to report ai usage, will retry", zap.Error(err))
				}
			case <-m.stop:
				return
			}
		}
	}()
}

// Stop halts periodic reporting and makes a final attempt to report pending usage
func (m *Meter) Stop() {
	close(m.stop)
	<-m.done

	if err := m.Flush(context.Background()); err != nil {
		m.logger.Error("failed to report ai usage on shutdown", zap.Error(err))
	}
}
