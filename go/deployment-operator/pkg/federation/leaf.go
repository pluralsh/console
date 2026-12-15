package federation

import (
	"context"
	"fmt"
	"os"
	"strings"
	"sync"
	"time"
)

// DefaultTokenFile is where run pods have their projected service account token mounted.
const DefaultTokenFile = "/var/run/secrets/plural/token/token"

// Workload kinds, each with its own exchange endpoint on the console.
const (
	KindStackRun      = "stack-run"
	KindSentinelRun   = "sentinel-run"
	KindAgentRun      = "agent-run"
	KindDevboxGateway = "devbox-gateway"
)

// Audience is what a workload of this kind must mint its service account token for.
func Audience(kind string) string { return "plural-" + kind }

// LeafSource exchanges a workload's projected service account token for the scoped token the console issues it, and
// renews that token before it expires.  The console only issues tokens while the run is live, so a source for a finished
// run simply starts failing.
type LeafSource struct {
	consoleURL string
	kind       string
	id         string
	tokenFile  string
	opts       leafOptions

	mu      sync.Mutex
	token   string
	renewAt time.Time
	expires time.Time
}

type leafOptions struct {
	client httpDoer
	now    func() time.Time
}

// NewLeaf creates a source for the workload `id` (the run's id, the cluster's for the gateway) of `kind`.
func NewLeaf(consoleURL, kind, id, tokenFile string) *LeafSource {
	return &LeafSource{
		consoleURL: consoleURL,
		kind:       kind,
		id:         id,
		tokenFile:  tokenFile,
		opts:       leafOptions{client: defaultHTTPClient(), now: time.Now},
	}
}

type exchangeResponse struct {
	AccessToken string    `json:"access_token"`
	ExpiresAt   time.Time `json:"expires_at"`
}

func (l *LeafSource) Token(ctx context.Context) (string, error) {
	l.mu.Lock()
	defer l.mu.Unlock()

	if l.token != "" && l.opts.now().Before(l.renewAt) {
		return l.token, nil
	}

	token, err := l.exchange(ctx)
	if err != nil {
		// a token which hasn't expired yet is still good, so a blip at renewal time isn't fatal
		if l.token != "" && l.opts.now().Before(l.expires) {
			return l.token, nil
		}
		return "", err
	}
	return token, nil
}

func (l *LeafSource) exchange(ctx context.Context) (string, error) {
	sa, err := os.ReadFile(l.tokenFile)
	if err != nil {
		return "", fmt.Errorf("could not read service account token: %w", err)
	}

	url, err := endpoint(l.consoleURL, "/ext/v1/exchange/"+l.kind)
	if err != nil {
		return "", err
	}

	var res exchangeResponse
	if _, err := post(ctx, l.opts.client, url, "Bearer "+strings.TrimSpace(string(sa)), map[string]string{"id": l.id}, &res); err != nil {
		return "", fmt.Errorf("could not exchange %s token: %w", l.kind, err)
	}
	if res.AccessToken == "" {
		return "", fmt.Errorf("console returned an empty %s token", l.kind)
	}

	now := l.opts.now()
	l.token, l.expires = res.AccessToken, res.ExpiresAt
	l.renewAt = now.Add(renewalPoint(res.ExpiresAt.Sub(now)))
	return l.token, nil
}

// renewalPoint is how long into a token's life to renew it, 80% of the way through.
func renewalPoint(lifetime time.Duration) time.Duration {
	if lifetime <= 0 {
		return 0
	}
	return lifetime * 8 / 10
}
