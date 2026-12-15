package federation

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"k8s.io/client-go/kubernetes"
	"k8s.io/klog/v2"
)

const (
	// the operator's own key is replaced this often
	keyRotationInterval = 30 * 24 * time.Hour
	// how often the cluster's keys are compared with what the console trusts
	jwksPollInterval = time.Minute
	// the console asks to refresh before a token is within this of expiring
	minTokenLifetime = 30 * time.Second
	retryInterval    = 15 * time.Second

	// the service account tokens of the operator are minted for this audience
	federationAudience = "plural-federation"
)

// JWKSFetcher reads the service account signing keys the cluster's apiserver advertises.
type JWKSFetcher interface {
	Fetch(ctx context.Context) ([]byte, error)
}

// kubeJWKS reads the cluster's own jwks.  Every service account may, through the system:service-account-issuer-discovery
// role the apiserver binds to them.
type kubeJWKS struct {
	client kubernetes.Interface
}

// NewKubeJWKS fetches /openid/v1/jwks from the apiserver of `client`.
func NewKubeJWKS(client kubernetes.Interface) JWKSFetcher { return &kubeJWKS{client: client} }

func (k *kubeJWKS) Fetch(ctx context.Context) ([]byte, error) {
	return k.client.Discovery().RESTClient().Get().AbsPath("/openid/v1/jwks").DoRaw(ctx)
}

// OperatorConfig configures an Operator.
type OperatorConfig struct {
	ConsoleURL string
	ClusterID  string
	// DeployToken is only ever sent to register the cluster, or to recover it when the operator has been away for longer
	// than its lease.  Everything else is authenticated by the service account token.
	DeployToken string
	// Namespace is the operator's, and where its federation state is kept.
	Namespace string
	// TokenFile is the operator's projected service account token, minted for the "plural-federation" audience.
	TokenFile string
	JWKS      JWKSFetcher
	Kube      kubernetes.Interface
	// Workloads are the identities the operator gives each kind of workload by default, reported with every exchange so
	// the console verifies workloads against the operator's own choices rather than copies of them.
	Workloads map[string]WorkloadIdentity
}

// WorkloadIdentity is the identity a kind of workload runs as by default.  Empty fields are left to the console's
// defaults: the operator's namespace, and the kind's own service account.
type WorkloadIdentity struct {
	Namespace      string `json:"namespace,omitempty"`
	ServiceAccount string `json:"service_account,omitempty"`
	// PodPrefix is only reported for the devbox gateway, whose pods are the only ones not named after a run
	PodPrefix string `json:"pod_prefix,omitempty"`
}

// Operator is the deployment operator's federated identity: it registers its cluster with the console, keeps what the console
// trusts in step with the cluster's service account keys, and keeps a fresh token for the console's API, which it
// offers as a TokenSource.
type Operator struct {
	cfg    OperatorConfig
	store  stateStore
	client httpDoer
	now    func() time.Time

	// guards the exchange itself, so concurrent callers share a single refresh, and the state, which only sync touches
	syncMu sync.Mutex
	st     *state

	mu sync.RWMutex
	// federated is whether the console has ever given the operator a federated token.  Until it has, the operator is
	// part of a progressive rollout which hasn't reached it yet, see Token
	federated  bool
	lastTried  time.Time
	token      string
	renewAt    time.Time
	expires    time.Time
	generation int64
	digest     string
}

// NewOperator creates the operator's federation.  Run it with Start.
func NewOperator(cfg OperatorConfig) *Operator {
	return &Operator{
		cfg:    cfg,
		store:  newSecretStore(cfg.Kube, cfg.Namespace),
		client: defaultHTTPClient(),
		now:    time.Now,
	}
}

// Start establishes the operator's identity, waiting up to `timeout` for the console to accept it, then keeps it fresh
// until the context ends.
//
// Operators roll out progressively, and the console keeps an operator's deploy token working in full until the operator
// has activated its federation (see Console.Federation.narrow/1).  So an operator which can't register in time, because
// the console is older, a recovery is waiting for approval, or the console still holds a lease this operator has no
// record of, doesn't exit: it carries on authenticating with its deploy token, exactly as before, and keeps trying to
// register in the background.  Without a deploy token to fall back on it still gives up.
func (o *Operator) Start(ctx context.Context, timeout time.Duration) error {
	bootCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()

	for {
		err := o.sync(bootCtx)
		if err == nil {
			break
		}

		klog.ErrorS(err, "could not establish federation with the console, retrying")
		if !sleep(bootCtx, retryInterval) {
			if o.cfg.DeployToken == "" || ctx.Err() != nil {
				return fmt.Errorf("gave up establishing federation with the console: %w", err)
			}

			klog.InfoS("continuing with the deploy token while federation is established in the background", "reason", err.Error())
			break
		}
	}

	go o.loop(ctx)
	return nil
}

func (o *Operator) loop(ctx context.Context) {
	ticker := time.NewTicker(jwksPollInterval)
	defer ticker.Stop()

	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if err := o.sync(ctx); err != nil {
				klog.ErrorS(err, "could not refresh federation with the console")
			}
		}
	}
}

// Token returns the operator's token for the console, refreshing it first if it is close to expiring.  Before the console
// has ever accepted the operator's federation it is the deploy token the operator was installed with, which is what it
// authenticated with before federating.  Once it has, the deploy token is never used for the API again: a federated
// operator whose token can't be renewed fails rather than sending a credential the console may have narrowed.
func (o *Operator) Token(ctx context.Context) (string, error) {
	o.mu.RLock()
	token, renewAt, federated, lastTried := o.token, o.renewAt, o.federated, o.lastTried
	o.mu.RUnlock()

	if token != "" && o.now().Before(renewAt) {
		return token, nil
	}

	if !federated && o.cfg.DeployToken != "" {
		// not federated yet, which the loop keeps trying: a request isn't made to wait for, or to repeat, a registration
		// which isn't going to succeed any faster for being asked again
		if !lastTried.IsZero() && o.now().Sub(lastTried) < retryInterval {
			return o.cfg.DeployToken, nil
		}
		if err := o.sync(ctx); err != nil {
			return o.cfg.DeployToken, nil
		}

		o.mu.RLock()
		defer o.mu.RUnlock()
		if !o.federated {
			return o.cfg.DeployToken, nil
		}
		return o.token, nil
	}

	if err := o.sync(ctx); err != nil {
		o.mu.RLock()
		defer o.mu.RUnlock()
		// still good for now, the loop will keep trying
		if o.token != "" && o.now().Before(o.expires.Add(-minTokenLifetime)) {
			return o.token, nil
		}
		return "", err
	}

	o.mu.RLock()
	defer o.mu.RUnlock()
	return o.token, nil
}

// sync brings the console up to date with the cluster and refreshes the token if it is due.  It only talks to the console
// when something needs saying, so it is cheap to call often.
func (o *Operator) sync(ctx context.Context) error {
	o.syncMu.Lock()
	defer o.syncMu.Unlock()

	o.mu.Lock()
	o.lastTried = o.now()
	o.mu.Unlock()

	st, err := o.loadState(ctx)
	if err != nil {
		return err
	}

	jwks, err := o.cfg.JWKS.Fetch(ctx)
	if err != nil {
		return fmt.Errorf("could not read the cluster's service account keys: %w", err)
	}
	digest, err := jwksDigest(jwks)
	if err != nil {
		return err
	}

	if st.LeaseID == "" {
		return o.bootstrap(ctx, st, jwks)
	}
	if !o.due(st, digest) {
		return nil
	}

	res, err := o.exchange(ctx, st, digest, "")
	if err != nil {
		return o.recover(ctx, st, jwks, err)
	}

	if res.PublishRequired || digest != res.Digest || st.Next != nil || o.rotationDue(st) {
		if res, err = o.publish(ctx, st, res, jwks, digest); err != nil {
			return o.recover(ctx, st, jwks, err)
		}
	}

	o.record(res)
	return nil
}

// due is whether there is anything to tell the console: the token is about to need renewing, the cluster's keys are not
// what the console last said it trusts, or the operator's own key is changing.
func (o *Operator) due(st *state, digest string) bool {
	o.mu.RLock()
	token, renewAt, known := o.token, o.renewAt, o.digest
	o.mu.RUnlock()

	return token == "" || !o.now().Before(renewAt) || digest != known || st.Next != nil || o.rotationDue(st)
}

func (o *Operator) loadState(ctx context.Context) (*state, error) {
	if o.st != nil {
		return o.st, nil
	}

	st, err := o.store.Load(ctx)
	if err != nil {
		return nil, fmt.Errorf("could not load federation state: %w", err)
	}

	if st.Current == nil {
		if st.Current, err = generateKey(); err != nil {
			return nil, err
		}
		st.Created = o.now()
		if err := o.store.Save(ctx, st); err != nil {
			return nil, fmt.Errorf("could not save federation state: %w", err)
		}
	}

	o.st = st
	return st, nil
}

func (o *Operator) rotationDue(st *state) bool {
	return !st.Created.IsZero() && o.now().Sub(st.Created) > keyRotationInterval
}

type federationResponse struct {
	AccessToken     string    `json:"access_token"`
	ExpiresAt       time.Time `json:"expires_at"`
	Generation      int64     `json:"generation"`
	Digest          string    `json:"digest"`
	PublishRequired bool      `json:"publish_required"`
	Status          string    `json:"status"`
	Lease           struct {
		ID string `json:"id"`
	} `json:"lease"`
}

func (o *Operator) bootstrap(ctx context.Context, st *state, jwks []byte) error {
	sa, err := o.serviceAccountToken()
	if err != nil {
		return err
	}
	url, err := endpoint(o.cfg.ConsoleURL, "/ext/v1/federation/bootstrap")
	if err != nil {
		return err
	}

	body := map[string]any{
		"jwks":         json.RawMessage(jwks),
		"sa_token":     sa,
		"operator_key": st.Current.public(),
		"namespace":    o.cfg.Namespace,
	}

	var res federationResponse
	status, err := post(ctx, o.client, url, "Token "+o.cfg.DeployToken, body, &res)
	if err != nil {
		var apiErr *APIError
		if errors.As(err, &apiErr) && apiErr.Code == "lease_live" {
			return fmt.Errorf("the console still holds a live federation lease for this cluster that this operator has no record of, it can recover once the lease lapses or an admin unfederates the cluster: %w", err)
		}
		return fmt.Errorf("could not register with the console: %w", err)
	}

	if status == http.StatusAccepted || res.Lease.ID == "" {
		return fmt.Errorf("registration is awaiting approval by a console admin (%s)", res.Status)
	}

	st.LeaseID = res.Lease.ID
	if err := o.store.Save(ctx, st); err != nil {
		return fmt.Errorf("could not save federation state: %w", err)
	}

	klog.InfoS("registered cluster federation with the console", "generation", res.Generation)
	// the token comes from the exchange which follows
	res2, err := o.exchange(ctx, st, res.Digest, "")
	if err != nil {
		return err
	}
	o.record(res2)
	return nil
}

func (o *Operator) exchange(ctx context.Context, st *state, digest, publish string) (*federationResponse, error) {
	sa, err := o.serviceAccountToken()
	if err != nil {
		return nil, err
	}
	url, err := endpoint(o.cfg.ConsoleURL, "/ext/v1/federation/exchange")
	if err != nil {
		return nil, err
	}

	body := map[string]any{"cluster_id": o.cfg.ClusterID, "lease_id": st.LeaseID, "digest": digest}
	if len(o.cfg.Workloads) > 0 {
		body["workloads"] = o.cfg.Workloads
	}
	if publish != "" {
		body["publish"] = publish
	}

	var res federationResponse
	if _, err := post(ctx, o.client, url, "Bearer "+sa, body, &res); err != nil {
		return nil, err
	}
	if res.AccessToken == "" {
		return nil, errors.New("console returned an empty token")
	}
	return &res, nil
}

// publish tells the console about changes to the cluster's keys and to the operator's own key, signed with the
// operator's key.  Replaying one the console already applied is harmless, which is what makes crashing partway safe.
func (o *Operator) publish(ctx context.Context, st *state, res *federationResponse, jwks []byte, digest string) (*federationResponse, error) {
	if st.Next == nil && o.rotationDue(st) {
		next, err := generateKey()
		if err != nil {
			return nil, err
		}
		// persisted before it is proposed, so a crash can never lose a key the console may have accepted.  A key which
		// couldn't be saved is dropped, so a retry generates and saves another rather than proposing an unsaved one.
		st.Next = next
		if err := o.store.Save(ctx, st); err != nil {
			st.Next = nil
			return nil, err
		}
	}

	out, err := o.signedPublish(ctx, st, st.Current, res, jwks, digest, st.Next)
	if err != nil {
		var apiErr *APIError
		if errors.As(err, &apiErr) && apiErr.Code == "key_superseded" && st.Next != nil {
			// the console already moved to the next key and we lost the response, so it is the one to sign with
			out, err = o.signedPublish(ctx, st, st.Next, res, jwks, digest, nil)
		}
		if err != nil {
			return nil, err
		}
	}

	if st.Next != nil {
		st.Current, st.Next, st.Created = st.Next, nil, o.now()
		if err := o.store.Save(ctx, st); err != nil {
			return nil, err
		}
	}
	return out, nil
}

func (o *Operator) signedPublish(ctx context.Context, st *state, signer *operatorKey, res *federationResponse, jwks []byte, digest string, next *operatorKey) (*federationResponse, error) {
	payload := map[string]any{
		"cluster_id": o.cfg.ClusterID,
		"generation": res.Generation,
		"iat":        o.now().Unix(),
	}
	if digest != res.Digest {
		payload["jwks"] = json.RawMessage(jwks)
	}
	if next != nil {
		payload["next_operator_key"] = next.public()
	}

	jws, err := signer.sign(payload)
	if err != nil {
		return nil, err
	}
	return o.exchange(ctx, st, digest, jws)
}

// recover decides what a failed exchange means.  Anything which says the console no longer trusts this operator's view
// (an unknown key after a rotation we missed, a lease someone else replaced) goes back to registration, which the console
// only accepts once the lease has lapsed.
func (o *Operator) recover(ctx context.Context, st *state, jwks []byte, cause error) error {
	var apiErr *APIError
	if !errors.As(cause, &apiErr) {
		return cause
	}

	switch apiErr.Code {
	case "not_federated", "lease_invalid", "unauthorized":
		// the old lease id is kept until registration succeeds, so a failed attempt loses nothing
		klog.InfoS("console no longer recognises this operator, registering again", "reason", apiErr.Error())
		return o.bootstrap(ctx, st, jwks)
	default:
		return cause
	}
}

func (o *Operator) record(res *federationResponse) {
	now := o.now()

	o.mu.Lock()
	defer o.mu.Unlock()
	o.federated = true
	o.token = res.AccessToken
	o.expires = res.ExpiresAt
	o.renewAt = now.Add(renewalPoint(res.ExpiresAt.Sub(now)))
	o.generation = res.Generation
	o.digest = res.Digest
}

func (o *Operator) serviceAccountToken() (string, error) {
	data, err := os.ReadFile(o.cfg.TokenFile)
	if err != nil {
		return "", fmt.Errorf("could not read the operator's service account token: %w", err)
	}
	return strings.TrimSpace(string(data)), nil
}

func sleep(ctx context.Context, d time.Duration) bool {
	timer := time.NewTimer(d)
	defer timer.Stop()

	select {
	case <-ctx.Done():
		return false
	case <-timer.C:
		return true
	}
}
