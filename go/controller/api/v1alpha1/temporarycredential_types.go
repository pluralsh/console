package v1alpha1

import (
	corev1 "k8s.io/api/core/v1"
	"k8s.io/apimachinery/pkg/api/meta"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
)

func init() {
	SchemeBuilder.Register(&TemporaryCredential{}, &TemporaryCredentialList{})
}

// +kubebuilder:object:root=true

// TemporaryCredentialList contains a list of TemporaryCredential resources.
type TemporaryCredentialList struct {
	metav1.TypeMeta `json:",inline"`
	metav1.ListMeta `json:"metadata,omitempty"`
	Items           []TemporaryCredential `json:"items"`
}

// +kubebuilder:object:root=true
// +kubebuilder:resource:scope=Namespaced
// +kubebuilder:subresource:status
// +kubebuilder:printcolumn:name="ID",type="string",JSONPath=".status.id",description="ID of the TemporaryCredential in the Console API."
// +kubebuilder:printcolumn:name="GROUP",type="string",JSONPath=".spec.groupName",description="Kubernetes group carried by fetched credentials"
// +kubebuilder:printcolumn:name="DURATION",type="string",JSONPath=".spec.duration",description="How long a fetched credential lasts"

// TemporaryCredential defines a just-in-time Kubernetes credential that users can request
// for a limited time on a set of clusters, subject to approval.
//
// Every TemporaryCredential is tied to a Kubernetes group named plrl:jit:{name} (see spec.groupName).
// Operators grant that group the permissions they want the credential to carry by binding it with
// ordinary RoleBindings or ClusterRoleBindings on the target clusters, e.g.:
//
//	subjects:
//	- kind: Group
//	  name: plrl:jit:prod-admin
//	  apiGroup: rbac.authorization.k8s.io
//
// The group can never have members, so those bindings stay inert until a user's request for this
// credential is approved by enough approvers and the requester fetches the resulting credential.
// The fetched credential carries the group only for the requested cluster and only for spec.duration.
//
// With spec.targets including CONSOLE, an approved request also makes the group count in Console RBAC
// for the requester while it lasts, so it can be bound in Console policy bindings as well.
type TemporaryCredential struct {
	metav1.TypeMeta   `json:",inline"`
	metav1.ObjectMeta `json:"metadata,omitempty"`

	// Spec reflects a Console API temporary credential spec.
	// +kubebuilder:validation:Required
	Spec TemporaryCredentialSpec `json:"spec"`

	// Status represents the current state of this resource.
	// +kubebuilder:validation:Optional
	Status Status `json:"status,omitempty"`
}

// ConsoleID implements [PluralResource] interface.
func (in *TemporaryCredential) ConsoleID() *string {
	return in.Status.ID
}

// ConsoleName implements [PluralResource] interface.
func (in *TemporaryCredential) ConsoleName() string {
	if in.Spec.Name != nil && len(*in.Spec.Name) > 0 {
		return *in.Spec.Name
	}

	return in.Name
}

func (in *TemporaryCredential) SetCondition(condition metav1.Condition) {
	meta.SetStatusCondition(&in.Status.Conditions, condition)
}

func (in *TemporaryCredential) Diff(hasher Hasher) (changed bool, sha string, err error) {
	currentSha, err := hasher(in.Spec)
	if err != nil {
		return false, "", err
	}

	return !in.Status.IsSHAEqual(currentSha), currentSha, nil
}

// TemporaryCredentialSpec defines the desired state of a TemporaryCredential.
// Note that any change to the credential in the Console API cancels all of its open requests,
// so approvals always apply to the current definition.
//
// The clusters a credential applies to are selected by projectRef, tags and clusterRefs. Each one that
// is set narrows the selection further, and a cluster must match all of them, e.g. projectRef together
// with tags selects only the clusters of that project carrying those tags. At least one of them must be set
// when targets includes KUBERNETES (the default). Credentials targeting only CONSOLE need none.
// +kubebuilder:validation:XValidation:rule="(has(self.targets) && size(self.targets) > 0 && !self.targets.exists(t, t == 'KUBERNETES')) || has(self.projectRef) || (has(self.tags) && size(self.tags) > 0) || (has(self.clusterRefs) && size(self.clusterRefs) > 0)",message="at least one of projectRef, tags or clusterRefs must be set when targets includes KUBERNETES"
type TemporaryCredentialSpec struct {
	// Name of the credential in the Console API. Defaults to metadata.name if not specified.
	// +kubebuilder:validation:Optional
	Name *string `json:"name,omitempty"`

	// Description is a human-readable explanation of what this credential grants, shown to requesters and approvers.
	// +kubebuilder:validation:Optional
	Description *string `json:"description,omitempty"`

	// GroupName is the Kubernetes group fetched credentials carry, it must be named plrl:jit:{name}.
	// Bind it with RoleBindings or ClusterRoleBindings on the target clusters to define what the credential can do.
	// The group can never have members in the Console, so those bindings stay inert until a request
	// for this credential is approved and its credential is fetched.
	// +kubebuilder:validation:Required
	// +kubebuilder:validation:Pattern=`^plrl:jit:[a-zA-Z0-9][a-zA-Z0-9._:-]*$`
	GroupName string `json:"groupName"`

	// Duration is how long a fetched credential lasts, e.g. 30m.
	// The Console caps it at its configured maximum (1h by default).
	// +kubebuilder:validation:Required
	// +kubebuilder:validation:MinLength=1
	Duration string `json:"duration"`

	// ApprovalsRequired is how many distinct approvers must approve a request. Defaults to 1 in the Console.
	// +kubebuilder:validation:Optional
	// +kubebuilder:validation:Minimum=1
	// +kubebuilder:validation:Maximum=10
	ApprovalsRequired *int64 `json:"approvalsRequired,omitempty"`

	// AllowAdminSelfApproval controls whether an admin may approve their own request. Defaults to false.
	// +kubebuilder:validation:Optional
	AllowAdminSelfApproval *bool `json:"allowAdminSelfApproval,omitempty"`

	// Targets are where the credential's plrl:jit:* group counts once a request for it is approved:
	//   - KUBERNETES: the group is carried by the fetched credential (a jwt), for Kubernetes RBAC on the
	//     requested cluster only, until the credential expires. Requests must name a cluster, and at least
	//     one of projectRef, tags or clusterRefs must be set.
	//   - CONSOLE: the group counts in Console RBAC (e.g. policy bindings on Console resources) for the
	//     requester's sessions while the fulfilled request lasts. No cluster selectors are needed.
	// Both can be set at once. Defaults to [KUBERNETES].
	// +kubebuilder:validation:Optional
	// +kubebuilder:validation:MinItems=1
	// +kubebuilder:validation:MaxItems=2
	// +kubebuilder:default={KUBERNETES}
	// +listType=set
	Targets []TemporaryCredentialTarget `json:"targets,omitempty"`

	// ProjectRef references the Project this credential is scoped to. If set, the credential only applies to
	// clusters in that project, further narrowed by tags and clusterRefs if those are set as well.
	// The controller waits until the referenced Project has been synchronized with the Console API.
	// +kubebuilder:validation:Optional
	ProjectRef *corev1.ObjectReference `json:"projectRef,omitempty"`

	// Tags restrict this credential to clusters that carry all of these tags (a map of tag name to value).
	// If set, the credential only applies to matching clusters, within projectRef and clusterRefs if those
	// are set as well.
	// +kubebuilder:validation:Optional
	Tags map[string]string `json:"tags,omitempty"`

	// ClusterRefs references the Cluster resources this credential can be requested for. If set, the
	// credential only applies to these clusters, and only to those of them that also match projectRef
	// and tags if those are set as well.
	// If a reference does not specify a namespace, the namespace of this resource is used.
	// The controller waits until every referenced Cluster has been synchronized with the Console API.
	// +kubebuilder:validation:Optional
	ClusterRefs []corev1.ObjectReference `json:"clusterRefs,omitempty"`

	// RequestBindings define the users and groups who can request this credential.
	// +kubebuilder:validation:Optional
	RequestBindings []Binding `json:"requestBindings,omitempty"`

	// ApproveBindings define the users and groups who can approve requests for this credential.
	// +kubebuilder:validation:Optional
	ApproveBindings []Binding `json:"approveBindings,omitempty"`

	// Reconciliation settings for this resource.
	// Controls drift detection and reconciliation intervals.
	// +kubebuilder:validation:Optional
	Reconciliation *Reconciliation `json:"reconciliation,omitempty"`
}

// TemporaryCredentialTarget is where a TemporaryCredential's group counts.
// +kubebuilder:validation:Enum=KUBERNETES;CONSOLE
type TemporaryCredentialTarget string

const (
	// TemporaryCredentialTargetKubernetes puts the group in a fetched jwt, for Kubernetes RBAC on the requested cluster.
	TemporaryCredentialTargetKubernetes TemporaryCredentialTarget = "KUBERNETES"
	// TemporaryCredentialTargetConsole makes the group count in Console RBAC for the requester's sessions while the request lasts.
	TemporaryCredentialTargetConsole TemporaryCredentialTarget = "CONSOLE"
)
