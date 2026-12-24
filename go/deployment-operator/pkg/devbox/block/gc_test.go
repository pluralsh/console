package block

import (
	"context"
	"testing"

	storagev1 "k8s.io/api/storage/v1"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"sigs.k8s.io/controller-runtime/pkg/client/fake"
)

func TestLiveSeedsAreNamedByParametersAndTheSeedsAnnotation(t *testing.T) {
	class := func(name, provisioner, seed, annotation string) *storagev1.StorageClass {
		sc := &storagev1.StorageClass{ObjectMeta: metav1.ObjectMeta{Name: name}, Provisioner: provisioner, Parameters: map[string]string{}}
		if seed != "" {
			sc.Parameters[ParamSeed] = seed
		}
		if annotation != "" {
			sc.Annotations = map[string]string{AnnotationSeeds: annotation}
		}
		return sc
	}
	c := fake.NewClientBuilder().WithObjects(
		class("devbox-home.ns.tmpl-1", DriverName, "ns.tmpl-1", ""),
		class("devbox-home.ns.21474836480", DriverName, "", "golden.uid-1,golden.uid-2"),
		class("other", "ebs.csi.aws.com", "foreign", "golden.foreign"),
	).Build()
	live, err := KubeLiveSeeds(c)(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	want := map[string]bool{"ns.tmpl-1": true, "golden.uid-1": true, "golden.uid-2": true}
	if len(live) != len(want) {
		t.Fatalf("live = %v, want %v", live, want)
	}
	for s := range want {
		if !live[s] {
			t.Fatalf("live = %v, want %v", live, want)
		}
	}
}
