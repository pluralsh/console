package v1alpha1

import (
	"testing"

	"github.com/samber/lo"
)

func TestSecuritySettingsAttributes(t *testing.T) {
	var unset *SecuritySettings
	if unset.Attributes() != nil {
		t.Fatal("unset security settings must not send attributes, so console keeps what it has")
	}

	attrs := (&SecuritySettings{ProhibitStaticTokens: lo.ToPtr(true)}).Attributes()
	if attrs == nil || !lo.FromPtr(attrs.ProhibitStaticTokens) {
		t.Fatalf("expected prohibitStaticTokens to be sent, got %+v", attrs)
	}

	attrs = (&SecuritySettings{ProhibitUnscopedTokens: lo.ToPtr(true)}).Attributes()
	if attrs == nil || !lo.FromPtr(attrs.ProhibitUnscopedTokens) || attrs.ProhibitStaticTokens != nil {
		t.Fatalf("expected only prohibitUnscopedTokens to be sent, got %+v", attrs)
	}
}
