package router

import (
	"testing"

	"github.com/stretchr/testify/require"
)

func TestWithDefaultProvider(t *testing.T) {
	require.Equal(t, "", withDefaultProvider(""))
	require.Equal(t, "vertex/gemini-4-hydrogen", withDefaultProvider("gemini-4-hydrogen"))
	require.Equal(t, "vertex/gemini-4-hydrogen", withDefaultProvider("vertex/gemini-4-hydrogen"))
	require.Equal(t, "openai/gpt-5", withDefaultProvider("openai/gpt-5"))
}
