package federation

import (
	"bufio"
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// consoleHost is the name the tests' console is reached by.  httptest's certificates are for example.com, and the stand in
// for the provider must not see it as loopback, which go never sends through a proxy.
const consoleHost = "example.com"

// TestFakeProvider isn't a test: it is re-executed by the ones below as a stand in for the plural terraform provider,
// which talks to the console with http.DefaultTransport and fetches the agent chart with http.Get, configured by nothing but
// its environment.
func TestFakeProvider(t *testing.T) {
	if os.Getenv("FAKE_PROVIDER") != "1" {
		t.Skip("only run as a subprocess")
	}

	console := os.Getenv("PLURAL_CONSOLE_URL")
	client := &http.Client{Transport: roundTripperFunc(func(r *http.Request) (*http.Response, error) {
		r.Header.Set("Authorization", "Token "+os.Getenv("PLURAL_ACCESS_TOKEN"))
		return http.DefaultTransport.RoundTrip(r)
	})}

	resp, err := client.Post(console+"/gql", "application/json", strings.NewReader(`{}`))
	if err != nil {
		fmt.Println("gql:", err)
		os.Exit(1)
	}
	body, _ := io.ReadAll(resp.Body)
	fmt.Println("gql:", resp.StatusCode, string(body))

	// as the provider downloads the agent chart: https, the console's host, no credential
	chart, err := http.Get("https://" + strings.TrimPrefix(console, "https://") + "/ext/v1/agent/chart")
	if err != nil {
		fmt.Println("chart:", err)
		os.Exit(1)
	}
	content, _ := io.ReadAll(chart.Body)
	fmt.Println("chart:", chart.StatusCode, string(content))

	// anything else, with a credential of its own
	if other := os.Getenv("OTHER_URL"); other != "" {
		req, _ := http.NewRequest(http.MethodGet, other+"/thing", nil)
		req.Header.Set("Authorization", "Bearer someone-elses")
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			fmt.Println("other:", err)
			os.Exit(1)
		}
		fmt.Println("other:", res.StatusCode)
	}
}

type recorded struct {
	mu    sync.Mutex
	auths map[string][]string
}

func (r *recorded) add(path, auth string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.auths == nil {
		r.auths = map[string][]string{}
	}
	r.auths[path] = append(r.auths[path], auth)
}

func (r *recorded) get(path string) []string {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.auths[path]
}

func tlsServer(rec *recorded) *httptest.Server {
	return httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		rec.add(r.URL.Path, r.Header.Get("Authorization"))
		if r.URL.Path == "/ext/v1/agent/chart" {
			_, _ = w.Write([]byte("the-chart"))
			return
		}
		_, _ = w.Write([]byte("ok"))
	}))
}

func port(s *httptest.Server) string {
	_, p, _ := net.SplitHostPort(strings.TrimPrefix(s.URL, "https://"))
	return p
}

// roots stands the test servers' certificate in for the system's CA bundle.
func roots(t *testing.T, s *httptest.Server) string {
	t.Helper()
	file := filepath.Join(t.TempDir(), "roots.pem")
	require.NoError(t, os.WriteFile(file, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: s.Certificate().Raw}), 0o644))
	return file
}

// toLoopback resolves the tests' hostnames to the servers listening on loopback.
func toLoopback(ctx context.Context, network, addr string) (net.Conn, error) {
	_, p, _ := net.SplitHostPort(addr)
	return (&net.Dialer{}).DialContext(ctx, network, net.JoinHostPort("127.0.0.1", p))
}

func clearProxyEnv(t *testing.T) {
	for _, name := range []string{"HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "NO_PROXY", "no_proxy", "ALL_PROXY", "all_proxy", "SSL_CERT_FILE"} {
		t.Setenv(name, "")
	}
}

func runProvider(t *testing.T, env []string, consoleURL, otherURL string) string {
	t.Helper()
	cmd := exec.Command(os.Args[0], "-test.run=^TestFakeProvider$", "-test.v")
	cmd.Env = append([]string{"FAKE_PROVIDER=1", "HOME=" + t.TempDir(), "PATH=" + os.Getenv("PATH"),
		"PLURAL_CONSOLE_URL=" + consoleURL, "PLURAL_ACCESS_TOKEN=" + Placeholder, "OTHER_URL=" + otherURL}, env...)
	out, err := cmd.CombinedOutput()
	require.NoError(t, err, string(out))
	return string(out)
}

// startProxy starts a proxy, configured by opts before it serves anything.
func startProxy(t *testing.T, consoleURL string, opts ...func(*Proxy)) *Proxy {
	t.Helper()
	var (
		mu      sync.Mutex
		counter int
	)
	actor := TokenFunc(func(context.Context) (string, error) {
		mu.Lock()
		defer mu.Unlock()
		counter++
		return fmt.Sprintf("actor-%d", counter), nil
	})
	proxy, err := NewProxy(consoleURL, StaticToken("run-token"), actor)
	require.NoError(t, err)
	for _, opt := range opts {
		opt(proxy)
	}
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	require.NoError(t, proxy.Start(ctx))
	return proxy
}

func TestInterceptStandsInForTheConsoleWithoutChangingItsURL(t *testing.T) {
	clearProxyEnv(t)
	consoleRec, otherRec := &recorded{}, &recorded{}
	console, other := tlsServer(consoleRec), tlsServer(otherRec)
	defer console.Close()
	defer other.Close()

	prior := systemRootBundles
	systemRootBundles = []string{roots(t, console)}
	defer func() { systemRootBundles = prior }()

	consoleURL := "https://" + consoleHost + ":" + port(console)
	proxy := startProxy(t, consoleURL+"/ext/gql", toConsole(console), func(p *Proxy) { p.dial = toLoopback })

	env, ok := proxy.Intercept(nil, consoleURL+"/gql", consoleURL+"/ext/gql")
	require.True(t, ok)

	out := runProvider(t, env, consoleURL, "https://"+consoleHost+":"+port(other))

	// the provider called the console's own url, and the console got a real token, not the placeholder
	assert.Contains(t, out, "gql: 200 ok")
	assert.Equal(t, []string{"Token actor-1"}, consoleRec.get("/gql"))
	// the agent chart came from the console, at the url the provider built from its console url
	assert.Contains(t, out, "chart: 200 the-chart")
	assert.Equal(t, []string{""}, consoleRec.get("/ext/v1/agent/chart"), "no credential is added where there was none")
	// and anything else went through a tunnel the proxy can't see into, credential untouched
	assert.Contains(t, out, "other: 200")
	assert.Equal(t, []string{"Bearer someone-elses"}, otherRec.get("/thing"))
	assert.Empty(t, consoleRec.get("/thing"))
}

// upstreamProxy is a proxy of the run's own, which records what it was asked to connect to.
type upstreamProxy struct {
	*httptest.Server
	mu        sync.Mutex
	connected []string
	auth      []string
}

func newUpstreamProxy(t *testing.T) *upstreamProxy {
	up := &upstreamProxy{}
	up.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodConnect {
			http.Error(w, "connect only", http.StatusMethodNotAllowed)
			return
		}
		up.mu.Lock()
		up.connected = append(up.connected, r.Host)
		up.auth = append(up.auth, r.Header.Get("Proxy-Authorization"))
		up.mu.Unlock()

		target, err := toLoopback(r.Context(), "tcp", r.Host)
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadGateway)
			return
		}
		conn, buf, err := w.(http.Hijacker).Hijack()
		if err != nil {
			return
		}
		_, _ = conn.Write([]byte("HTTP/1.1 200 Connection Established\r\n\r\n"))
		tunnel(withBuffered(conn, buf), target)
	}))
	t.Cleanup(up.Close)
	return up
}

func (u *upstreamProxy) hosts() []string {
	u.mu.Lock()
	defer u.mu.Unlock()
	return append([]string{}, u.connected...)
}

func TestInterceptChainsToTheRunsOwnProxyAndTrust(t *testing.T) {
	clearProxyEnv(t)
	consoleRec, otherRec, bypassRec := &recorded{}, &recorded{}, &recorded{}
	console, other, bypass := tlsServer(consoleRec), tlsServer(otherRec), tlsServer(bypassRec)
	defer console.Close()
	defer other.Close()
	defer bypass.Close()
	upstream := newUpstreamProxy(t)

	// the system's roots don't vouch for the test servers, the run's own bundle does
	prior := systemRootBundles
	systemRootBundles = []string{filepath.Join(t.TempDir(), "none.pem")}
	require.NoError(t, os.WriteFile(systemRootBundles[0], []byte("not a cert"), 0o644))
	defer func() { systemRootBundles = prior }()

	consoleURL := "https://" + consoleHost + ":" + port(console)
	proxy := startProxy(t, consoleURL+"/ext/gql", func(p *Proxy) { p.dial = toLoopback })

	upstreamURL := strings.Replace(upstream.URL, "http://", "http://user:secret@", 1)
	runEnv := []string{
		"HTTPS_PROXY=" + upstreamURL,
		"NO_PROXY=bypass.example.com",
		"SSL_CERT_FILE=" + roots(t, console),
	}
	env, ok := proxy.Intercept(runEnv, consoleURL+"/gql")
	require.True(t, ok)

	// the run's tools are pointed at the proxy, which chains to theirs
	assert.Contains(t, env, "HTTPS_PROXY="+proxy.URL())
	out := runProvider(t, env, consoleURL, "https://"+consoleHost+":"+port(other))
	assert.Contains(t, out, "gql: 200 ok")
	assert.Contains(t, out, "chart: 200 the-chart")
	assert.Contains(t, out, "other: 200")
	assert.Equal(t, []string{"Token actor-1"}, consoleRec.get("/gql"))
	assert.Equal(t, []string{"Bearer someone-elses"}, otherRec.get("/thing"))

	// both the console and the other host were reached through the run's proxy, with its credentials
	hosts := upstream.hosts()
	assert.Contains(t, hosts, consoleHost+":"+port(console))
	assert.Contains(t, hosts, consoleHost+":"+port(other))
	for _, auth := range upstream.auth {
		assert.Equal(t, "Basic dXNlcjpzZWNyZXQ=", auth)
	}

	// and a host the run excluded from its proxy is reached directly
	before := len(upstream.hosts())
	out = runProvider(t, env, consoleURL, "https://bypass.example.com:"+port(bypass))
	assert.Contains(t, out, "other: 200")
	assert.Equal(t, []string{"Bearer someone-elses"}, bypassRec.get("/thing"))
	for _, host := range upstream.hosts()[before:] {
		assert.NotContains(t, host, "bypass.example.com")
	}
}

func TestInterceptCAOnlyVouchesForTheConsole(t *testing.T) {
	in, err := newInterception([]string{"https://console.example.com/gql"})
	require.NoError(t, err)

	assert.True(t, in.ca.IsCA)
	assert.Equal(t, []string{"console.example.com"}, in.ca.PermittedDNSDomains)
	assert.True(t, in.ca.PermittedDNSDomainsCritical)

	// a certificate the CA makes for the console verifies, one for anything else can't be made to
	cert, err := in.certificate("console.example.com")
	require.NoError(t, err)
	pool := x509Pool(in)
	leaf, err := parseLeaf(cert)
	require.NoError(t, err)
	_, err = leaf.Verify(verifyOptions(pool, "console.example.com"))
	require.NoError(t, err)

	forged, err := in.certificate("github.com")
	require.NoError(t, err)
	leaf, err = parseLeaf(forged)
	require.NoError(t, err)
	_, err = leaf.Verify(verifyOptions(pool, "github.com"))
	require.Error(t, err, "name constraints keep the run's CA from vouching for anything but the console")
}

func TestInterceptRefusesSocksProxies(t *testing.T) {
	clearProxyEnv(t)
	proxy := startProxy(t, "https://console.example.com/ext/gql")
	_, ok := proxy.Intercept([]string{"ALL_PROXY=socks5://somewhere:1080"}, "https://console.example.com/gql")
	assert.False(t, ok, "tools are then given the console's url and a real token")
}

func TestPlaceholderIsTheOnlyCredentialReplaced(t *testing.T) {
	for _, tc := range []struct{ in, want string }{
		{"Token " + Placeholder, "Token real"},
		{"Bearer " + Placeholder, "Bearer real"},
		{"Token someone-elses", "Token someone-elses"},
		{"", ""},
	} {
		r, _ := http.NewRequest(http.MethodGet, "https://console.example.com/gql", nil)
		if tc.in != "" {
			r.Header.Set("Authorization", tc.in)
		}
		if hasPlaceholder(r) {
			swapPlaceholder(r, "real")
		}
		assert.Equal(t, tc.want, r.Header.Get("Authorization"), tc.in)
	}

	r, _ := http.NewRequest(http.MethodGet, "https://console.example.com/ext/v1/states/terraform/s", nil)
	r.SetBasicAuth("harness", Placeholder)
	require.True(t, hasPlaceholder(r))
	swapPlaceholder(r, "real")
	user, pass, _ := r.BasicAuth()
	assert.Equal(t, "harness", user)
	assert.Equal(t, "real", pass)
}

func x509Pool(in *interception) *x509.CertPool {
	pool := x509.NewCertPool()
	pool.AddCert(in.ca)
	return pool
}

func parseLeaf(cert *tls.Certificate) (*x509.Certificate, error) {
	return x509.ParseCertificate(cert.Certificate[0])
}

func verifyOptions(pool *x509.CertPool, name string) x509.VerifyOptions {
	return x509.VerifyOptions{Roots: pool, DNSName: name, KeyUsages: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
}

// a half close is passed on both ways.  The client sends the start of what it tunnels with its CONNECT, so the proxy holds
// it buffered and wraps the client's connection: the server says all it has and half closes, and the client, which reads
// until it sees that end, still has more to send after it.
func TestTunnelPassesOnAHalfClose(t *testing.T) {
	clearProxyEnv(t)
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	require.NoError(t, err)
	defer listener.Close()
	received := make(chan string, 1)
	go func() {
		conn, err := listener.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		_, _ = conn.Write([]byte("greetings"))
		_ = conn.(*net.TCPConn).CloseWrite()
		read, _ := io.ReadAll(conn)
		received <- string(read)
	}()

	proxy := startProxy(t, "https://console.example.com/ext/gql")
	conn, err := net.Dial("tcp", strings.TrimPrefix(proxy.URL(), "http://"))
	require.NoError(t, err)
	defer conn.Close()

	target := listener.Addr().String()
	_, err = fmt.Fprintf(conn, "CONNECT %s HTTP/1.1\r\nHost: %s\r\n\r\nhello ", target, target)
	require.NoError(t, err)

	// the server's end, which only arrives if the proxy passed its half close on to the wrapped connection
	require.NoError(t, conn.SetReadDeadline(time.Now().Add(5*time.Second)))
	reply, err := io.ReadAll(conn)
	require.NoError(t, err, "the server's half close was never passed on")
	assert.True(t, strings.HasSuffix(string(reply), "greetings"), string(reply))

	// and the connection is still open the other way
	_, err = conn.Write([]byte("there"))
	require.NoError(t, err)
	require.NoError(t, conn.(*net.TCPConn).CloseWrite())
	select {
	case got := <-received:
		assert.Equal(t, "hello there", got)
	case <-time.After(5 * time.Second):
		t.Fatal("the server never saw the client's end")
	}
}

// an intercepted connection left open with no request on it is closed, rather than held for as long as the tool likes
func TestInterceptedConnectionsIdleOut(t *testing.T) {
	clearProxyEnv(t)
	prior := interceptIdleTimeout
	interceptIdleTimeout = 100 * time.Millisecond
	defer func() { interceptIdleTimeout = prior }()

	console := tlsServer(&recorded{})
	defer console.Close()
	priorRoots := systemRootBundles
	systemRootBundles = []string{roots(t, console)}
	defer func() { systemRootBundles = priorRoots }()

	consoleURL := "https://" + consoleHost + ":" + port(console)
	proxy := startProxy(t, consoleURL+"/ext/gql", toConsole(console))
	_, ok := proxy.Intercept(nil, consoleURL+"/gql")
	require.True(t, ok)

	raw, err := net.Dial("tcp", strings.TrimPrefix(proxy.URL(), "http://"))
	require.NoError(t, err)
	defer raw.Close()
	host := consoleHost + ":" + port(console)
	_, err = fmt.Fprintf(raw, "CONNECT %s HTTP/1.1\r\nHost: %s\r\n\r\n", host, host)
	require.NoError(t, err)
	reader := bufio.NewReader(raw)
	resp, err := http.ReadResponse(reader, &http.Request{Method: http.MethodConnect})
	require.NoError(t, err)
	require.Equal(t, http.StatusOK, resp.StatusCode)

	conn := tls.Client(raw, &tls.Config{ServerName: consoleHost, RootCAs: x509Pool(proxy.intercepting())})
	require.NoError(t, conn.Handshake())

	// one request, kept alive
	_, err = fmt.Fprintf(conn, "GET /gql HTTP/1.1\r\nHost: %s\r\nAuthorization: Token %s\r\n\r\n", consoleHost, Placeholder)
	require.NoError(t, err)
	got, err := http.ReadResponse(bufio.NewReader(conn), nil)
	require.NoError(t, err)
	_, _ = io.ReadAll(got.Body)
	_ = got.Body.Close()
	require.Equal(t, http.StatusOK, got.StatusCode)

	// then nothing, until the proxy hangs up
	require.NoError(t, conn.SetReadDeadline(time.Now().Add(3*time.Second)))
	_, err = conn.Read(make([]byte, 1))
	require.Error(t, err)
	var netErr net.Error
	if errors.As(err, &netErr) {
		require.False(t, netErr.Timeout(), "the proxy should have closed the idle connection well before this")
	}
}

// toConsole has the proxy reach the tests' console, whose certificate it trusts, at the name the tools use.
func toConsole(console *httptest.Server) func(*Proxy) {
	return func(p *Proxy) {
		transport := console.Client().Transport.(*http.Transport).Clone()
		transport.DialContext = toLoopback
		p.transport = transport
	}
}

// a client which sends all it has with its CONNECT and half closes straight away, before the tunnel is even open, still
// gets one: the server cancels the request's context when it sees that half close, so the dial mustn't depend on it
func TestTunnelOpensWhenTheClientHalfClosesStraightAway(t *testing.T) {
	clearProxyEnv(t)
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	require.NoError(t, err)
	defer listener.Close()
	go func() {
		conn, err := listener.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		read, _ := io.ReadAll(conn)
		_, _ = fmt.Fprintf(conn, "got %d bytes", len(read))
	}()

	proxy := startProxy(t, "https://console.example.com/ext/gql")
	conn, err := net.Dial("tcp", strings.TrimPrefix(proxy.URL(), "http://"))
	require.NoError(t, err)
	defer conn.Close()

	target := listener.Addr().String()
	_, err = fmt.Fprintf(conn, "CONNECT %s HTTP/1.1\r\nHost: %s\r\n\r\nhello there", target, target)
	require.NoError(t, err)
	require.NoError(t, conn.(*net.TCPConn).CloseWrite())

	require.NoError(t, conn.SetReadDeadline(time.Now().Add(5*time.Second)))
	reply, err := io.ReadAll(conn)
	require.NoError(t, err)
	assert.Contains(t, string(reply), "200 Connection Established")
	assert.True(t, strings.HasSuffix(string(reply), "got 11 bytes"), string(reply))
}
