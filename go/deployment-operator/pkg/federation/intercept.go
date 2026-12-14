package federation

import (
	"bufio"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"golang.org/x/net/http/httpproxy"
)

// systemRootBundles are where distributions keep their CA bundle, the first which exists being the one extended.
var systemRootBundles = []string{
	"/etc/ssl/certs/ca-certificates.crt", // debian, ubuntu, alpine
	"/etc/pki/tls/certs/ca-bundle.crt",   // fedora, rhel
	"/etc/ssl/ca-bundle.pem",             // opensuse
	"/etc/ssl/cert.pem",                  // alpine, macos
	"/etc/pki/tls/cacert.pem",
}

// interception lets the proxy stand in for the console's own hosts, as an https forward proxy.
//
// Tools are told the console's real url, which they may pass on (the plural terraform provider installs the operator of
// a cluster it creates with it, and downloads its chart from it), and reach it through the proxy with HTTPS_PROXY.  The
// proxy terminates tls for the console's hosts alone, with a certificate from a CA made for this run, which the tools
// trust through SSL_CERT_FILE, so it can swap the placeholder credential they were given for a current token.  Every
// other host is a tunnel the proxy can't see into.
//
// The CA's key never leaves memory, and the CA is name constrained to the console's hosts, so it can't vouch for anything
// else even to the tools which trust it.
type interception struct {
	hosts map[string]bool // host:port
	names []string
	ca    *x509.Certificate
	key   *ecdsa.PrivateKey

	// upstream is the run's own proxy configuration, which everything the proxy sends on follows
	upstream func(*url.URL) (*url.URL, error)
	// roots are the CA bundle the run trusts, its own SSL_CERT_FILE if it set one, the system's otherwise
	roots []byte

	mu    sync.Mutex
	certs map[string]*tls.Certificate
}

func newInterception(rawURLs []string) (*interception, error) {
	in := &interception{hosts: map[string]bool{}, certs: map[string]*tls.Certificate{}}
	seen := map[string]bool{}
	for _, raw := range rawURLs {
		u, err := url.Parse(raw)
		if err != nil || u.Hostname() == "" {
			continue
		}
		in.hosts[hostPort(u)] = true
		if !seen[u.Hostname()] {
			seen[u.Hostname()] = true
			in.names = append(in.names, u.Hostname())
		}
	}
	if len(in.names) == 0 {
		return nil, errors.New("no console host to intercept")
	}

	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return nil, err
	}
	template := &x509.Certificate{
		SerialNumber:                serial(),
		Subject:                     pkix.Name{CommonName: "plural stack run console proxy"},
		NotBefore:                   time.Now().Add(-time.Hour),
		NotAfter:                    time.Now().Add(24 * time.Hour),
		KeyUsage:                    x509.KeyUsageCertSign | x509.KeyUsageDigitalSignature,
		BasicConstraintsValid:       true,
		IsCA:                        true,
		MaxPathLenZero:              true,
		PermittedDNSDomainsCritical: true,
	}
	for _, name := range in.names {
		if ip := net.ParseIP(name); ip != nil {
			template.PermittedIPRanges = append(template.PermittedIPRanges, single(ip))
		} else {
			template.PermittedDNSDomains = append(template.PermittedDNSDomains, name)
		}
	}
	der, err := x509.CreateCertificate(rand.Reader, template, template, &key.PublicKey, key)
	if err != nil {
		return nil, err
	}
	ca, err := x509.ParseCertificate(der)
	if err != nil {
		return nil, err
	}
	in.ca, in.key = ca, key
	return in, nil
}

func (in *interception) caPEM() []byte {
	return pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: in.ca.Raw})
}

func (in *interception) intercepts(hostport string) bool { return in.hosts[hostport] }

// certificate is the console host's certificate a tool is shown, made on first use.
func (in *interception) certificate(host string) (*tls.Certificate, error) {
	in.mu.Lock()
	defer in.mu.Unlock()
	if cert, ok := in.certs[host]; ok {
		return cert, nil
	}

	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return nil, err
	}
	template := &x509.Certificate{
		SerialNumber: serial(),
		Subject:      pkix.Name{CommonName: host},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(24 * time.Hour),
		KeyUsage:     x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	if ip := net.ParseIP(host); ip != nil {
		template.IPAddresses = []net.IP{ip}
	} else {
		template.DNSNames = []string{host}
	}
	der, err := x509.CreateCertificate(rand.Reader, template, in.ca, &key.PublicKey, in.key)
	if err != nil {
		return nil, err
	}
	cert := &tls.Certificate{Certificate: [][]byte{der, in.ca.Raw}, PrivateKey: key}
	in.certs[host] = cert
	return cert, nil
}

// trustFiles writes what tools need to trust the proxy: the CA alone, and the system's roots with it, the latter being what
// SSL_CERT_FILE replaces the roots with.
func (in *interception) trustFiles(dir string) (bundle, ca string, err error) {
	roots := in.roots

	ca = filepath.Join(dir, "console-proxy-ca.pem")
	if err := os.WriteFile(ca, in.caPEM(), 0o644); err != nil {
		return "", "", err
	}
	bundle = filepath.Join(dir, "ca-bundle.pem")
	content := append(append(roots, '\n'), in.caPEM()...)
	if err := os.WriteFile(bundle, content, 0o644); err != nil {
		return "", "", err
	}
	return bundle, ca, nil
}

func systemRoots() ([]byte, error) {
	for _, path := range systemRootBundles {
		if content, err := os.ReadFile(path); err == nil && len(content) > 0 {
			return content, nil
		}
	}
	return nil, errors.New("no system CA bundle to extend")
}

// Intercept has the proxy stand in for the hosts of the console urls given, as an https forward proxy (see interception),
// and returns the environment pointing a tool at it.  env is the run's own environment: a proxy it configures (HTTPS_PROXY,
// HTTP_PROXY and NO_PROXY) becomes the one the proxy sends everything on through, and a CA bundle it sets (SSL_CERT_FILE) is
// what it trusts, and what the tools are told to with the proxy's CA added.  It is false if it can't, and tools should then
// be given the console's url and a real token as they are.
func (p *Proxy) Intercept(env []string, consoleURLs ...string) ([]string, bool) {
	p.interceptOnce.Do(func() {
		in, err := newInterception(consoleURLs)
		if err != nil {
			p.interceptErr = err
			return
		}

		settings := proxySettings(env)
		if settings.all != "" {
			// socks isn't something the proxy can chain to
			p.interceptErr = errors.New("the run uses ALL_PROXY, which the console proxy can't chain to")
			return
		}
		in.upstream = settings.config.ProxyFunc()
		if in.roots, err = rootsFor(settings.certFile); err != nil {
			p.interceptErr = err
			return
		}
		transport, err := upstreamTransport(in.upstream, settings.certFile, in.roots)
		if err != nil {
			p.interceptErr = err
			return
		}

		dir, err := os.MkdirTemp("", "console-proxy-")
		if err != nil {
			p.interceptErr = err
			return
		}
		bundle, ca, err := in.trustFiles(dir)
		if err != nil {
			p.interceptErr = err
			return
		}

		p.mu.Lock()
		p.interception = in
		if p.transport == nil {
			p.transport = transport
		}
		p.mu.Unlock()
		p.interceptEnv = interceptEnv(p.URL(), bundle, ca)
	})
	if p.interceptErr != nil || p.intercepting() == nil {
		return nil, false
	}
	return p.interceptEnv, true
}

type runProxySettings struct {
	config   httpproxy.Config
	all      string
	certFile string
}

// proxySettings reads the run's proxy and trust configuration, its own environment winning over the harness's.
func proxySettings(env []string) runProxySettings {
	lookup := func(names ...string) string {
		for _, name := range names {
			for i := len(env) - 1; i >= 0; i-- {
				if k, v, ok := strings.Cut(env[i], "="); ok && k == name && v != "" {
					return v
				}
			}
		}
		return firstEnv(names...)
	}

	return runProxySettings{
		config: httpproxy.Config{
			HTTPProxy:  lookup("HTTP_PROXY", "http_proxy"),
			HTTPSProxy: lookup("HTTPS_PROXY", "https_proxy"),
			NoProxy:    lookup("NO_PROXY", "no_proxy"),
		},
		all:      lookup("ALL_PROXY", "all_proxy"),
		certFile: lookup("SSL_CERT_FILE"),
	}
}

func rootsFor(certFile string) ([]byte, error) {
	if certFile == "" {
		return systemRoots()
	}
	content, err := os.ReadFile(certFile)
	if err != nil {
		return nil, fmt.Errorf("could not read the run's SSL_CERT_FILE: %w", err)
	}
	return content, nil
}

// upstreamTransport is how the proxy sends what it forwards on: through the run's own proxy, trusting what the run does.
func upstreamTransport(proxy func(*url.URL) (*url.URL, error), certFile string, roots []byte) (*http.Transport, error) {
	transport := http.DefaultTransport.(*http.Transport).Clone()
	transport.Proxy = func(r *http.Request) (*url.URL, error) { return proxy(r.URL) }
	if certFile != "" {
		pool := x509.NewCertPool()
		if !pool.AppendCertsFromPEM(roots) {
			return nil, errors.New("the run's SSL_CERT_FILE holds no certificates")
		}
		transport.TLSClientConfig = &tls.Config{RootCAs: pool, MinVersion: tls.VersionTLS12}
	}
	return transport, nil
}

// interceptEnv points a tool at the proxy for everything, a proxy of the run's own included, which the proxy chains to,
// so that whatever the run reaches the console by, the proxy can supply the credential.  Only loopback is left out.
func interceptEnv(proxyURL, bundle, ca string) []string {
	noProxy := "127.0.0.1,localhost,::1"
	return []string{
		"HTTPS_PROXY=" + proxyURL,
		"https_proxy=" + proxyURL,
		"HTTP_PROXY=" + proxyURL,
		"http_proxy=" + proxyURL,
		"NO_PROXY=" + noProxy,
		"no_proxy=" + noProxy,
		"SSL_CERT_FILE=" + bundle,
		"NODE_EXTRA_CA_CERTS=" + ca,
	}
}

func firstEnv(names ...string) string {
	for _, name := range names {
		if v := os.Getenv(name); v != "" {
			return v
		}
	}
	return ""
}

// serveForward handles a request made to the proxy as a forward proxy: a CONNECT, or a plain http request in absolute form.
func (p *Proxy) serveForward(w http.ResponseWriter, r *http.Request) {
	if r.Method == http.MethodConnect {
		p.serveConnect(w, r)
		return
	}

	// plain http, to a console served over it or anything else
	target := &url.URL{Scheme: r.URL.Scheme, Host: r.URL.Host}
	if in := p.intercepting(); in != nil && in.intercepts(hostPort(r.URL)) {
		p.forward(w, r, target)
		return
	}
	p.passThrough(w, r, target)
}

func (p *Proxy) serveConnect(w http.ResponseWriter, r *http.Request) {
	host := r.Host
	if _, _, err := net.SplitHostPort(host); err != nil {
		host = net.JoinHostPort(host, "443")
	}

	hijacker, ok := w.(http.Hijacker)
	if !ok {
		http.Error(w, "proxy can't tunnel", http.StatusInternalServerError)
		return
	}

	in := p.intercepting()
	intercept := in != nil && in.intercepts(host)
	var upstream net.Conn
	if !intercept {
		// not the request's context, which the server cancels when it sees the client half close, which a client sending
		// all it has with its CONNECT may well do before the tunnel is even open.  The dial has a timeout of its own
		conn, err := p.dialTunnel(context.WithoutCancel(r.Context()), host)
		if err != nil {
			http.Error(w, fmt.Sprintf("could not reach %s: %v", host, err), http.StatusBadGateway)
			return
		}
		upstream = conn
	}

	client, buffered, err := hijacker.Hijack()
	if err != nil {
		if upstream != nil {
			_ = upstream.Close()
		}
		return
	}
	if _, err := client.Write([]byte("HTTP/1.1 200 Connection Established\r\n\r\n")); err != nil {
		_ = client.Close()
		if upstream != nil {
			_ = upstream.Close()
		}
		return
	}

	if !intercept {
		tunnel(withBuffered(client, buffered), upstream)
		return
	}

	hostname, _, _ := net.SplitHostPort(host)
	tlsConn := tls.Server(withBuffered(client, buffered), &tls.Config{
		MinVersion: tls.VersionTLS12,
		NextProtos: []string{"http/1.1"},
		GetCertificate: func(*tls.ClientHelloInfo) (*tls.Certificate, error) {
			return in.certificate(hostname)
		},
	})
	target := &url.URL{Scheme: "https", Host: host}
	server := &http.Server{
		Handler:           http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { p.forward(w, r, target) }),
		ReadHeaderTimeout: 30 * time.Second,
		// a tool holding a kept alive connection open without using it doesn't hold this forever
		IdleTimeout: interceptIdleTimeout,
	}
	_ = server.Serve(newSingleConnListener(tlsConn))
}

// forward sends a request for one of the console's hosts on, with the placeholder credential swapped for a current token.
func (p *Proxy) forward(w http.ResponseWriter, r *http.Request, target *url.URL) {
	out := r.Clone(r.Context())
	if hasPlaceholder(r) {
		token, err := p.sourceFor(r.URL.Path).Token(r.Context())
		if err != nil {
			http.Error(w, fmt.Sprintf("could not get a console token: %v", err), http.StatusBadGateway)
			return
		}
		swapPlaceholder(out, token)
	}

	(&httputil.ReverseProxy{
		Rewrite: func(pr *httputil.ProxyRequest) {
			pr.SetURL(target)
			pr.Out.Host = target.Host
			// what the tool sent, not the proxy's own addition
			pr.Out.Header["X-Forwarded-For"] = pr.In.Header["X-Forwarded-For"]
		},
		Transport:    p.upstreamTransport(),
		ErrorHandler: errorHandler,
	}).ServeHTTP(w, out)
}

// passThrough sends a plain http request for any other host on as it is.
func (p *Proxy) passThrough(w http.ResponseWriter, r *http.Request, target *url.URL) {
	(&httputil.ReverseProxy{
		Rewrite: func(pr *httputil.ProxyRequest) {
			pr.SetURL(target)
			pr.Out.Host = r.Host
			pr.Out.Header["X-Forwarded-For"] = pr.In.Header["X-Forwarded-For"]
		},
		Transport:    p.upstreamTransport(),
		ErrorHandler: errorHandler,
	}).ServeHTTP(w, r)
}

// intercepting is the interception the proxy is doing, if it is.
func (p *Proxy) intercepting() *interception {
	p.mu.RLock()
	defer p.mu.RUnlock()
	return p.interception
}

func (p *Proxy) upstreamTransport() http.RoundTripper {
	p.mu.RLock()
	defer p.mu.RUnlock()
	if p.transport != nil {
		return p.transport
	}
	return http.DefaultTransport
}

func hasPlaceholder(r *http.Request) bool {
	if _, pass, ok := r.BasicAuth(); ok {
		return pass == Placeholder
	}
	_, cred, _ := strings.Cut(r.Header.Get("Authorization"), " ")
	return cred == Placeholder
}

// swapPlaceholder replaces the placeholder credential of a request with token, in whatever scheme it was sent.
func swapPlaceholder(r *http.Request, token string) {
	if user, pass, ok := r.BasicAuth(); ok && pass == Placeholder {
		r.SetBasicAuth(user, token)
		return
	}
	scheme, cred, _ := strings.Cut(r.Header.Get("Authorization"), " ")
	if cred == Placeholder {
		r.Header.Set("Authorization", scheme+" "+token)
	}
}

// dialTunnel opens a connection to host for a tool's CONNECT: directly, or through the run's own proxy if it has one which
// host isn't excluded from.
func (p *Proxy) dialTunnel(ctx context.Context, host string) (net.Conn, error) {
	dialer := &net.Dialer{Timeout: 30 * time.Second}

	var upstream *url.URL
	if in := p.intercepting(); in != nil && in.upstream != nil {
		u, err := in.upstream(&url.URL{Scheme: "https", Host: host})
		if err != nil {
			return nil, err
		}
		upstream = u
	}
	if upstream == nil {
		if p.dial != nil {
			return p.dial(ctx, "tcp", host)
		}
		return dialer.DialContext(ctx, "tcp", host)
	}

	proxyHost := hostPort(upstream)
	conn, err := dialer.DialContext(ctx, "tcp", proxyHost)
	if err != nil {
		return nil, err
	}
	if upstream.Scheme == "https" {
		tlsConn := tls.Client(conn, &tls.Config{ServerName: upstream.Hostname(), MinVersion: tls.VersionTLS12, RootCAs: p.upstreamRoots()})
		if err := tlsConn.HandshakeContext(ctx); err != nil {
			_ = conn.Close()
			return nil, err
		}
		conn = tlsConn
	}

	req := &http.Request{Method: http.MethodConnect, URL: &url.URL{Opaque: host}, Host: host, Header: http.Header{}}
	if upstream.User != nil {
		password, _ := upstream.User.Password()
		auth := base64.StdEncoding.EncodeToString([]byte(upstream.User.Username() + ":" + password))
		req.Header.Set("Proxy-Authorization", "Basic "+auth)
	}
	if err := req.Write(conn); err != nil {
		_ = conn.Close()
		return nil, err
	}
	reader := bufio.NewReader(conn)
	resp, err := http.ReadResponse(reader, req)
	if err != nil {
		_ = conn.Close()
		return nil, err
	}
	_ = resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		_ = conn.Close()
		return nil, fmt.Errorf("the run's proxy refused to connect to %s: %s", host, resp.Status)
	}
	if reader.Buffered() > 0 {
		return &bufferedConn{Conn: conn, r: reader}, nil
	}
	return conn, nil
}

func (p *Proxy) upstreamRoots() *x509.CertPool {
	if t, ok := p.upstreamTransport().(*http.Transport); ok && t.TLSClientConfig != nil {
		return t.TLSClientConfig.RootCAs
	}
	return nil
}

func tunnel(client, upstream net.Conn) {
	done := make(chan struct{}, 2)
	pipe := func(dst, src net.Conn) {
		_, _ = io.Copy(dst, src)
		if c, ok := dst.(interface{ CloseWrite() error }); ok {
			_ = c.CloseWrite()
		}
		done <- struct{}{}
	}
	go pipe(upstream, client)
	go pipe(client, upstream)
	<-done
	<-done
	_ = client.Close()
	_ = upstream.Close()
}

func hostPort(u *url.URL) string {
	if u.Port() != "" {
		return u.Host
	}
	port := "443"
	if u.Scheme == "http" {
		port = "80"
	}
	return net.JoinHostPort(u.Hostname(), port)
}

func serial() *big.Int {
	n, _ := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 127))
	return n
}

func single(ip net.IP) *net.IPNet {
	if v4 := ip.To4(); v4 != nil {
		return &net.IPNet{IP: v4, Mask: net.CIDRMask(32, 32)}
	}
	return &net.IPNet{IP: ip, Mask: net.CIDRMask(128, 128)}
}

// interceptIdleTimeout is how long an intercepted connection is kept with no request on it, as long as go's own clients keep
// idle connections.
var interceptIdleTimeout = 90 * time.Second

// bufferedConn is a hijacked connection with whatever the server had already read off it.
type bufferedConn struct {
	net.Conn
	r *bufio.Reader
}

func (c *bufferedConn) Read(b []byte) (int, error) { return c.r.Read(b) }

// CloseWrite passes a half close on to the connection underneath, which wrapping it would otherwise hide.
func (c *bufferedConn) CloseWrite() error {
	if cw, ok := c.Conn.(interface{ CloseWrite() error }); ok {
		return cw.CloseWrite()
	}
	return nil
}

func withBuffered(conn net.Conn, rw *bufio.ReadWriter) net.Conn {
	if rw != nil && rw.Reader.Buffered() > 0 {
		return &bufferedConn{Conn: conn, r: rw.Reader}
	}
	return conn
}

// singleConnListener serves one connection, then reports itself closed once that connection is.
type singleConnListener struct {
	conn net.Conn
	once sync.Once
	done chan struct{}
}

func newSingleConnListener(conn net.Conn) *singleConnListener {
	return &singleConnListener{conn: conn, done: make(chan struct{})}
}

func (l *singleConnListener) Accept() (net.Conn, error) {
	var conn net.Conn
	l.once.Do(func() { conn = &notifyConn{Conn: l.conn, done: l.done} })
	if conn != nil {
		return conn, nil
	}
	<-l.done
	return nil, net.ErrClosed
}

func (l *singleConnListener) Close() error   { return nil }
func (l *singleConnListener) Addr() net.Addr { return l.conn.LocalAddr() }

type notifyConn struct {
	net.Conn
	done chan struct{}
	once sync.Once
}

func (c *notifyConn) Close() error {
	c.once.Do(func() { close(c.done) })
	return c.Conn.Close()
}
