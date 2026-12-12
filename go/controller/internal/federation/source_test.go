package federation

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func fakeJWT(exp time.Time, n int) string {
	payload, _ := json.Marshal(map[string]any{"exp": exp.Unix(), "n": n})
	return "e30." + base64.RawURLEncoding.EncodeToString(payload) + ".sig"
}

func TestSourceExchangesAndRenews(t *testing.T) {
	calls := 0
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls++
		assert.Equal(t, "/v1/token/exchange", r.URL.Path)
		var body map[string]string
		require.NoError(t, json.NewDecoder(r.Body).Decode(&body))
		assert.Equal(t, "console@plural.sh", body["email"])
		assert.Equal(t, "sa-token", body["jwt"])
		_ = json.NewEncoder(w).Encode(map[string]string{"access_token": fakeJWT(time.Now().Add(time.Hour), calls)})
	}))
	defer srv.Close()

	file := filepath.Join(t.TempDir(), "token")
	require.NoError(t, os.WriteFile(file, []byte("sa-token\n"), 0o600))

	src := NewSource(srv.URL+"/gql", file, false)
	now := time.Now()
	src.now = func() time.Time { return now }

	first, err := src.Token(context.Background())
	require.NoError(t, err)
	again, err := src.Token(context.Background())
	require.NoError(t, err)
	assert.Equal(t, first, again)
	assert.Equal(t, 1, calls)

	now = now.Add(49 * time.Minute)
	renewed, err := src.Token(context.Background())
	require.NoError(t, err)
	assert.NotEqual(t, first, renewed)
	assert.Equal(t, 2, calls)
}

func TestSourceKeepsAValidTokenWhenRenewalFails(t *testing.T) {
	fail := false
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if fail {
			w.WriteHeader(http.StatusForbidden)
			_, _ = fmt.Fprint(w, `{"error":"no"}`)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]string{"access_token": fakeJWT(time.Now().Add(time.Hour), 1)})
	}))
	defer srv.Close()

	file := filepath.Join(t.TempDir(), "token")
	require.NoError(t, os.WriteFile(file, []byte("sa-token"), 0o600))
	src := NewSource(srv.URL, file, false)
	now := time.Now()
	src.now = func() time.Time { return now }

	good, err := src.Token(context.Background())
	require.NoError(t, err)

	fail = true
	now = now.Add(50 * time.Minute)
	token, err := src.Token(context.Background())
	require.NoError(t, err)
	assert.Equal(t, good, token)

	now = now.Add(11 * time.Minute)
	_, err = src.Token(context.Background())
	assert.Error(t, err)
}

func TestSourceNeedsAServiceAccountToken(t *testing.T) {
	_, err := NewSource("https://console.example.com", filepath.Join(t.TempDir(), "missing"), false).Token(context.Background())
	assert.Error(t, err)
}

func TestBaseURL(t *testing.T) {
	for in, want := range map[string]string{
		"https://c.example.com/gql":     "https://c.example.com",
		"https://c.example.com/ext/gql": "https://c.example.com",
		"https://c.example.com/":        "https://c.example.com",
	} {
		assert.Equal(t, want, baseURL(in))
	}
}
