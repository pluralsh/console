package credentials

import (
	"context"
	"errors"
	"testing"

	cmap "github.com/orcaman/concurrent-map/v2"
	"github.com/stretchr/testify/require"
	corev1 "k8s.io/api/core/v1"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/runtime"
	"sigs.k8s.io/controller-runtime/pkg/client/fake"

	"github.com/pluralsh/console/go/controller/api/v1alpha1"
	pollyhttp "github.com/pluralsh/console/go/polly/http"
)

func newCache(t *testing.T, federated FederatedTokens, secrets ...*corev1.Secret) *namespaceCredentialsCache {
	scheme := runtime.NewScheme()
	require.NoError(t, corev1.AddToScheme(scheme))
	require.NoError(t, v1alpha1.AddToScheme(scheme))
	builder := fake.NewClientBuilder().WithScheme(scheme)
	for _, s := range secrets {
		builder = builder.WithObjects(s)
	}
	return &namespaceCredentialsCache{
		cache:                cmap.New[NamespaceCredentials](),
		ctx:                  context.Background(),
		client:               builder.Build(),
		scheme:               scheme,
		defaultConsoleTokens: func(context.Context) (string, error) { return "default", nil },
		federated:            federated,
	}
}

func tokenSecret(token string) *corev1.Secret {
	return &corev1.Secret{
		ObjectMeta: metav1.ObjectMeta{Name: "team-a", Namespace: "creds"},
		Data:       map[string][]byte{CredentialsSecretTokenKey: []byte(token)},
	}
}

func credentialsFor(secret bool, email string) *v1alpha1.NamespaceCredentials {
	nc := &v1alpha1.NamespaceCredentials{
		ObjectMeta: metav1.ObjectMeta{Name: "team-a"},
		Spec:       v1alpha1.NamespaceCredentialsSpec{Namespaces: []string{"team-a"}},
	}
	if secret {
		nc.Spec.SecretRef = &corev1.SecretReference{Name: "team-a", Namespace: "creds"}
	}
	if email != "" {
		nc.Spec.Federation = &v1alpha1.NamespaceCredentialsFederation{Email: email}
	}
	return nc
}

func federatedAs(token string, err error) FederatedTokens {
	return func(string) pollyhttp.TokenSource {
		return func(context.Context) (string, error) { return token, err }
	}
}

func TestNamespaceCredentialsAuthenticate(t *testing.T) {
	ctx := context.Background()

	t.Run("a token secret alone is respected, as it always was", func(t *testing.T) {
		c := newCache(t, nil, tokenSecret("static"))
		_, err := c.AddNamespaceCredentials(credentialsFor(true, ""))
		require.NoError(t, err)

		got := c.GetNamespaceCredentials("team-a")
		require.NoError(t, got.Err)
		require.Equal(t, "static", got.Token)
		require.Nil(t, got.Source)
	})

	t.Run("federation is used when the controller can, and the secret is only its fallback", func(t *testing.T) {
		c := newCache(t, federatedAs("federated", nil), tokenSecret("static"))
		_, err := c.AddNamespaceCredentials(credentialsFor(true, "team-a@example.com"))
		require.NoError(t, err)

		got := c.GetNamespaceCredentials("team-a")
		require.NoError(t, got.Err)
		require.NotNil(t, got.Source)
		token, err := got.Source(ctx)
		require.NoError(t, err)
		require.Equal(t, "federated", token)

		// the console can't be federated with, the secret's token stands in
		c = newCache(t, federatedAs("", errors.New("console refused")), tokenSecret("static"))
		_, err = c.AddNamespaceCredentials(credentialsFor(true, "team-a@example.com"))
		require.NoError(t, err)
		token, err = c.GetNamespaceCredentials("team-a").Source(ctx)
		require.NoError(t, err)
		require.Equal(t, "static", token)
	})

	t.Run("federation alone needs no secret", func(t *testing.T) {
		c := newCache(t, federatedAs("federated", nil))
		_, err := c.AddNamespaceCredentials(credentialsFor(false, "team-a@example.com"))
		require.NoError(t, err)

		got := c.GetNamespaceCredentials("team-a")
		require.NoError(t, got.Err)
		token, err := got.Source(ctx)
		require.NoError(t, err)
		require.Equal(t, "federated", token)
	})

	t.Run("a federated controller's secret which is missing doesn't matter", func(t *testing.T) {
		c := newCache(t, federatedAs("federated", nil))
		_, err := c.AddNamespaceCredentials(credentialsFor(true, "team-a@example.com"))
		require.NoError(t, err)
		require.NoError(t, c.GetNamespaceCredentials("team-a").Err)
	})

	t.Run("a controller which isn't federated falls back to the secret, or says what is missing", func(t *testing.T) {
		c := newCache(t, nil, tokenSecret("static"))
		_, err := c.AddNamespaceCredentials(credentialsFor(true, "team-a@example.com"))
		require.NoError(t, err)
		got := c.GetNamespaceCredentials("team-a")
		require.Equal(t, "static", got.Token)
		require.Nil(t, got.Source)

		c = newCache(t, nil)
		_, err = c.AddNamespaceCredentials(credentialsFor(false, "team-a@example.com"))
		require.Error(t, err)
		require.Error(t, c.GetNamespaceCredentials("team-a").Err)
	})

	t.Run("one of them is required", func(t *testing.T) {
		c := newCache(t, nil)
		_, err := c.AddNamespaceCredentials(credentialsFor(false, ""))
		require.Error(t, err)
	})
}
