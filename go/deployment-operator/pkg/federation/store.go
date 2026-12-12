package federation

import (
	"context"
	"time"

	corev1 "k8s.io/api/core/v1"
	apierrors "k8s.io/apimachinery/pkg/api/errors"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/client-go/kubernetes"
)

const (
	// SecretName holds the operator's federation state.
	SecretName = "deployment-operator-federation"

	keyCurrent = "current"
	keyNext    = "next"
	keyLease   = "lease"
	keyCreated = "created"
)

// state is what the operator has to remember across restarts: its signing key, a key it has proposed but not yet seen
// committed (so a crash in the middle of a rotation converges), and its lease.
type state struct {
	Current *operatorKey
	Next    *operatorKey
	LeaseID string
	Created time.Time
}

// stateStore persists state.  The operator is the only reader and writer.
type stateStore interface {
	Load(ctx context.Context) (*state, error)
	Save(ctx context.Context, st *state) error
}

type secretStore struct {
	client    kubernetes.Interface
	namespace string
}

// NewSecretStore keeps the operator's federation state in a secret of its own namespace.
func newSecretStore(client kubernetes.Interface, namespace string) stateStore {
	return &secretStore{client: client, namespace: namespace}
}

func (s *secretStore) Load(ctx context.Context) (*state, error) {
	secret, err := s.client.CoreV1().Secrets(s.namespace).Get(ctx, SecretName, metav1.GetOptions{})
	if apierrors.IsNotFound(err) {
		return &state{}, nil
	}
	if err != nil {
		return nil, err
	}

	st := &state{LeaseID: string(secret.Data[keyLease])}
	if data := secret.Data[keyCurrent]; len(data) > 0 {
		if st.Current, err = parseKey(data); err != nil {
			return nil, err
		}
	}
	if data := secret.Data[keyNext]; len(data) > 0 {
		if st.Next, err = parseKey(data); err != nil {
			return nil, err
		}
	}
	if created, err := time.Parse(time.RFC3339, string(secret.Data[keyCreated])); err == nil {
		st.Created = created
	}
	return st, nil
}

func (s *secretStore) Save(ctx context.Context, st *state) error {
	data := map[string][]byte{keyLease: []byte(st.LeaseID), keyCreated: []byte(st.Created.UTC().Format(time.RFC3339))}
	for name, key := range map[string]*operatorKey{keyCurrent: st.Current, keyNext: st.Next} {
		if key == nil {
			continue
		}
		pem, err := key.pem()
		if err != nil {
			return err
		}
		data[name] = pem
	}

	secrets := s.client.CoreV1().Secrets(s.namespace)
	existing, err := secrets.Get(ctx, SecretName, metav1.GetOptions{})
	switch {
	case apierrors.IsNotFound(err):
		_, err = secrets.Create(ctx, &corev1.Secret{
			ObjectMeta: metav1.ObjectMeta{Name: SecretName, Namespace: s.namespace},
			Data:       data,
		}, metav1.CreateOptions{})
		return err
	case err != nil:
		return err
	}

	// replaced outright, so a dropped `next` really is dropped
	existing.Data = data
	_, err = secrets.Update(ctx, existing, metav1.UpdateOptions{})
	return err
}
