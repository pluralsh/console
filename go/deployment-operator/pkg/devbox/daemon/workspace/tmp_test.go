package workspace

import (
	"os"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestChmodShared(t *testing.T) {
	dir := t.TempDir()
	require.NoError(t, os.Chmod(dir, 0o777))
	st, err := os.Stat(dir)
	require.NoError(t, err)
	require.Zero(t, st.Mode()&os.ModeSticky, "a volume's directory starts without the sticky bit")

	require.NoError(t, chmodShared(dir))
	st, err = os.Stat(dir)
	require.NoError(t, err)
	require.NotZero(t, st.Mode()&os.ModeSticky)
	require.Equal(t, os.FileMode(0o777), st.Mode()&os.ModePerm)

	// nothing to do the second time
	require.NoError(t, chmodShared(dir))
	require.Error(t, chmodShared(dir+"/missing"))
}
