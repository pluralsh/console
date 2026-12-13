package client

import (
	"context"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"

	"github.com/stretchr/testify/require"

	"github.com/pluralsh/console/go/controller/internal/credentials"
)

// the controller's own token is renewed, so a client which UseCredentials hands out for it has to keep asking for the
// current one rather than hold the one it was given
func TestUseCredentialsKeepsRenewingTheControllersToken(t *testing.T) {
	var (
		mu   sync.Mutex
		seen []string
	)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		seen = append(seen, r.Header.Get("Authorization"))
		mu.Unlock()
		_, _ = w.Write([]byte(`{"data":{}}`))
	}))
	t.Cleanup(server.Close)

	current := "first"
	var tokenMu sync.Mutex
	tokens := func(context.Context) (string, error) {
		tokenMu.Lock()
		defer tokenMu.Unlock()
		return current, nil
	}

	c := NewWithSource(server.URL, tokens, false, false).(*client)
	cache := credentials.FakeNamespaceCredentialsCache(nil)

	name, err := c.UseCredentials("some-namespace", cache)
	require.NoError(t, err)
	require.Equal(t, credentials.DefaultCredentialsKey, name)

	_, _ = c.GetServices()
	tokenMu.Lock()
	current = "second"
	tokenMu.Unlock()
	_, _ = c.GetServices()

	mu.Lock()
	defer mu.Unlock()
	require.GreaterOrEqual(t, len(seen), 2)
	require.Contains(t, seen[0], "first")
	require.Contains(t, seen[len(seen)-1], "second")
}
