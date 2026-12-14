package client

import (
	"context"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"

	"github.com/stretchr/testify/require"
	corev1 "k8s.io/api/core/v1"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/runtime"
	"sigs.k8s.io/controller-runtime/pkg/client/fake"

	"github.com/pluralsh/console/go/controller/api/v1alpha1"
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

// a namespace with credentials of its own presents the token in its secret, as it always has
func TestUseCredentialsPresentsANamespaceCredentialsToken(t *testing.T) {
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

	scheme := runtime.NewScheme()
	require.NoError(t, corev1.AddToScheme(scheme))
	require.NoError(t, v1alpha1.AddToScheme(scheme))
	nc := &v1alpha1.NamespaceCredentials{
		ObjectMeta: metav1.ObjectMeta{Name: "gke-fleet"},
		Spec: v1alpha1.NamespaceCredentialsSpec{
			Namespaces: []string{"gke-fleet"},
			SecretRef:  &corev1.SecretReference{Name: "gke-fleet-sa-token", Namespace: "gke-fleet"},
		},
	}
	secret := &corev1.Secret{
		ObjectMeta: metav1.ObjectMeta{Name: "gke-fleet-sa-token", Namespace: "gke-fleet"},
		Data:       map[string][]byte{credentials.CredentialsSecretTokenKey: []byte("console-secret-token")},
	}
	cache := credentials.FakeNamespaceCredentialsCache(fake.NewClientBuilder().WithScheme(scheme).WithObjects(nc, secret).Build())
	_, err := cache.AddNamespaceCredentials(nc)
	require.NoError(t, err)

	c := NewWithSource(server.URL, func(context.Context) (string, error) { return "federated", nil }, false, false).(*client)

	name, err := c.UseCredentials("gke-fleet", cache)
	require.NoError(t, err)
	require.Equal(t, "gke-fleet", name)
	_, _ = c.GetServices()

	// and a namespace without any gets the controller's own, whichever was used last
	name, err = c.UseCredentials("somewhere-else", cache)
	require.NoError(t, err)
	require.Equal(t, credentials.DefaultCredentialsKey, name)
	_, _ = c.GetServices()

	mu.Lock()
	defer mu.Unlock()
	require.Len(t, seen, 2)
	require.Equal(t, "Token console-secret-token", seen[0])
	require.Equal(t, "Token federated", seen[1])
}
