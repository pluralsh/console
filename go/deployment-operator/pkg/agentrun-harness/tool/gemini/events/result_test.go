package events

import (
	"testing"

	"github.com/stretchr/testify/require"
)

func TestResultErrorAttributesWithoutErrorDetails(t *testing.T) {
	event := &ResultEvent{EventBase: EventBase{Type: EventTypeResult}, Status: StatusError}

	require.Equal(t, "gemini run failed", event.ErrorAttributes(false).Message)
}
