package federation

import (
	"context"
	"crypto/ecdsa"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/go-jose/go-jose/v4"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

type memStore struct {
	mu        sync.Mutex
	st        state
	failSaves int
}

func (m *memStore) Load(context.Context) (*state, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	cp := m.st
	return &cp, nil
}

func (m *memStore) Save(_ context.Context, st *state) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.failSaves > 0 {
		m.failSaves--
		return assert.AnError
	}
	m.st = *st
	return nil
}

type staticJWKS struct {
	mu   sync.Mutex
	kids []string
}

func (s *staticJWKS) set(kids ...string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.kids = kids
}

func (s *staticJWKS) Fetch(context.Context) ([]byte, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	keys := make([]map[string]string, 0, len(s.kids))
	for _, kid := range s.kids {
		keys = append(keys, map[string]string{"kid": kid, "kty": "EC", "crv": "P-256", "x": "x", "y": "y"})
	}
	return json.Marshal(map[string]any{"keys": keys})
}

// fakeConsole implements the console's side of the federation protocol closely enough to exercise the operator.
type fakeConsole struct {
	t  *testing.T
	mu sync.Mutex

	deployToken string
	registered  bool
	lease       string
	generation  int64
	digest      string
	current     *ecdsa.PublicKey
	previous    *ecdsa.PublicKey
	exchanges   int
	publishes   int

	// drops the response of the next publish after applying it, a lost response
	dropNextPublish bool
	workloads       map[string]WorkloadIdentity
}

// view is a consistent copy of the fake console's state, read under its lock since requests are served concurrently
type consoleView struct {
	registered bool
	generation int64
	digest     string
	current    *ecdsa.PublicKey
	previous   *ecdsa.PublicKey
	exchanges  int
	publishes  int
}

func (f *fakeConsole) view() consoleView {
	f.mu.Lock()
	defer f.mu.Unlock()
	return consoleView{f.registered, f.generation, f.digest, f.current, f.previous, f.exchanges, f.publishes}
}

func (f *fakeConsole) set(fn func(*fakeConsole)) {
	f.mu.Lock()
	defer f.mu.Unlock()
	fn(f)
}

func (f *fakeConsole) handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/ext/v1/federation/bootstrap", f.bootstrap)
	mux.HandleFunc("/ext/v1/federation/exchange", f.exchange)
	return mux
}

func writeJSON(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}

func (f *fakeConsole) bootstrap(w http.ResponseWriter, r *http.Request) {
	f.mu.Lock()
	defer f.mu.Unlock()

	if r.Header.Get("Authorization") != "Token "+f.deployToken {
		writeJSON(w, 403, map[string]string{"error": "forbidden", "code": "forbidden"})
		return
	}
	if f.registered {
		writeJSON(w, 409, map[string]string{"error": "lease live", "code": "lease_live"})
		return
	}

	var body struct {
		JWKS        json.RawMessage `json:"jwks"`
		OperatorKey json.RawMessage `json:"operator_key"`
		SAToken     string          `json:"sa_token"`
		Namespace   string          `json:"namespace"`
	}
	require.NoError(f.t, json.NewDecoder(r.Body).Decode(&body))
	require.NotEmpty(f.t, body.SAToken)
	require.Equal(f.t, "plrl", body.Namespace)

	f.current = f.parsePublic(body.OperatorKey)
	f.digest, _ = jwksDigest(body.JWKS)
	f.registered, f.lease, f.generation = true, "lease-1", 1
	writeJSON(w, 200, map[string]any{"lease": map[string]string{"id": f.lease}, "generation": f.generation, "digest": f.digest})
}

func (f *fakeConsole) parsePublic(raw json.RawMessage) *ecdsa.PublicKey {
	var jwk jose.JSONWebKey
	require.NoError(f.t, jwk.UnmarshalJSON(raw))
	key, ok := jwk.Key.(*ecdsa.PublicKey)
	require.True(f.t, ok)
	return key
}

func (f *fakeConsole) exchange(w http.ResponseWriter, r *http.Request) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.exchanges++

	if !f.registered {
		writeJSON(w, 404, map[string]string{"error": "not federated", "code": "not_federated"})
		return
	}
	require.Equal(f.t, "Bearer sa-token", r.Header.Get("Authorization"))

	var body struct {
		LeaseID   string                      `json:"lease_id"`
		Digest    string                      `json:"digest"`
		Publish   string                      `json:"publish"`
		Workloads map[string]WorkloadIdentity `json:"workloads"`
	}
	require.NoError(f.t, json.NewDecoder(r.Body).Decode(&body))
	f.workloads = body.Workloads
	if body.LeaseID != f.lease {
		writeJSON(w, 401, map[string]string{"error": "bad lease", "code": "lease_invalid"})
		return
	}

	dropped := false
	if body.Publish != "" {
		code, ok := f.applyPublish(body.Publish)
		if !ok {
			writeJSON(w, 409, map[string]string{"error": code, "code": code})
			return
		}
		dropped = f.dropNextPublish
		f.dropNextPublish = false
	}

	if dropped {
		// the console did apply it, the operator just never hears
		hj, _ := w.(http.Hijacker)
		conn, _, _ := hj.Hijack()
		_ = conn.Close()
		return
	}

	writeJSON(w, 200, map[string]any{
		"access_token":     "access-" + time.Now().Format("150405.000000"),
		"expires_at":       time.Now().Add(15 * time.Minute),
		"lease":            map[string]string{"id": f.lease},
		"generation":       f.generation,
		"digest":           f.digest,
		"publish_required": body.Digest != "" && body.Digest != f.digest,
	})
}

// applyPublish mirrors the console: signed by the current key, or by the previous one only to replay a rotation.
func (f *fakeConsole) applyPublish(jws string) (string, bool) {
	f.publishes++
	obj, err := jose.ParseSigned(jws, []jose.SignatureAlgorithm{jose.ES256})
	require.NoError(f.t, err)

	var payload struct {
		Generation      int64           `json:"generation"`
		JWKS            json.RawMessage `json:"jwks"`
		NextOperatorKey json.RawMessage `json:"next_operator_key"`
	}

	var raw []byte
	signedByCurrent := false
	if raw, err = obj.Verify(f.current); err == nil {
		signedByCurrent = true
	} else if f.previous != nil {
		raw, err = obj.Verify(f.previous)
	}
	if err != nil {
		return "unauthorized", false
	}
	require.NoError(f.t, json.Unmarshal(raw, &payload))

	var next *ecdsa.PublicKey
	if len(payload.NextOperatorKey) > 0 {
		next = f.parsePublic(payload.NextOperatorKey)
	}

	if !signedByCurrent {
		if next != nil && next.Equal(f.current) {
			return "", true
		}
		return "key_superseded", false
	}
	if payload.Generation != f.generation {
		return "generation_conflict", false
	}

	if len(payload.JWKS) > 0 {
		f.digest, _ = jwksDigest(payload.JWKS)
	}
	if next != nil && !next.Equal(f.current) {
		f.previous, f.current = f.current, next
	}
	f.generation++
	return "", true
}

type harness struct {
	op      *Operator
	console *fakeConsole
	store   *memStore
	jwks    *staticJWKS
	clock   *time.Time
}

func newHarness(t *testing.T) *harness {
	t.Helper()

	fc := &fakeConsole{t: t, deployToken: "deploy-abc"}
	srv := httptest.NewServer(fc.handler())
	t.Cleanup(srv.Close)

	file := filepath.Join(t.TempDir(), "token")
	require.NoError(t, os.WriteFile(file, []byte("sa-token\n"), 0o600))

	jwks := &staticJWKS{kids: []string{"k1"}}
	store := &memStore{}
	now := time.Now()
	h := &harness{console: fc, store: store, jwks: jwks, clock: &now}
	h.op = &Operator{
		cfg: OperatorConfig{
			ConsoleURL:  srv.URL + "/ext/gql",
			ClusterID:   "cluster-1",
			DeployToken: "deploy-abc",
			Namespace:   "plrl",
			TokenFile:   file,
			JWKS:        jwks,
		},
		store:  store,
		client: srv.Client(),
		now:    func() time.Time { return *h.clock },
	}
	return h
}

func (h *harness) advance(d time.Duration) { *h.clock = h.clock.Add(d) }

func TestJWKSDigestMatchesConsole(t *testing.T) {
	// the same vector is asserted by Console.Federation.KeysTest
	digest, err := jwksDigest([]byte(`{"keys":[{"kid":"b"},{"kid":"a"}]}`))
	require.NoError(t, err)
	assert.Equal(t, "1eb7c54d52831bbfe8942af0b1c56b7409523a59ed6ca99c1174fef7eb32c1b5", digest)
}

func TestJWKSDigestIgnoresRepeatedKeys(t *testing.T) {
	// the console collapses a key listed twice, so the digest has to too or every exchange asks for a publish
	digest, err := jwksDigest([]byte(`{"keys":[{"kid":"b"},{"kid":"a"},{"kid":"b"}]}`))
	require.NoError(t, err)
	assert.Equal(t, "1eb7c54d52831bbfe8942af0b1c56b7409523a59ed6ca99c1174fef7eb32c1b5", digest)
}

func TestBaseURL(t *testing.T) {
	for in, want := range map[string]string{
		"https://console.example.com/ext/gql": "https://console.example.com",
		"https://console.example.com/gql":     "https://console.example.com",
		"https://console.example.com/":        "https://console.example.com",
		"https://console.example.com":         "https://console.example.com",
	} {
		assert.Equal(t, want, BaseURL(in), in)
	}
}

func TestOperatorRegistersOnFirstBoot(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()

	require.NoError(t, h.op.sync(ctx))
	token, err := h.op.Token(ctx)
	require.NoError(t, err)
	assert.NotEmpty(t, token)

	assert.Equal(t, "lease-1", h.store.st.LeaseID)
	assert.NotNil(t, h.store.st.Current)
	assert.Zero(t, h.console.view().publishes)
}

func TestOperatorOnlyTalksToTheConsoleWhenDue(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	require.NoError(t, h.op.sync(ctx))
	before := h.console.view().exchanges

	for i := 0; i < 5; i++ {
		require.NoError(t, h.op.sync(ctx))
	}
	assert.Equal(t, before, h.console.view().exchanges, "nothing to say, nothing sent")

	// at 80% of the token's life it renews
	h.advance(13 * time.Minute)
	require.NoError(t, h.op.sync(ctx))
	assert.Equal(t, before+1, h.console.view().exchanges)
}

func TestOperatorPublishesWhenTheClusterKeysChange(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	require.NoError(t, h.op.sync(ctx))

	h.jwks.set("k1", "k2")
	require.NoError(t, h.op.sync(ctx))

	assert.Equal(t, 1, h.console.view().publishes)
	want, _ := jwksDigest([]byte(`{"keys":[{"kid":"k1"},{"kid":"k2"}]}`))
	assert.Equal(t, want, h.console.view().digest)
	assert.EqualValues(t, 2, h.console.view().generation)

	// settled, nothing more to publish
	require.NoError(t, h.op.sync(ctx))
	assert.Equal(t, 1, h.console.view().publishes)
}

func TestOperatorRotatesItsKeyInTwoPhases(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	require.NoError(t, h.op.sync(ctx))
	first := h.store.st.Current

	h.advance(keyRotationInterval + time.Hour)
	require.NoError(t, h.op.sync(ctx))

	assert.Nil(t, h.store.st.Next)
	assert.NotEqual(t, first.key.D, h.store.st.Current.key.D)
	assert.True(t, h.store.st.Current.key.PublicKey.Equal(h.console.view().current))
	assert.True(t, first.key.PublicKey.Equal(h.console.view().previous))
}

func TestKeyRotationConvergesAfterALostResponse(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	require.NoError(t, h.op.sync(ctx))
	first := h.store.st.Current

	// the console applies the rotation, but the operator never hears and so never promotes its next key
	h.console.set(func(f *fakeConsole) { f.dropNextPublish = true })
	h.advance(keyRotationInterval + time.Hour)
	require.Error(t, h.op.sync(ctx))

	require.NotNil(t, h.store.st.Next, "the next key was saved before it was proposed")
	require.True(t, h.store.st.Next.key.PublicKey.Equal(h.console.view().current))

	// a restarted operator has the old key as current and the proposed one as next
	h.op.st = nil
	h.op.mu.Lock()
	h.op.token = ""
	h.op.mu.Unlock()
	require.NoError(t, h.op.sync(ctx))

	assert.Nil(t, h.store.st.Next)
	assert.True(t, h.store.st.Current.key.PublicKey.Equal(h.console.view().current))
	assert.False(t, first.key.PublicKey.Equal(h.console.view().current))
}

func TestOperatorRecoversAfterTheConsoleForgetsIt(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	require.NoError(t, h.op.sync(ctx))

	// an admin unfederated the cluster, so the lease is gone
	h.console.set(func(f *fakeConsole) { f.registered = false })
	h.advance(14 * time.Minute)
	require.NoError(t, h.op.sync(ctx))
	assert.True(t, h.console.view().registered)
}

func TestLeafSourceCachesAndRenews(t *testing.T) {
	var mu sync.Mutex
	exchanges := 0
	lifetime := 10 * time.Minute

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		exchanges++

		assert.Equal(t, "/ext/v1/exchange/stack-run", r.URL.Path)
		assert.Equal(t, "Bearer sa-token", r.Header.Get("Authorization"))
		var body map[string]string
		_ = json.NewDecoder(r.Body).Decode(&body)
		assert.Equal(t, "run-1", body["id"])

		writeJSON(w, 200, map[string]any{"access_token": "token-" + time.Now().Format("05.000000"), "expires_at": time.Now().Add(lifetime)})
	}))
	defer srv.Close()

	file := filepath.Join(t.TempDir(), "token")
	require.NoError(t, os.WriteFile(file, []byte("sa-token"), 0o600))

	src := NewLeaf(srv.URL+"/ext/gql", KindStackRun, "run-1", file)
	now := time.Now()
	src.opts = leafOptions{client: srv.Client(), now: func() time.Time { return now }}

	first, err := src.Token(context.Background())
	require.NoError(t, err)
	second, err := src.Token(context.Background())
	require.NoError(t, err)
	assert.Equal(t, first, second)
	assert.Equal(t, 1, exchanges)

	now = now.Add(9 * time.Minute)
	third, err := src.Token(context.Background())
	require.NoError(t, err)
	assert.NotEqual(t, first, third)
	assert.Equal(t, 2, exchanges)
}

func TestLeafSourceKeepsAUnexpiredTokenWhenRenewalFails(t *testing.T) {
	fail := false
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if fail {
			writeJSON(w, 403, map[string]string{"error": "run is over", "code": "forbidden"})
			return
		}
		writeJSON(w, 200, map[string]any{"access_token": "good", "expires_at": time.Now().Add(10 * time.Minute)})
	}))
	defer srv.Close()

	file := filepath.Join(t.TempDir(), "token")
	require.NoError(t, os.WriteFile(file, []byte("sa-token"), 0o600))
	src := NewLeaf(srv.URL, KindSentinelRun, "job", file)
	now := time.Now()
	src.opts = leafOptions{client: srv.Client(), now: func() time.Time { return now }}

	_, err := src.Token(context.Background())
	require.NoError(t, err)

	fail = true
	now = now.Add(9 * time.Minute)
	token, err := src.Token(context.Background())
	require.NoError(t, err, "still valid for another minute")
	assert.Equal(t, "good", token)

	now = now.Add(2 * time.Minute)
	_, err = src.Token(context.Background())
	assert.Error(t, err)
}

func TestLeafSourceFailsWithoutAServiceAccountToken(t *testing.T) {
	src := NewLeaf("https://console.example.com", KindAgentRun, "run", filepath.Join(t.TempDir(), "missing"))
	_, err := src.Token(context.Background())
	assert.Error(t, err)
}

func TestProxySwapsInCurrentTokens(t *testing.T) {
	type seen struct{ path, auth string }
	got := make(chan seen, 4)
	console := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got <- seen{r.URL.Path, r.Header.Get("Authorization")}
		_, _ = w.Write([]byte("ok"))
	}))
	defer console.Close()

	counter := 0
	run := TokenFunc(func(context.Context) (string, error) { return "run-token", nil })
	actor := TokenFunc(func(context.Context) (string, error) { counter++; return "actor-" + string(rune('0'+counter)), nil })

	proxy, err := NewProxy(console.URL, run, actor)
	require.NoError(t, err)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	require.NoError(t, proxy.Start(ctx))

	do := func(method, path string, mod func(*http.Request)) seen {
		req, _ := http.NewRequest(method, proxy.URL()+path, nil)
		req.Header.Set("Authorization", "Token "+Placeholder)
		if mod != nil {
			mod(req)
		}
		resp, err := http.DefaultClient.Do(req)
		require.NoError(t, err)
		resp.Body.Close()
		require.Equal(t, 200, resp.StatusCode)
		return <-got
	}

	assert.Equal(t, seen{"/ext/gql", "Token actor-1"}, do("POST", "/ext/gql", nil))
	assert.Equal(t, seen{"/ext/gql", "Token actor-2"}, do("POST", "/ext/gql", nil), "every request gets a current token")
	assert.Equal(t, seen{"/ext/v1/states/terraform/s", "Token run-token"}, do("GET", "/ext/v1/states/terraform/s", nil), "state is the run's own")

	basic := do("GET", "/ext/v1/states/terraform/s", func(r *http.Request) { r.SetBasicAuth("harness", Placeholder) })
	req, _ := http.NewRequest("GET", "/", nil)
	req.Header.Set("Authorization", basic.auth)
	user, pass, ok := req.BasicAuth()
	assert.True(t, ok)
	assert.Equal(t, "harness", user)
	assert.Equal(t, "run-token", pass)

	assert.Equal(t, seen{"/gql", "Bearer actor-3"}, do("POST", "/gql", func(r *http.Request) { r.Header.Set("Authorization", "Bearer "+Placeholder) }))
}

func TestProxyRefusesWhenItHasNoToken(t *testing.T) {
	console := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		t.Error("request should never have reached the console")
	}))
	defer console.Close()

	failing := TokenFunc(func(context.Context) (string, error) { return "", assert.AnError })
	proxy, err := NewProxy(console.URL, failing, nil)
	require.NoError(t, err)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	require.NoError(t, proxy.Start(ctx))

	resp, err := http.Get(proxy.URL() + "/ext/gql")
	require.NoError(t, err)
	resp.Body.Close()
	assert.Equal(t, http.StatusBadGateway, resp.StatusCode)
}

func TestProxyRewritesConsoleURLsOnly(t *testing.T) {
	proxy, err := NewProxy("https://console.example.com/ext/gql", StaticToken("t"), nil)
	require.NoError(t, err)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	require.NoError(t, proxy.Start(ctx))

	assert.Equal(t, proxy.URL()+"/ext/v1/states/terraform/abc", proxy.Rewrite("https://console.example.com/ext/v1/states/terraform/abc"))
	assert.Equal(t, "https://other.example.com/x", proxy.Rewrite("https://other.example.com/x"))
}

func TestCachedSourceRefreshesOnItsInterval(t *testing.T) {
	now := time.Now()
	calls := 0
	src := &cachedSource{ttl: 10 * time.Minute, now: func() time.Time { return now }, fetch: func(context.Context) (string, error) {
		calls++
		return "t", nil
	}}

	for i := 0; i < 3; i++ {
		_, err := src.Token(context.Background())
		require.NoError(t, err)
	}
	assert.Equal(t, 1, calls)

	now = now.Add(11 * time.Minute)
	_, err := src.Token(context.Background())
	require.NoError(t, err)
	assert.Equal(t, 2, calls)
}

func TestKeyRotationNeverProposesAKeyItCouldNotSave(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	require.NoError(t, h.op.sync(ctx))
	first := h.store.st.Current

	h.store.failSaves = 1
	h.advance(keyRotationInterval + time.Hour)
	require.Error(t, h.op.sync(ctx))

	assert.Zero(t, h.console.view().publishes, "nothing was proposed")
	assert.True(t, first.key.PublicKey.Equal(h.console.view().current))
	assert.Nil(t, h.op.st.Next, "the unsaved key was dropped")

	// the retry saves a key before proposing it, and that saved key is the one the console moves to
	require.NoError(t, h.op.sync(ctx))
	assert.True(t, h.store.st.Current.key.PublicKey.Equal(h.console.view().current))
	assert.False(t, first.key.PublicKey.Equal(h.console.view().current))
}

func TestOperatorReportsItsWorkloadIdentities(t *testing.T) {
	h := newHarness(t)
	h.op.cfg.Workloads = map[string]WorkloadIdentity{
		KindDevboxGateway: {Namespace: "plrl", ServiceAccount: "devbox-gateway", PodPrefix: "devbox-gateway-"},
	}
	require.NoError(t, h.op.sync(context.Background()))

	h.console.mu.Lock()
	defer h.console.mu.Unlock()
	assert.Equal(t, "devbox-gateway-", h.console.workloads[KindDevboxGateway].PodPrefix)
	assert.Equal(t, "plrl", h.console.workloads[KindDevboxGateway].Namespace)
}

func TestOperatorKeepsUsingItsDeployTokenUntilFederated(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()

	// a console which hasn't accepted the operator yet (older, or a lease it has no record of)
	h.console.set(func(f *fakeConsole) { f.registered = true })
	h.store.st = state{Current: mustKey(t), LeaseID: ""}

	token, err := h.op.Token(ctx)
	require.NoError(t, err)
	assert.Equal(t, "deploy-abc", token, "the operator carries on as it did before federating")

	// and doesn't retry a registration on every request
	exchanges := h.console.view().exchanges
	for i := 0; i < 5; i++ {
		token, err = h.op.Token(ctx)
		require.NoError(t, err)
		assert.Equal(t, "deploy-abc", token)
	}
	assert.Equal(t, exchanges, h.console.view().exchanges)

	// once the console accepts it, it moves over, for good
	h.console.set(func(f *fakeConsole) { f.registered = false })
	h.advance(retryInterval + time.Second)
	h.op.st = nil
	token, err = h.op.Token(ctx)
	require.NoError(t, err)
	assert.NotEqual(t, "deploy-abc", token)
	assert.Contains(t, token, "access-")
}

func TestAFederatedOperatorNeverFallsBackToItsDeployToken(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	require.NoError(t, h.op.sync(ctx))

	// the console stops answering and the token runs out: the deploy token may have been narrowed, so it isn't sent
	h.op.cfg.ConsoleURL = "http://127.0.0.1:1"
	h.advance(time.Hour)
	_, err := h.op.Token(ctx)
	assert.Error(t, err)
}

func TestOperatorStartsWithItsDeployTokenWhenRegistrationIsHeldUp(t *testing.T) {
	h := newHarness(t)
	h.op.cfg.ConsoleURL = "http://127.0.0.1:1"

	// no deploy token to fall back on: it gives up
	h.op.cfg.DeployToken = ""
	assert.Error(t, h.op.Start(context.Background(), 50*time.Millisecond))

	h.op.cfg.DeployToken = "deploy-abc"
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	require.NoError(t, h.op.Start(ctx, 50*time.Millisecond), "the operator doesn't crashloop")

	token, err := h.op.Token(ctx)
	require.NoError(t, err)
	assert.Equal(t, "deploy-abc", token)
}

func mustKey(t *testing.T) *operatorKey {
	t.Helper()
	k, err := generateKey()
	require.NoError(t, err)
	return k
}
