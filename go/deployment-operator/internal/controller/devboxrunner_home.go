package controller

import (
	"context"
	"fmt"
	"maps"
	"strconv"

	storagev1 "k8s.io/api/storage/v1"
	apierrors "k8s.io/apimachinery/pkg/api/errors"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"sigs.k8s.io/controller-runtime/pkg/client"
	"sigs.k8s.io/controller-runtime/pkg/controller/controllerutil"

	"github.com/pluralsh/console/go/deployment-operator/api/v1alpha1"
	"github.com/pluralsh/console/go/deployment-operator/pkg/devbox/block"
	"github.com/pluralsh/console/go/deployment-operator/pkg/devbox/juicefs"
	"github.com/pluralsh/console/go/deployment-operator/pkg/devbox/substrate/ateapi"
	"github.com/pluralsh/console/go/deployment-operator/pkg/devbox/zerofs"
)

//+kubebuilder:rbac:groups=storage.k8s.io,resources=storageclasses,verbs=get;create;delete

// An external (JuiceFS or ZeroFS) home names the runner's StorageClass in every revision, so the home volume is the
// same across revisions and Substrate lets an instance move between them. A new instance's home still has to start
// from its own revision's golden home, since the golden memory snapshot expects it: the gateway claims the golden
// actor's home as the revision's seed while the golden boot runs, and seeds each new instance's home from it before
// the instance's first resume. Substrate doesn't clone tags of templates with external volumes, so the tag can't.
//
// A Block home still gets a StorageClass of its own per revision, whose seed parameter ties its volumes to the golden
// boot (the block driver snapshots the golden disk as the seed and creates every later home from it), so Block
// instances can't move between revisions yet.

// devboxHomeSeed is the seed of a Block revision's homes.
func devboxHomeSeed(atespace, template string) string {
	return atespace + "." + template
}

// devboxHomeStorageClassName is a revision's own StorageClass: a Block revision's, or a JuiceFS or ZeroFS revision's
// from before the runner-wide class. Both parts are DNS labels, so it's a valid name.
func devboxHomeStorageClassName(atespace, template string) string {
	return "devbox-home." + devboxHomeSeed(atespace, template)
}

// devboxGoldenHomeSeed is the seed a revision's golden home is captured into. Keyed on the template's UID, since
// a claim outlives a failed capture and a template recreated under the same name must be able to claim again; the
// "golden." prefix keeps it apart from the <atespace>.<template> seeds of older revisions and snapshot seeds.
func devboxGoldenHomeSeed(templateUID string) string {
	return "golden." + templateUID
}

// devboxHomeDriver is the CSI driver serving a kind of external home, and the agent-substrate chart value that
// installs it.
func devboxHomeDriver(storage v1alpha1.DevboxHomeStorage) (driver, seedParam, chartValue string) {
	switch storage {
	case v1alpha1.DevboxHomeZeroFS:
		return zerofs.DriverName, zerofs.ParamSeed, "zerofs"
	case v1alpha1.DevboxHomeBlock:
		return block.DriverName, block.ParamSeed, "block"
	}
	return juicefs.DriverName, juicefs.ParamSeed, "juicefs"
}

// checkHomeStorageClass checks that an external home's StorageClass exists and is the driver's, and points a Block
// template's home at its revision's own class, created from it. Substrate reads the class when it creates each
// actor's volumes, so it must exist before the template's golden boot.
func (r *DevboxRunnerReconciler) checkHomeStorageClass(ctx context.Context, runner *v1alpha1.DevboxRunner, template *ateapi.ActorTemplate) error {
	storage := runner.Spec.HomeStorage()
	if !storage.External() {
		return nil
	}
	driver, seedParam, chartValue := devboxHomeDriver(storage)
	sc := &storagev1.StorageClass{}
	if err := r.APIReader.Get(ctx, client.ObjectKey{Name: runner.Spec.HomeStorageClass()}, sc); err != nil {
		if apierrors.IsNotFound(err) {
			return fmt.Errorf("StorageClass %s for %s homes doesn't exist; enable %s in the agent-substrate chart", runner.Spec.HomeStorageClass(), storage, chartValue)
		}
		return fmt.Errorf("reading StorageClass %s: %w", runner.Spec.HomeStorageClass(), err)
	}
	if sc.Provisioner != driver {
		return fmt.Errorf("StorageClass %s is provisioned by %s, not %s", sc.Name, sc.Provisioner, driver)
	}
	if storage == v1alpha1.DevboxHomeBlock {
		if err := blockPreflight(sc); err != nil {
			return err
		}
		return r.ensureBlockHomeStorageClass(ctx, runner, template, sc)
	}
	if sc.Parameters[seedParam] != "" {
		return fmt.Errorf("StorageClass %s sets the %s parameter, which would seed every revision's homes from one golden boot", sc.Name, seedParam)
	}
	return nil
}

// ensureBlockHomeStorageClass creates a Block revision's StorageClass, a copy of the runner's class with the
// revision's seed, and points the template's home at it.
func (r *DevboxRunnerReconciler) ensureBlockHomeStorageClass(ctx context.Context, runner *v1alpha1.DevboxRunner, template *ateapi.ActorTemplate, base *storagev1.StorageClass) error {
	atespace, name := template.GetMetadata().GetAtespace(), template.GetMetadata().GetName()
	params := maps.Clone(base.Parameters)
	if params == nil {
		params = map[string]string{}
	}
	params[block.ParamSeed] = devboxHomeSeed(atespace, name)
	// Substrate never resizes a volume, so the driver grows a home's disk at attach to the largest size any live
	// revision of the runner asks for.
	size := runner.Spec.HomeSize()
	params[block.ParamGroup] = atespace
	params[block.ParamSize] = strconv.FormatInt(size.Value(), 10)
	sc := &storagev1.StorageClass{
		ObjectMeta:    metav1.ObjectMeta{Name: devboxHomeStorageClassName(atespace, name), Labels: map[string]string{v1alpha1.DevboxRunnerNameLabel: runner.Name}},
		Provisioner:   base.Provisioner,
		Parameters:    params,
		ReclaimPolicy: base.ReclaimPolicy,
	}
	if err := controllerutil.SetOwnerReference(runner, sc, r.Scheme); err != nil {
		return err
	}
	if err := r.Create(ctx, sc); err != nil && !apierrors.IsAlreadyExists(err) {
		return fmt.Errorf("creating StorageClass %s: %w", sc.Name, err)
	}
	for _, vol := range template.Volumes {
		if vol.Name == devboxHomeVolume && vol.GetExternal().GetTemplate() != nil {
			vol.External.Template.StorageClassName = sc.Name
		}
	}
	return nil
}

// blockPreflight reads the block driver's check of its provider off its StorageClass.
func blockPreflight(sc *storagev1.StorageClass) error {
	provider, preflight := sc.Annotations[block.AnnotationProvider], sc.Annotations[block.AnnotationPreflight]
	switch preflight {
	case block.PreflightOK:
		return nil
	case "":
		return fmt.Errorf("the block driver hasn't checked its provider yet (no %s annotation on StorageClass %s); check the devbox-block-controller pods", block.AnnotationPreflight, sc.Name)
	}
	return fmt.Errorf("block storage provider %s can't serve homes: %s", provider, preflight)
}

// deleteHomeStorageClass removes the StorageClass of its own that a collected revision had: a Block revision's, or
// a JuiceFS or ZeroFS revision's from before the runner-wide class.
// TODO: delete collected revisions' seeds too (<atespace>.<template> and golden.<template uid>); they stay in JuiceFS,
// the ZeroFS bucket or as block snapshots until then, and a ZeroFS seed is a full copy of the golden home.
func (r *DevboxRunnerReconciler) deleteHomeStorageClass(ctx context.Context, atespace, template string) error {
	sc := &storagev1.StorageClass{ObjectMeta: metav1.ObjectMeta{Name: devboxHomeStorageClassName(atespace, template)}}
	if err := r.Delete(ctx, sc); client.IgnoreNotFound(err) != nil {
		return fmt.Errorf("deleting StorageClass %s: %w", sc.Name, err)
	}
	return nil
}
