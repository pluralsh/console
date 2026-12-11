package router

import (
	"testing"

	"github.com/maximhq/bifrost/core/providers/gemini"
	"github.com/stretchr/testify/require"
)

func TestWithDefaultProvider(t *testing.T) {
	require.Equal(t, "", withDefaultProvider(""))
	require.Equal(t, "vertex/gemini-4-hydrogen", withDefaultProvider("gemini-4-hydrogen"))
	require.Equal(t, "vertex/gemini-4-hydrogen", withDefaultProvider("vertex/gemini-4-hydrogen"))
	require.Equal(t, "openai/gpt-5", withDefaultProvider("openai/gpt-5"))
}

func TestWithBareFunctionCallIDs(t *testing.T) {
	signed := &gemini.Part{FunctionCall: &gemini.FunctionCall{ID: "call_1_ts_c2lnbmF0dXJl"}, ThoughtSignature: []byte("signature")}
	unsigned := &gemini.Part{FunctionCall: &gemini.FunctionCall{ID: "call_2_ts_c2lnbmF0dXJl"}}
	resp := &gemini.GenerateContentResponse{Candidates: []*gemini.Candidate{{Content: &gemini.Content{Parts: []*gemini.Part{signed, unsigned}}}}}

	withBareFunctionCallIDs(resp)

	require.Equal(t, "call_1", signed.FunctionCall.ID)
	require.Equal(t, []byte("signature"), signed.ThoughtSignature)
	// without the signature on the part, the ID is the only place it survives
	require.Equal(t, "call_2_ts_c2lnbmF0dXJl", unsigned.FunctionCall.ID)
	require.Nil(t, withBareFunctionCallIDs(nil))
}
