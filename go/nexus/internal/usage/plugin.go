package usage

import (
	"strings"

	"github.com/maximhq/bifrost/core/schemas"
)

const pluginName = "plural-usage-meter"

// requestUsageKey stores the usage seen so far for a request on its bifrost context, so streams are
// only metered once, when they end, from the last usage snapshot the provider reported.
const requestUsageKey schemas.BifrostContextKey = "plural-usage-meter-request"

type requestUsage struct {
	provider string
	model    string
	tokens   Tokens
	recorded bool
}

// Plugin is a bifrost llm plugin metering the token usage of every response
type Plugin struct {
	meter *Meter
}

var _ schemas.LLMPlugin = (*Plugin)(nil)

// NewPlugin creates a bifrost plugin recording usage to the given meter
func NewPlugin(meter *Meter) *Plugin {
	return &Plugin{meter: meter}
}

func (p *Plugin) GetName() string {
	return pluginName
}

func (p *Plugin) Cleanup() error {
	return nil
}

func (p *Plugin) PreRequestHook(_ *schemas.BifrostContext, _ *schemas.BifrostRequest) error {
	return nil
}

func (p *Plugin) PreLLMHook(_ *schemas.BifrostContext, req *schemas.BifrostRequest) (*schemas.BifrostRequest, *schemas.LLMPluginShortCircuit, error) {
	return req, nil, nil
}

// PostLLMHook runs for every response, and every chunk of a streamed response.  Providers report
// cumulative usage, so the latest snapshot wins and is recorded once the request completes.
func (p *Plugin) PostLLMHook(ctx *schemas.BifrostContext, resp *schemas.BifrostResponse, bifrostErr *schemas.BifrostError) (*schemas.BifrostResponse, *schemas.BifrostError, error) {
	if ctx == nil {
		return resp, bifrostErr, nil
	}

	state := requestState(ctx)
	if state.recorded {
		return resp, bifrostErr, nil
	}

	if tokens, ok := TokensOf(resp); ok {
		state.tokens = tokens
		state.provider, state.model = ModelOf(resp)
	}

	// only mark the request recorded once it had usage to record: an attempt that errored without any
	// (eg before bifrost retries it or falls back to another provider on the same context) must not
	// stop the attempt that succeeds from being metered
	if (!isStream(resp) || streamEnded(ctx)) && !state.tokens.empty() {
		state.recorded = true
		p.meter.Record(state.provider, state.model, state.tokens)
	}

	return resp, bifrostErr, nil
}

func requestState(ctx *schemas.BifrostContext) *requestUsage {
	if state, ok := ctx.Value(requestUsageKey).(*requestUsage); ok {
		return state
	}

	state := &requestUsage{}
	ctx.SetValue(requestUsageKey, state)
	return state
}

func streamEnded(ctx *schemas.BifrostContext) bool {
	ended, _ := ctx.Value(schemas.BifrostContextKeyStreamEndIndicator).(bool)
	return ended
}

func isStream(resp *schemas.BifrostResponse) bool {
	if resp == nil {
		return false
	}

	extra := resp.GetExtraFields()
	return extra != nil && strings.HasSuffix(string(extra.RequestType), "_stream")
}

// TokensOf extracts the token usage reported on a response or stream chunk, if any
func TokensOf(resp *schemas.BifrostResponse) (Tokens, bool) {
	usage := usageOf(resp)
	if usage == nil {
		return Tokens{}, false
	}

	tokens := Tokens{
		Input:     int64(usage.PromptTokens),
		Output:    int64(usage.CompletionTokens),
		Reasoning: int64(usage.ReasoningTokens),
	}

	if details := usage.PromptTokensDetails; details != nil {
		tokens.Cached = int64(details.CachedReadTokens)
	}

	if details := usage.CompletionTokensDetails; details != nil && details.ReasoningTokens > 0 {
		tokens.Reasoning = int64(details.ReasoningTokens)
	}

	return tokens, !tokens.empty()
}

func usageOf(resp *schemas.BifrostResponse) *schemas.BifrostLLMUsage {
	if resp == nil {
		return nil
	}

	if stream := resp.ResponsesStreamResponse; stream != nil && stream.Response != nil && stream.Response.Usage != nil {
		return stream.Response.Usage.ToBifrostLLMUsage()
	}

	return resp.NormalizedUsage()
}

// ModelOf returns the provider and model that served a response
func ModelOf(resp *schemas.BifrostResponse) (string, string) {
	extra := resp.GetExtraFields()
	if extra == nil {
		return "", resp.ServedModel()
	}

	provider := extra.RoutingInfo.Provider
	if provider == "" {
		provider = extra.Provider
	}

	model := resp.ServedModel()
	for _, candidate := range []string{extra.RoutingInfo.Model, extra.ResolvedModelUsed, extra.OriginalModelRequested} {
		if model != "" {
			break
		}
		model = candidate
	}

	return string(provider), model
}
