package v1alpha1

import (
	v1 "k8s.io/api/core/v1"
	"k8s.io/apimachinery/pkg/api/meta"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/runtime"
)

// ServiceContextSpec defines the desired state of the ServiceContext.
type ServiceContextSpec struct {
	// Name of this service context.
	// If not provided, the name from ServiceContext.ObjectMeta will be used.
	// +kubebuilder:validation:Optional
	Name *string `json:"name,omitempty"`

	// Configuration is a reusable configuration context that can include any JSON-compatible configuration data
	// that needs to be shared across multiple services.
	Configuration runtime.RawExtension `json:"configuration,omitempty"`

	// ConfigMapRef references a ConfigMap containing configuration data to merge into the Configuration.
	// The keys and values from the ConfigMap will be merged into the Configuration JSON.
	// ConfigMapRef and ConfigMapRefs are mutually exclusive.
	// +kubebuilder:validation:Optional
	ConfigMapRef *v1.ObjectReference `json:"configMapRef,omitempty"`

	// ConfigMapRefs references ConfigMaps containing configuration data to merge into the Configuration.
	// Sources are processed in order and later sources overwrite earlier values at the same top-level key.
	// A scoped source is placed under its scope key while an unscoped source merges its keys at the top level.
	// +kubebuilder:validation:Optional
	ConfigMapRefs []ConfigMapReference `json:"configMapRefs,omitempty"`

	// SecretRef references a Secret containing configuration data to merge into the Configuration.
	// The keys and values from the Secret will be merged into the Configuration JSON.
	// The secret must be in the same namespace as this resource, unless the controller runs with --allow-cross-namespace-secrets.
	// +kubebuilder:validation:Optional
	SecretRef *v1.SecretReference `json:"secretRef,omitempty"`

	// ProjectRef references the project this service context belongs to.
	// If not provided, it will use the default project.
	// +kubebuilder:validation:Optional
	ProjectRef *v1.ObjectReference `json:"projectRef,omitempty"`

	// Reconciliation settings for this resource.
	// Controls drift detection and reconciliation intervals.
	// +kubebuilder:validation:Optional
	Reconciliation *Reconciliation `json:"reconciliation,omitempty"`
}

// ConfigMapReference identifies a ConfigMap source for a ServiceContext configuration.
type ConfigMapReference struct {
	// Name is the name of the referenced ConfigMap.
	// +kubebuilder:validation:MinLength=1
	Name string `json:"name"`

	// Namespace is the namespace of the referenced ConfigMap. If omitted, the ServiceContext namespace is used.
	// +kubebuilder:validation:Optional
	Namespace string `json:"namespace,omitempty"`

	// Scope places this ConfigMap's data beneath this top-level configuration key. If omitted, data is merged flat.
	// +kubebuilder:validation:Optional
	Scope string `json:"scope,omitempty"`
}

// +kubebuilder:object:root=true
// +kubebuilder:subresource:status
// +kubebuilder:resource:scope=Namespaced
// +kubebuilder:subresource:status
// +kubebuilder:printcolumn:name="ID",type="string",JSONPath=".status.id",description="ID in the Console API."
// +kubebuilder:printcolumn:name="READONLY",type="boolean",JSONPath=".status.readonly",description="Flag indicating if the object is read-only"

// ServiceContext provides a reusable bundle of configuration. It enables sharing configuration data across multiple services.
// This is particularly useful for passing outputs from infrastructure-as-code tools to Kubernetes services.
type ServiceContext struct {
	metav1.TypeMeta   `json:",inline"`
	metav1.ObjectMeta `json:"metadata,omitempty"`

	Spec   ServiceContextSpec `json:"spec,omitempty"`
	Status Status             `json:"status,omitempty"`
}

// SetReadOnlyStatus sets the read-only status of the ServiceContext.
func (in *ServiceContext) SetReadOnlyStatus(readOnly bool) {
	in.Status.ReadOnly = readOnly
}

// +kubebuilder:object:root=true

// ServiceContextList contains a list of ServiceContext resources.
type ServiceContextList struct {
	metav1.TypeMeta `json:",inline"`
	metav1.ListMeta `json:"metadata,omitempty"`
	Items           []ServiceContext `json:"items"`
}

func (s *ServiceContext) SetCondition(condition metav1.Condition) {
	meta.SetStatusCondition(&s.Status.Conditions, condition)
}

// ConsoleID implements NamespacedPluralResource interface
func (s *ServiceContext) ConsoleID() *string {
	return s.Status.ID
}

func (s *ServiceContext) ConsoleName() string {
	if s.Spec.Name != nil && len(*s.Spec.Name) > 0 {
		return *s.Spec.Name
	}

	return s.Name
}

func (s *ServiceContext) ProjectName() string {
	if s.Spec.ProjectRef == nil {
		return ""
	}

	return s.Spec.ProjectRef.Name
}

func (s *ServiceContext) HasProjectRef() bool {
	return s.Spec.ProjectRef != nil
}

func (s *ServiceContext) Diff(hasher Hasher) (changed bool, sha string, err error) {
	currentSha, err := hasher(s.Spec)
	if err != nil {
		return false, "", err
	}

	return !s.Status.IsSHAEqual(currentSha), currentSha, nil
}

func (s *ServiceContext) DriftDetect() bool {
	// default to true
	if s.Spec.Reconciliation != nil && s.Spec.Reconciliation.DriftDetection != nil {
		return *s.Spec.Reconciliation.DriftDetection
	}

	return true
}

func init() {
	SchemeBuilder.Register(&ServiceContext{}, &ServiceContextList{})
}
