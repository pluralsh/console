package v1alpha1

import (
	"testing"

	"github.com/samber/lo"
	"github.com/stretchr/testify/require"
	corev1 "k8s.io/api/core/v1"
)

func TestFederatedCredentialAttributesForAKubernetesServiceAccount(t *testing.T) {
	credential := &FederatedCredential{Spec: FederatedCredentialSpec{
		User: "team-a@example.com",
		Aud:  "plural-console",
		Kubernetes: &FederatedCredentialKubernetes{
			Cluster:        corev1.ObjectReference{Name: "mgmt", Namespace: "infra"},
			Namespace:      "plrl-console",
			ServiceAccount: "controller",
		},
	}}

	attributes := credential.Attributes("user-id", lo.ToPtr("cluster-id"))

	require.Nil(t, attributes.Issuer, "its issuer is the cluster's, which the console reads")
	require.Equal(t, "user-id", attributes.UserID)
	require.NotNil(t, attributes.Kubernetes)
	require.Equal(t, "cluster-id", attributes.Kubernetes.ClusterID)
	require.Equal(t, "plrl-console", attributes.Kubernetes.Namespace)
	require.Equal(t, "controller", attributes.Kubernetes.ServiceAccount)
}

func TestFederatedCredentialAttributesForAnIssuer(t *testing.T) {
	credential := &FederatedCredential{Spec: FederatedCredentialSpec{User: "a@example.com", Issuer: "https://token.actions.githubusercontent.com"}}

	attributes := credential.Attributes("user-id", nil)

	require.Equal(t, "https://token.actions.githubusercontent.com", lo.FromPtr(attributes.Issuer))
	require.Nil(t, attributes.Kubernetes)
}
