package controller

import (
	"context"
	"testing"

	"github.com/samber/lo"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	corev1 "k8s.io/api/core/v1"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/runtime"
	"k8s.io/apimachinery/pkg/types"
	"sigs.k8s.io/controller-runtime/pkg/client/fake"

	"github.com/pluralsh/console/go/deployment-operator/api/v1alpha1"
	"github.com/pluralsh/console/go/deployment-operator/pkg/federation"
)

func podSpec() *corev1.PodSpec {
	return &corev1.PodSpec{
		Containers: []corev1.Container{
			{Name: "default", VolumeMounts: []corev1.VolumeMount{{Name: "work", MountPath: "/work"}}},
			{Name: "user-sidecar"},
		},
		InitContainers: []corev1.Container{{Name: "bootstrap"}},
	}
}

func projectedToken(t *testing.T, spec *corev1.PodSpec) *corev1.ServiceAccountTokenProjection {
	t.Helper()
	volumes := lo.Filter(spec.Volumes, func(v corev1.Volume, _ int) bool { return v.Name == workloadTokenVolume })
	require.Len(t, volumes, 1)
	require.NotNil(t, volumes[0].Projected)
	require.Len(t, volumes[0].Projected.Sources, 1)
	return volumes[0].Projected.Sources[0].ServiceAccountToken
}

func mountsToken(c corev1.Container) bool {
	return lo.ContainsBy(c.VolumeMounts, func(m corev1.VolumeMount) bool {
		return m.Name == workloadTokenVolume && m.MountPath == workloadTokenMountPath && m.ReadOnly
	})
}

func TestApplyWorkloadIdentity(t *testing.T) {
	spec := podSpec()
	applyWorkloadIdentity(spec, federation.KindStackRun, "default")

	assert.Equal(t, "plrl-stack-run", spec.ServiceAccountName)

	token := projectedToken(t, spec)
	assert.Equal(t, "plural-stack-run", token.Audience, "minted for the kind's own audience, so it can't be replayed at another kind")
	assert.EqualValues(t, 3600, lo.FromPtr(token.ExpirationSeconds))
	assert.Equal(t, "token", token.Path)

	assert.True(t, mountsToken(spec.Containers[0]))
	assert.True(t, mountsToken(spec.Containers[0]) && len(spec.Containers[0].VolumeMounts) == 2, "the container's own mounts are kept")
	assert.False(t, mountsToken(spec.Containers[1]), "other containers of the pod can't present as the run")
	assert.False(t, mountsToken(spec.InitContainers[0]))
}

func TestApplyWorkloadIdentityMountsEveryNamedContainerIncludingInitContainers(t *testing.T) {
	spec := podSpec()
	applyWorkloadIdentity(spec, federation.KindAgentRun, "bootstrap", "default")

	assert.True(t, mountsToken(spec.InitContainers[0]))
	assert.True(t, mountsToken(spec.Containers[0]))
	assert.False(t, mountsToken(spec.Containers[1]))
	assert.Equal(t, "plural-agent-run", projectedToken(t, spec).Audience)
}

func TestApplyWorkloadIdentityIsIdempotent(t *testing.T) {
	spec := podSpec()
	applyWorkloadIdentity(spec, federation.KindSentinelRun, "default")
	applyWorkloadIdentity(spec, federation.KindSentinelRun, "default")

	assert.Len(t, spec.Volumes, 1)
	assert.Len(t, lo.Filter(spec.Containers[0].VolumeMounts, func(m corev1.VolumeMount, _ int) bool { return m.Name == workloadTokenVolume }), 1)
}

func TestApplyWorkloadIdentityKeepsAServiceAccountAJobSpecChose(t *testing.T) {
	spec := podSpec()
	spec.ServiceAccountName = "terraform-irsa"
	applyWorkloadIdentity(spec, federation.KindStackRun, "default")

	assert.Equal(t, "terraform-irsa", spec.ServiceAccountName)
	assert.Equal(t, "plural-stack-run", projectedToken(t, spec).Audience)
}

func TestApplyWorkloadIdentityReplacesAUserVolumeOfTheSameName(t *testing.T) {
	spec := podSpec()
	spec.Volumes = []corev1.Volume{{Name: workloadTokenVolume, VolumeSource: corev1.VolumeSource{EmptyDir: &corev1.EmptyDirVolumeSource{}}}}
	applyWorkloadIdentity(spec, federation.KindStackRun, "default")

	assert.NotNil(t, projectedToken(t, spec), "a job spec can't swap in a token of its own choosing")
}

func TestEnsureWorkloadServiceAccount(t *testing.T) {
	scheme := runtime.NewScheme()
	require.NoError(t, corev1.AddToScheme(scheme))
	c := fake.NewClientBuilder().WithScheme(scheme).Build()
	ctx := context.Background()

	require.NoError(t, ensureWorkloadServiceAccount(ctx, c, federation.KindStackRun, "ns", &corev1.PodSpec{}))
	require.NoError(t, ensureWorkloadServiceAccount(ctx, c, federation.KindStackRun, "ns", &corev1.PodSpec{}), "creating it again is fine")

	sa := &corev1.ServiceAccount{}
	require.NoError(t, c.Get(ctx, clientKey("ns", "plrl-stack-run"), sa))
	assert.False(t, lo.FromPtr(sa.AutomountServiceAccountToken), "workloads never call the kubernetes api as it")

	// a job spec's own service account is its owner's to create
	require.NoError(t, ensureWorkloadServiceAccount(ctx, c, federation.KindStackRun, "ns", &corev1.PodSpec{ServiceAccountName: "mine"}))
	assert.Error(t, c.Get(ctx, clientKey("ns", "mine"), &corev1.ServiceAccount{}))
}

func TestBuildAgentRunPodGetsItsWorkloadIdentity(t *testing.T) {
	run := &v1alpha1.AgentRun{ObjectMeta: metav1.ObjectMeta{Name: "run", Namespace: "ns"}}
	pod := buildAgentRunPod(run, &v1alpha1.AgentRuntime{})

	assert.Equal(t, "plrl-agent-run", pod.Spec.ServiceAccountName)
	assert.Equal(t, "plural-agent-run", projectedToken(t, &pod.Spec).Audience)

	for _, c := range pod.Spec.Containers {
		assert.False(t, mountsToken(c), "the agent itself never holds the run's credentials: %s", c.Name)
	}
	mounted := lo.Filter(pod.Spec.InitContainers, func(c corev1.Container, _ int) bool { return mountsToken(c) })
	assert.ElementsMatch(t, []string{agentBootstrapContainerName, mcpServerContainerName}, lo.Map(mounted, func(c corev1.Container, _ int) string { return c.Name }))
}

func clientKey(namespace, name string) types.NamespacedName {
	return types.NamespacedName{Namespace: namespace, Name: name}
}

func TestWorkloadIdentitiesAreTheOnesPodsGet(t *testing.T) {
	ids := WorkloadIdentities("plrl-deploy")

	for _, kind := range []string{federation.KindStackRun, federation.KindSentinelRun, federation.KindAgentRun} {
		spec := podSpec()
		applyWorkloadIdentity(spec, kind, "default")
		assert.Equal(t, spec.ServiceAccountName, ids[kind].ServiceAccount, kind)
	}

	// the gateway: the namespace, service account and deployment name its reconciler creates it with
	r := &DevboxRunnerReconciler{Config: DevboxConfig{OperatorNamespace: "plrl-deploy"}}
	tpl := r.gatewayPodTemplate("checksum", nil)
	gw := ids[federation.KindDevboxGateway]
	assert.Equal(t, tpl.Spec.ServiceAccountName, gw.ServiceAccount)
	assert.Equal(t, r.Config.OperatorNamespace, gw.Namespace)
	assert.Equal(t, devboxGatewayName+"-", gw.PodPrefix)
	assert.Empty(t, ids[federation.KindAgentRun].Namespace, "agent runs go in their runtime's namespace")
}
