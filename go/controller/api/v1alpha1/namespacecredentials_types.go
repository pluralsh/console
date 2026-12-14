package v1alpha1

import (
	corev1 "k8s.io/api/core/v1"
	"k8s.io/apimachinery/pkg/api/meta"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
)

func init() {
	SchemeBuilder.Register(&NamespaceCredentials{}, &NamespaceCredentialsList{})
}

// +kubebuilder:object:root=true

// NamespaceCredentialsList contains a list of NamespaceCredentials resources.
type NamespaceCredentialsList struct {
	metav1.TypeMeta `json:",inline"`
	metav1.ListMeta `json:"metadata,omitempty"`

	Items []NamespaceCredentials `json:"items"`
}

// +kubebuilder:object:root=true
// +kubebuilder:resource:scope=Cluster
// +kubebuilder:subresource:status

// NamespaceCredentials enables secure multi-tenancy by overriding operator credentials at the namespace level.
// It connects specific namespaces with credentials from a secret reference, allowing fine-grained control over
// resource reconciliation permissions. This prevents GitOps from becoming implicit God-mode by ensuring operators
// use bounded credentials for specific namespaces, supporting the principle of least privilege in enterprise
// fleet management scenarios.
type NamespaceCredentials struct {
	metav1.TypeMeta   `json:",inline"`
	metav1.ObjectMeta `json:"metadata,omitempty"`

	// +kubebuilder:validation:Required
	Spec NamespaceCredentialsSpec `json:"spec"`

	// +kubebuilder:validation:Optional
	Status NamespaceCredentialsStatus `json:"status,omitempty"`
}

func (in *NamespaceCredentials) SetCondition(condition metav1.Condition) {
	meta.SetStatusCondition(&in.Status.Conditions, condition)
}

// NamespaceCredentialsSpec defines the desired state of the NamespaceCredentials resource.
// +kubebuilder:validation:XValidation:rule="has(self.secretRef) || has(self.federation)",message="set secretRef, federation or both"
type NamespaceCredentialsSpec struct {
	// Namespaces specifies the list of Kubernetes namespaces that will use these credentials
	// during resource reconciliation, enabling namespace-level credential isolation.
	// +kubebuilder:validation:Required
	Namespaces []string `json:"namespaces"`

	// SecretRef references a Secret containing a console access token that operators will use
	// when reconciling resources within the specified namespaces, overriding default operator credentials.
	// Optional when Federation is set, in which case it is only used while the controller can't federate.
	// +kubebuilder:validation:Optional
	SecretRef *corev1.SecretReference `json:"secretRef,omitempty"`

	// Federation authenticates these namespaces as a console user with the controller's own service account token,
	// which the console exchanges for a short lived token of that user, so no static token has to be created, stored
	// or rotated. The controller materializes a FederatedCredential for it, see NamespaceCredentialsFederation.
	// It needs the controller to be federated itself (a federation token file), and takes precedence over SecretRef.
	// +kubebuilder:validation:Optional
	Federation *NamespaceCredentialsFederation `json:"federation,omitempty"`

	// Reconciliation settings for this resource.
	// Controls drift detection and reconciliation intervals.
	// +kubebuilder:validation:Optional
	Reconciliation *Reconciliation `json:"reconciliation,omitempty"`
}

// NamespaceCredentialsFederation is the console user a NamespaceCredentials' namespaces are reconciled as, without a token.
// The controller makes a FederatedCredential of it (named after the NamespaceCredentials and owned by it) for the
// service account the controller runs as, which is Kubernetes, and exchanges its own service account token for the user's.
type NamespaceCredentialsFederation struct {
	// User is the email of the console user, or service account, the namespaces are reconciled as.
	// +kubebuilder:validation:Required
	// +kubebuilder:validation:MinLength=1
	User string `json:"user"`

	// Kubernetes is the service account the controller runs as, which its token is for: the handle of the cluster it is in (the
	// management cluster) and the namespace and name of the account.
	// +kubebuilder:validation:Required
	Kubernetes FederatedCredentialKubernetes `json:"kubernetes"`

	// Scopes limit the tokens the user is given, as FederatedCredential scopes do. Leave empty for the user's own permissions.
	// +kubebuilder:validation:Optional
	Scopes []string `json:"scopes,omitempty"`
}

type NamespaceCredentialsStatus struct {
	// TokenSHA contains SHA of last token seen.
	// +kubebuilder:validation:Optional
	// +kubebuilder:validation:Type:=string
	TokenSHA *string `json:"tokenSHA,omitempty"`

	// Conditions represent the observations of a NamespaceCredentials current state.
	// +patchMergeKey=type
	// +patchStrategy=merge
	// +listType=map
	// +listMapKey=type
	Conditions []metav1.Condition `json:"conditions,omitempty" patchStrategy:"merge" patchMergeKey:"type"`
}

func (p *NamespaceCredentialsStatus) IsStatusConditionTrue(condition ConditionType) bool {
	return meta.IsStatusConditionTrue(p.Conditions, condition.String())
}
