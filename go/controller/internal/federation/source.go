// Package federation authenticates the console controller of a management cluster as console@plural.sh with its projected
// service account token, rather than a static token.  The console verifies the token against the management cluster's own
// keys (see Console.Federation.Mgmt) and returns a short lived token, which this package renews before it expires.
package federation

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"k8s.io/klog/v2"
)

// Audience is what the controller's projected service account token is minted for, see the chart.  A FederatedCredential
// made for it pins this, so only a token minted for the console is exchanged.
const Audience = "plural-console"

const (
	requestTimeout = 30 * time.Second
	// used when the console's token can't be read, which a console token always can
	fallbackLifetime = 10 * time.Minute
)

// Source exchanges the controller's service account token for a console token, and renews it at 80% of its lifetime.
type Source struct {
	exchangeURL string
	tokenFile   string
	email       string
	client      *http.Client
	now         func() time.Time

	mu      sync.Mutex
	token   string
	renewAt time.Time
	expires time.Time
}

// NewSource creates a source for a console, given any of its URLs (`/gql`, `/ext/gql` or the bare host), which acts as
// the user with `email`.
func NewSource(consoleURL, tokenFile, email string, insecureSkipTLSVerify bool) *Source {
	transport := http.DefaultTransport.(*http.Transport).Clone()
	if insecureSkipTLSVerify {
		transport.TLSClientConfig = &tls.Config{InsecureSkipVerify: true} //nolint:gosec
	}

	return &Source{
		exchangeURL: baseURL(consoleURL) + "/v1/token/exchange",
		tokenFile:   tokenFile,
		email:       email,
		client:      &http.Client{Transport: transport, Timeout: requestTimeout},
		now:         time.Now,
	}
}

// Token returns the current console token, exchanging for a new one when it is due for renewal.
func (s *Source) Token(ctx context.Context) (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	if s.token != "" && s.now().Before(s.renewAt) {
		return s.token, nil
	}

	token, err := s.exchange(ctx)
	if err != nil {
		// still valid for now, so a blip at renewal time doesn't fail reconciles
		if s.token != "" && s.now().Before(s.expires) {
			return s.token, nil
		}
		return "", err
	}
	return token, nil
}

func (s *Source) exchange(ctx context.Context) (string, error) {
	sa, err := os.ReadFile(s.tokenFile)
	if err != nil {
		return "", fmt.Errorf("could not read the controller's service account token: %w", err)
	}

	body, err := json.Marshal(map[string]string{"email": s.email, "jwt": strings.TrimSpace(string(sa))})
	if err != nil {
		return "", err
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, s.exchangeURL, bytes.NewReader(body))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/json")

	resp, err := s.client.Do(req)
	if err != nil {
		return "", fmt.Errorf("could not exchange the controller's token: %w", err)
	}
	defer resp.Body.Close()

	data, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("console refused the controller's token (%d): %s", resp.StatusCode, strings.TrimSpace(string(data)))
	}

	var res struct {
		AccessToken string `json:"access_token"`
	}
	if err := json.Unmarshal(data, &res); err != nil || res.AccessToken == "" {
		return "", fmt.Errorf("console returned no token")
	}

	now := s.now()
	lifetime := fallbackLifetime
	if exp, ok := expiry(res.AccessToken); ok && exp.After(now) {
		lifetime = exp.Sub(now)
	}

	s.token = res.AccessToken
	s.expires = now.Add(lifetime)
	s.renewAt = now.Add(lifetime * 8 / 10)
	return s.token, nil
}

// expiry reads a jwt's exp claim without verifying it, only to know when to renew a token the console just handed us.
func expiry(token string) (time.Time, bool) {
	parts := strings.Split(token, ".")
	if len(parts) != 3 {
		return time.Time{}, false
	}

	payload, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		return time.Time{}, false
	}

	var claims struct {
		Exp int64 `json:"exp"`
	}
	if json.Unmarshal(payload, &claims) != nil || claims.Exp == 0 {
		return time.Time{}, false
	}
	return time.Unix(claims.Exp, 0), true
}

func baseURL(consoleURL string) string {
	consoleURL = strings.TrimSuffix(consoleURL, "/")
	consoleURL = strings.TrimSuffix(consoleURL, "/ext/gql")
	consoleURL = strings.TrimSuffix(consoleURL, "/gql")
	return strings.TrimSuffix(consoleURL, "/")
}

// WithFallback uses a federated source, falling back to a static token while the federated one can't be had, if one is
// configured.  It means a controller can be rolled out with federation before its console is configured to accept it.
func WithFallback(federated func(ctx context.Context) (string, error), static string) func(ctx context.Context) (string, error) {
	if static == "" {
		return federated
	}

	var warned sync.Once
	return func(ctx context.Context) (string, error) {
		token, err := federated(ctx)
		if err == nil {
			return token, nil
		}

		warned.Do(func() {
			klog.ErrorS(err, "could not federate with the console, falling back to the static console token")
		})
		return static, nil
	}
}
