package controller

import (
	"context"

	"github.com/pluralsh/console/go/controller/internal/common"
	"github.com/samber/lo"
	corev1 "k8s.io/api/core/v1"
	v1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/runtime"
	ctrl "sigs.k8s.io/controller-runtime"
	"sigs.k8s.io/controller-runtime/pkg/builder"
	"sigs.k8s.io/controller-runtime/pkg/client"
	"sigs.k8s.io/controller-runtime/pkg/controller"
	"sigs.k8s.io/controller-runtime/pkg/controller/controllerutil"
	"sigs.k8s.io/controller-runtime/pkg/log"
	"sigs.k8s.io/controller-runtime/pkg/predicate"
	"sigs.k8s.io/controller-runtime/pkg/reconcile"

	"github.com/pluralsh/console/go/controller/internal/credentials"

	"github.com/pluralsh/console/go/controller/api/v1alpha1"
	consoleclient "github.com/pluralsh/console/go/controller/internal/client"
	"github.com/pluralsh/console/go/controller/internal/utils"
)

const (
	NamespaceCredentialsFinalizer = "deployments.plural.sh/namespace-credentials-protection"
)

// NamespaceCredentialsReconciler reconciles a v1alpha1.NamespaceCredentials object.
// Implements reconcile.Reconciler and types.Controller
type NamespaceCredentialsReconciler struct {
	client.Client
	ConsoleClient    consoleclient.ConsoleClient
	Scheme           *runtime.Scheme
	CredentialsCache credentials.NamespaceCredentialsCache
}

// +kubebuilder:rbac:groups=deployments.plural.sh,resources=namespacecredentialss,verbs=get;list;watch;create;update;patch;delete
// +kubebuilder:rbac:groups=deployments.plural.sh,resources=namespacecredentialss/status,verbs=get;update;patch
// +kubebuilder:rbac:groups=deployments.plural.sh,resources=namespacecredentialss/finalizers,verbs=update
// +kubebuilder:rbac:groups=core,resources=secrets,verbs=get;list;watch;patch

// Reconcile is part of the main kubernetes reconciliation loop which aims to sync v1alpha1.NamespaceCredentials
// with a global credentials map that will be later used by other reconcilers.
func (r *NamespaceCredentialsReconciler) Reconcile(ctx context.Context, req reconcile.Request) (_ reconcile.Result, reterr error) {
	logger := log.FromContext(ctx)

	nc := new(v1alpha1.NamespaceCredentials)
	if err := r.Get(ctx, req.NamespacedName, nc); err != nil {
		return ctrl.Result{}, client.IgnoreNotFound(err)
	}

	scope, err := common.NewDefaultScope(ctx, r.Client, nc)
	if err != nil {
		logger.Error(err, "failed to create scope")
		return ctrl.Result{}, err
	}
	defer func() {
		if err := scope.PatchObject(); err != nil && reterr == nil {
			reterr = err
		}
	}()

	utils.MarkCondition(nc.SetCondition, v1alpha1.ReadyConditionType, v1.ConditionFalse, v1alpha1.ReadyConditionReason, "")

	// If the object is not being deleted and if it does not have our finalizer, then lets add the finalizer.
	// This is equivalent to registering our finalizer.
	if nc.DeletionTimestamp.IsZero() && !controllerutil.ContainsFinalizer(nc, NamespaceCredentialsFinalizer) {
		controllerutil.AddFinalizer(nc, NamespaceCredentialsFinalizer)
	}

	// If the object is being deleted, cleanup, remove the finalizer and stop reconciliation.
	if !nc.DeletionTimestamp.IsZero() {
		r.CredentialsCache.RemoveNamespaceCredentials(nc)
		r.removeFederation(ctx, nc)
		controllerutil.RemoveFinalizer(nc, NamespaceCredentialsFinalizer)
		return ctrl.Result{}, nil
	}

	// Have the console let the controller act as the user, so the namespaces' token is exchanged for rather than stored.
	// The secret, if there is one, is what's used until that works.
	if nc.Spec.Federation != nil && r.CredentialsCache.CanFederate() {
		if err := r.ConsoleClient.EnsureManagementCredential(nc.Spec.Federation.Email, nc.Spec.Federation.Scopes); err != nil {
			if nc.Spec.SecretRef == nil {
				return common.HandleRequeue(nil, err, nc.SetCondition)
			}
			logger.Error(err, "could not federate with the console, using the secret's token", "user", nc.Spec.Federation.Email)
		}
	}

	// Try to add namespace credentials to cache.
	token, err := r.CredentialsCache.AddNamespaceCredentials(nc)
	if err != nil {
		return common.HandleRequeue(nil, err, nc.SetCondition)
	}
	if token != "" {
		nc.Status.TokenSHA = lo.ToPtr(utils.HashString(token))
	} else {
		nc.Status.TokenSHA = nil
	}

	utils.MarkTrue(nc.SetCondition, v1alpha1.SynchronizedConditionType, v1alpha1.SynchronizedConditionReason, "")
	utils.MarkCondition(nc.SetCondition, v1alpha1.ReadyConditionType, v1.ConditionTrue, v1alpha1.ReadyConditionReason, "")
	return nc.Spec.Reconciliation.Requeue(), nil
}

// removeFederation stops the controller acting as the user of a deleted NamespaceCredentials, unless another still names them.
func (r *NamespaceCredentialsReconciler) removeFederation(ctx context.Context, nc *v1alpha1.NamespaceCredentials) {
	if nc.Spec.Federation == nil || !r.CredentialsCache.CanFederate() {
		return
	}

	logger := log.FromContext(ctx)
	list := new(v1alpha1.NamespaceCredentialsList)
	if err := r.List(ctx, list); err != nil {
		logger.Error(err, "could not list NamespaceCredentials, leaving the console's credential for the user", "user", nc.Spec.Federation.Email)
		return
	}
	for _, other := range list.Items {
		if other.Name != nc.Name && other.DeletionTimestamp.IsZero() && other.Spec.Federation != nil &&
			other.Spec.Federation.Email == nc.Spec.Federation.Email {
			return
		}
	}

	if err := r.ConsoleClient.DeleteManagementCredential(nc.Spec.Federation.Email); err != nil {
		logger.Error(err, "could not remove the console's credential for the user", "user", nc.Spec.Federation.Email)
	}
}

// SetupWithManager is responsible for initializing new reconciler within provided ctrl.Manager.
func (r *NamespaceCredentialsReconciler) SetupWithManager(mgr ctrl.Manager) error {
	mgr.GetLogger().Info("Starting reconciler", "reconciler", "namespacecredentials_reconciler")
	return ctrl.NewControllerManagedBy(mgr).
		WithOptions(controller.Options{MaxConcurrentReconciles: 1}).
		Watches(&corev1.Secret{}, utils.OwnerRefAnnotationEventHandler(r.Client, new(v1alpha1.NamespaceCredentials))).
		For(&v1alpha1.NamespaceCredentials{}, builder.WithPredicates(predicate.GenerationChangedPredicate{})).
		Complete(r)
}
