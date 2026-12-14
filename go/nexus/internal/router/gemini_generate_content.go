package router

import (
	"errors"
	"net/http"
	"strings"

	"github.com/maximhq/bifrost/core/providers/gemini"
	providerUtils "github.com/maximhq/bifrost/core/providers/utils"
	"github.com/maximhq/bifrost/core/schemas"
)

func (in *GeminiRouter) newGenerateContentRoute(path string) RouteConfig {
	return RouteConfig{
		Path:                       path,
		Method:                     http.MethodPost,
		GetRequestTypeInstance:     in.responsesRequestTypeInstance,
		RequestConverter:           in.responsesRequestConverter,
		ResponsesResponseConverter: in.responsesResponseConverter,
		ErrorConverter:             in.geminiErrorConverter,
		PreCallback:                in.geminiModelPreCallback(false),
	}
}

func (in *GeminiRouter) newStreamGenerateContentRoute(path string) RouteConfig {
	return RouteConfig{
		Path:                       path,
		Method:                     http.MethodPost,
		GetRequestTypeInstance:     in.responsesRequestTypeInstance,
		RequestConverter:           in.responsesRequestConverter,
		ResponsesResponseConverter: in.responsesResponseConverter,
		ErrorConverter:             in.geminiErrorConverter,
		PreCallback:                in.geminiModelPreCallback(true),
		SendDoneMarker:             new(false),
		StreamConfig: &StreamConfig{
			ResponsesStreamResponseConverter: in.responsesStreamResponseConverter,
			ErrorConverter:                   in.geminiErrorConverter,
		},
	}
}

func (in *GeminiRouter) responsesRequestTypeInstance() interface{} {
	return &gemini.GeminiGenerationRequest{}
}

func (in *GeminiRouter) responsesRequestConverter(ctx *schemas.BifrostContext, req interface{}) (*schemas.BifrostRequest, error) {
	geminiReq, ok := req.(*gemini.GeminiGenerationRequest)
	if !ok {
		return nil, errors.New("invalid request type")
	}

	if geminiReq.Model == "" {
		if model, ok := ctx.Value(geminiPathModelContextKey).(string); ok {
			geminiReq.Model = model
		}
	}
	if geminiReq.Model == "" {
		return nil, errors.New("model is required")
	}

	bifrostReq := geminiReq.ToBifrostResponsesRequest(ctx)
	if bifrostReq == nil {
		return nil, errors.New("invalid request type")
	}

	return &schemas.BifrostRequest{ResponsesRequest: bifrostReq}, nil
}

func (in *GeminiRouter) responsesResponseConverter(_ *schemas.BifrostContext, resp *schemas.BifrostResponsesResponse) (interface{}, error) {
	return withBareFunctionCallIDs(gemini.ToGeminiResponsesResponse(resp)), nil
}

func (in *GeminiRouter) responsesStreamResponseConverter(ctx *schemas.BifrostContext, resp *schemas.BifrostResponsesStreamResponse) (string, interface{}, error) {
	streamState, _ := ctx.Value(geminiStreamStateContextKey).(*gemini.BifrostToGeminiStreamState)
	converted := gemini.ToGeminiResponsesStreamResponse(resp, streamState)
	if converted == nil {
		return "", nil, nil
	}

	return "", withBareFunctionCallIDs(converted), nil
}

// withBareFunctionCallIDs drops the thought signature Bifrost appends to function call IDs ("<id>_ts_<sig>").
// The part already carries it as thoughtSignature, which is what Bifrost reads back on the next request,
// and clients use the ID in file names: gemini-cli fails with ENAMETOOLONG on a long signature.
func withBareFunctionCallIDs(resp *gemini.GenerateContentResponse) *gemini.GenerateContentResponse {
	if resp == nil {
		return resp
	}
	for _, candidate := range resp.Candidates {
		if candidate == nil || candidate.Content == nil {
			continue
		}
		for _, part := range candidate.Content.Parts {
			if part == nil || part.FunctionCall == nil || len(part.ThoughtSignature) == 0 {
				continue
			}
			if id, _, found := strings.Cut(part.FunctionCall.ID, providerUtils.ThoughtSignatureSeparator); found {
				part.FunctionCall.ID = id
			}
		}
	}

	return resp
}
