package usage

import (
	"context"
	"errors"
	"os"
	"sync"
	"testing"

	"github.com/maximhq/bifrost/core/schemas"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"github.com/pluralsh/console/go/nexus/internal/log"
	pb "github.com/pluralsh/console/go/nexus/internal/proto"
)

func TestMain(m *testing.M) {
	if err := log.Init("error"); err != nil {
		panic(err)
	}
	os.Exit(m.Run())
}

type fakeReporter struct {
	mu      sync.Mutex
	err     error
	reports [][]*pb.AiUsage
}

func (f *fakeReporter) MeterAiUsage(_ context.Context, usages []*pb.AiUsage) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.err != nil {
		return f.err
	}
	f.reports = append(f.reports, usages)
	return nil
}

func TestMeter_AggregatesPerModel(t *testing.T) {
	reporter := &fakeReporter{}
	meter := NewMeter(reporter, DefaultInterval)

	meter.Record("openai", "gpt-5.6-terra", Tokens{Input: 100, Output: 50, Cached: 10, Reasoning: 5})
	meter.Record("openai", "gpt-5.6-terra", Tokens{Input: 200, Output: 25})
	meter.Record("anthropic", "claude-sonnet-5-5", Tokens{Input: 10, Output: 1})
	meter.Record("openai", "gpt-5.6-terra", Tokens{})

	require.NoError(t, meter.Flush(context.Background()))
	require.Len(t, reporter.reports, 1)

	byModel := map[string]*pb.AiUsage{}
	for _, usage := range reporter.reports[0] {
		byModel[usage.Model] = usage
	}

	require.Len(t, byModel, 2)
	assert.Equal(t, int64(300), byModel["gpt-5.6-terra"].InputTokens)
	assert.Equal(t, int64(75), byModel["gpt-5.6-terra"].OutputTokens)
	assert.Equal(t, int64(10), byModel["gpt-5.6-terra"].CachedTokens)
	assert.Equal(t, int64(5), byModel["gpt-5.6-terra"].ReasoningTokens)
	assert.Equal(t, "anthropic", byModel["claude-sonnet-5-5"].Provider)

	// nothing pending, so nothing is reported
	require.NoError(t, meter.Flush(context.Background()))
	assert.Len(t, reporter.reports, 1)
}

func TestMeter_RetainsUsageOnFailure(t *testing.T) {
	reporter := &fakeReporter{err: errors.New("unavailable")}
	meter := NewMeter(reporter, DefaultInterval)

	meter.Record("openai", "gpt-5.6-terra", Tokens{Input: 100, Output: 50})
	require.Error(t, meter.Flush(context.Background()))

	meter.Record("openai", "gpt-5.6-terra", Tokens{Input: 1, Output: 1})
	reporter.err = nil
	require.NoError(t, meter.Flush(context.Background()))

	require.Len(t, reporter.reports, 1)
	require.Len(t, reporter.reports[0], 1)
	assert.Equal(t, int64(101), reporter.reports[0][0].InputTokens)
	assert.Equal(t, int64(51), reporter.reports[0][0].OutputTokens)
}

func chatResponse(requestType schemas.RequestType, usage *schemas.BifrostLLMUsage) *schemas.BifrostResponse {
	return &schemas.BifrostResponse{ChatResponse: &schemas.BifrostChatResponse{
		Model: "gpt-5.6-terra",
		Usage: usage,
		ExtraFields: schemas.BifrostResponseExtraFields{
			RequestType: requestType,
			Provider:    schemas.OpenAI,
		},
	}}
}

func pending(meter *Meter) []*pb.AiUsage {
	meter.mu.Lock()
	defer meter.mu.Unlock()
	usages := []*pb.AiUsage{}
	for _, usage := range meter.pending {
		usages = append(usages, usage)
	}
	return usages
}

func TestPlugin_MetersCompletions(t *testing.T) {
	meter := NewMeter(&fakeReporter{}, DefaultInterval)
	plugin := NewPlugin(meter)
	ctx := schemas.NewBifrostContext(context.Background(), schemas.NoDeadline)

	_, _, err := plugin.PostLLMHook(ctx, chatResponse(schemas.ChatCompletionRequest, &schemas.BifrostLLMUsage{
		PromptTokens:            100,
		CompletionTokens:        40,
		PromptTokensDetails:     &schemas.ChatPromptTokensDetails{CachedReadTokens: 30},
		CompletionTokensDetails: &schemas.ChatCompletionTokensDetails{ReasoningTokens: 10},
	}), nil)
	require.NoError(t, err)

	usages := pending(meter)
	require.Len(t, usages, 1)
	assert.Equal(t, "openai", usages[0].Provider)
	assert.Equal(t, "gpt-5.6-terra", usages[0].Model)
	assert.Equal(t, int64(100), usages[0].InputTokens)
	assert.Equal(t, int64(40), usages[0].OutputTokens)
	assert.Equal(t, int64(30), usages[0].CachedTokens)
	assert.Equal(t, int64(10), usages[0].ReasoningTokens)
}

func TestPlugin_MetersStreamsOnceAtTheEnd(t *testing.T) {
	meter := NewMeter(&fakeReporter{}, DefaultInterval)
	plugin := NewPlugin(meter)
	ctx := schemas.NewBifrostContext(context.Background(), schemas.NoDeadline)

	// content chunks without usage, then a cumulative usage snapshot
	_, _, _ = plugin.PostLLMHook(ctx, chatResponse(schemas.ChatCompletionStreamRequest, nil), nil)
	_, _, _ = plugin.PostLLMHook(ctx, chatResponse(schemas.ChatCompletionStreamRequest, &schemas.BifrostLLMUsage{PromptTokens: 100, CompletionTokens: 20}), nil)
	assert.Empty(t, pending(meter), "streams are only metered once they end")

	ctx.SetValue(schemas.BifrostContextKeyStreamEndIndicator, true)
	_, _, _ = plugin.PostLLMHook(ctx, chatResponse(schemas.ChatCompletionStreamRequest, &schemas.BifrostLLMUsage{PromptTokens: 100, CompletionTokens: 50}), nil)
	_, _, _ = plugin.PostLLMHook(ctx, chatResponse(schemas.ChatCompletionStreamRequest, &schemas.BifrostLLMUsage{PromptTokens: 100, CompletionTokens: 50}), nil)

	usages := pending(meter)
	require.Len(t, usages, 1)
	assert.Equal(t, int64(100), usages[0].InputTokens)
	assert.Equal(t, int64(50), usages[0].OutputTokens)
}
