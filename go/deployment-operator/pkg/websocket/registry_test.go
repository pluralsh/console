package websocket

import (
	"encoding/json"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
)

// workloadDocuments is the console's allow-list for scoped workloads (priv/federation/workload_documents.json). A
// federated operator's websocket only gets subscriptions whose exact text is listed there, so every subscription built
// here has to be, or the console refuses it at runtime.
const workloadDocuments = "../../../../priv/federation/workload_documents.json"

func requireRegisteredSubscription(t *testing.T, field, query string) {
	t.Helper()
	raw, err := os.ReadFile(filepath.FromSlash(workloadDocuments))
	require.NoError(t, err)

	var config struct {
		Subscriptions map[string]struct {
			Documents []string `json:"documents"`
		} `json:"subscriptions"`
	}
	require.NoError(t, json.Unmarshal(raw, &config))

	documents := config.Subscriptions[field].Documents
	require.True(t, slices.Contains(documents, strings.TrimSpace(query)),
		"the console won't accept this %s subscription: add it to %s, keeping the documents older operators send\n%s",
		field, workloadDocuments, query)
}
