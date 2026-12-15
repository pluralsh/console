package federation

import (
	"context"
	"fmt"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"strings"
	"sync"
	"time"
)

// Placeholder is the credential tools are given in place of a real one when they talk to the console through a Proxy,
// which swaps in a fresh token on every request.
const Placeholder = "plural-federated"

// statePath is the prefix of the terraform state routes, which the run's own token is for.
const statePath = "/ext/v1/states/"

// CachedSource turns an expensive fetch into a TokenSource which refreshes every `ttl`.
func NewCachedSource(ttl time.Duration, fetch func(ctx context.Context) (string, error)) TokenSource {
	return &cachedSource{ttl: ttl, fetch: fetch, now: time.Now}
}

type cachedSource struct {
	ttl   time.Duration
	fetch func(ctx context.Context) (string, error)
	now   func() time.Time

	mu      sync.Mutex
	token   string
	renewAt time.Time
}

func (c *cachedSource) Token(ctx context.Context) (string, error) {
	c.mu.Lock()
	defer c.mu.Unlock()

	if c.token != "" && c.now().Before(c.renewAt) {
		return c.token, nil
	}

	token, err := c.fetch(ctx)
	if err != nil {
		return "", err
	}
	c.token, c.renewAt = token, c.now().Add(c.ttl)
	return token, nil
}

// Proxy is a loopback proxy to the console which authenticates every request with a current token.  Tools which keep their
// credentials in static config for a run's whole lifetime (terraform's state backend, ansible's environment, the
// terraform provider and CLI) are pointed at it with a placeholder credential, so the short lived tokens a run has can
// be renewed underneath them.
type Proxy struct {
	target *url.URL
	// run authenticates the run itself (its terraform state), actor what its steps do as the run's user
	run, actor TokenSource

	upstream *httputil.ReverseProxy
	listener net.Listener
	server   *http.Server

	// interception, which makes the proxy an https forward proxy for the console's hosts, see Intercept.  It is set while
	// the proxy is already serving, so it and the transport are only ever read and written under mu
	interceptOnce sync.Once
	interceptEnv  []string
	interceptErr  error
	mu            sync.RWMutex
	interception  *interception
	// transport is how the proxy reaches the console, http.DefaultTransport unless a test says otherwise
	transport http.RoundTripper
	// dial opens the connections of the tunnels it doesn't send through the run's own proxy, for tests
	dial func(ctx context.Context, network, addr string) (net.Conn, error)
}

// NewProxy creates a proxy to the console.  `actor` may be nil, in which case everything is authenticated as the run.
func NewProxy(consoleURL string, run, actor TokenSource) (*Proxy, error) {
	target, err := url.Parse(BaseURL(consoleURL))
	if err != nil {
		return nil, err
	}
	if target.Host == "" {
		return nil, fmt.Errorf("invalid console url %q", consoleURL)
	}
	if actor == nil {
		actor = run
	}

	p := &Proxy{target: target, run: run, actor: actor}
	p.upstream = &httputil.ReverseProxy{
		Rewrite: func(r *httputil.ProxyRequest) {
			r.SetURL(target)
			r.Out.Host = target.Host
		},
		Transport:    http.DefaultTransport,
		ErrorHandler: errorHandler,
	}
	p.upstream.Transport = roundTripperFunc(func(r *http.Request) (*http.Response, error) {
		return p.upstreamTransport().RoundTrip(r)
	})
	p.server = &http.Server{Handler: p, ReadHeaderTimeout: 10 * time.Second}
	return p, nil
}

// Start listens on a loopback port and serves until the context ends.
func (p *Proxy) Start(ctx context.Context) error {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return err
	}
	p.listener = listener

	go func() { _ = p.server.Serve(listener) }()
	go func() {
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = p.server.Shutdown(shutdown)
	}()
	return nil
}

// URL is the base URL tools talk to.
func (p *Proxy) URL() string {
	return "http://" + p.listener.Addr().String()
}

// Rewrite points a console URL at the proxy, leaving anything else alone.
func (p *Proxy) Rewrite(raw string) string {
	u, err := url.Parse(raw)
	if err != nil || u.Host != p.target.Host {
		return raw
	}

	proxy, err := url.Parse(p.URL())
	if err != nil {
		return raw
	}
	u.Scheme, u.Host = proxy.Scheme, proxy.Host
	return u.String()
}

// sourceFor is what authenticates a request: the run's own token for its terraform state, the actor's for the rest.
func (p *Proxy) sourceFor(path string) TokenSource {
	if strings.HasPrefix(path, statePath) {
		return p.run
	}
	return p.actor
}

// ServeHTTP swaps the placeholder credential of a request for a current token, and forwards it to the console.  A request
// made to it as a forward proxy, which a tool told to use it with HTTPS_PROXY makes, is handled by serveForward.
func (p *Proxy) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method == http.MethodConnect || r.URL.IsAbs() {
		p.serveForward(w, r)
		return
	}

	token, err := p.sourceFor(r.URL.Path).Token(r.Context())
	if err != nil {
		http.Error(w, fmt.Sprintf("could not get a console token: %v", err), http.StatusBadGateway)
		return
	}

	out := r.Clone(r.Context())
	switch scheme, _, _ := strings.Cut(r.Header.Get("Authorization"), " "); strings.ToLower(scheme) {
	case "basic":
		user, _, _ := r.BasicAuth()
		out.SetBasicAuth(user, token)
	case "bearer":
		out.Header.Set("Authorization", "Bearer "+token)
	default:
		out.Header.Set("Authorization", "Token "+token)
	}

	p.upstream.ServeHTTP(w, out)
}

func errorHandler(w http.ResponseWriter, r *http.Request, err error) {
	http.Error(w, fmt.Sprintf("could not reach the console: %v", err), http.StatusBadGateway)
}

type roundTripperFunc func(*http.Request) (*http.Response, error)

func (f roundTripperFunc) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }
