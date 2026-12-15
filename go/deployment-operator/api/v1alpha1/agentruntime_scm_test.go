package v1alpha1

import (
	"testing"

	"github.com/samber/lo"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
)

func TestAgentRuntimeAttributesScmConnections(t *testing.T) {
	runtime := &AgentRuntime{
		ObjectMeta: metav1.ObjectMeta{Name: "claude"},
		Spec: AgentRuntimeSpec{
			ScmConnection:            lo.ToPtr("github"),
			AdditionalScmConnections: []string{"gitlab", "ghe"},
		},
	}
	attrs := runtime.Attributes()
	if lo.FromPtr(attrs.ScmConnection) != "github" {
		t.Fatalf("scm connection %v", attrs.ScmConnection)
	}
	if got := lo.FromSlicePtr(attrs.AdditionalScmConnections); len(got) != 2 || got[0] != "gitlab" || got[1] != "ghe" {
		t.Fatalf("additional scm connections %v, want them in order", got)
	}

	runtime.Spec.AdditionalScmConnections = nil
	if attrs := runtime.Attributes(); attrs.AdditionalScmConnections != nil {
		t.Fatalf("additional scm connections %v, want none sent", attrs.AdditionalScmConnections)
	}
}
