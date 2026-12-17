package terraform

import (
	"testing"

	"github.com/stretchr/testify/require"
)

func TestWithLockTimeout(t *testing.T) {
	for _, key := range []string{"TF_CLI_ARGS", "TF_CLI_ARGS_init", "TF_CLI_ARGS_plan", "TF_CLI_ARGS_apply", "TF_CLI_ARGS_destroy"} {
		t.Setenv(key, "")
	}

	for _, cmd := range []string{"init", "plan", "apply", "destroy"} {
		require.Equal(t, []string{cmd, "-lock-timeout=1m"}, WithLockTimeout([]string{cmd}, nil))
	}

	args := []string{"apply", "terraform.tfplan"}
	require.Equal(t, []string{"apply", "-lock-timeout=1m", "terraform.tfplan"}, WithLockTimeout(args, nil))
	require.Equal(t, []string{"apply", "terraform.tfplan"}, args)
	for _, original := range [][]string{
		nil, {"show", "-json"}, {"plan", "-lock=false"}, {"plan", "-lock-timeout=0s"}, {"apply", "--lock-timeout", "5m", "terraform.tfplan"},
	} {
		require.Equal(t, original, WithLockTimeout(original, nil))
	}

	for _, key := range []string{"TF_CLI_ARGS", "TF_CLI_ARGS_apply"} {
		t.Run(key, func(t *testing.T) {
			require.Equal(t, args, WithLockTimeout(args, []string{key + "=-no-color -lock-timeout=5m"}))
			require.Equal(t, args, WithLockTimeout(args, []string{key + "='-lock-timeout=5m'"}))
			require.Contains(t, WithLockTimeout(args, []string{key + "=-var-file=db-lock-timeout.tfvars"}), "-lock-timeout=1m")
			t.Setenv(key, "-lock-timeout=0s")
			require.Equal(t, args, WithLockTimeout(args, nil))
			require.Contains(t, WithLockTimeout(args, []string{key + "=-no-color"}), "-lock-timeout=1m")
		})
	}
}
