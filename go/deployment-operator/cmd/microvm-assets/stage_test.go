package main

import (
	"crypto/sha256"
	"encoding/hex"
	"testing"
)

func TestUpperDiskImageMatchesChart(t *testing.T) {
	digests, err := loadDigests("../../../../charts/agent-substrate/files/sandboxconfig/microvm.yaml")
	if err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256(upperDiskImage)
	got := hex.EncodeToString(sum[:])
	for _, arch := range []string{"amd64", "arm64"} {
		if want := digests[arch][upperDiskAsset]; got != want {
			t.Errorf("%s: embedded upper disk sha256 = %s, the chart's SandboxConfig pins %q", arch, got, want)
		}
	}
}

func TestPinnedAssets(t *testing.T) {
	required := map[string]string{
		"cloud-hypervisor": "a",
		"virtiofsd":        "b",
		"kata-kernel":      "c",
		"kata-image":       "d",
	}

	got, err := pinnedAssets("amd64", required)
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := got[upperDiskAsset]; ok || len(got) != len(required) {
		t.Errorf("without an upper disk digest, pinnedAssets = %v; want the four required assets", got)
	}

	withUpper := map[string]string{upperDiskAsset: "e"}
	for k, v := range required {
		withUpper[k] = v
	}
	if got, err := pinnedAssets("amd64", withUpper); err != nil || got[upperDiskAsset] != upperDiskFile {
		t.Errorf("with an upper disk digest, pinnedAssets = %v, %v; want it staged from %s", got, err, upperDiskFile)
	}

	delete(required, "kata-image")
	if _, err := pinnedAssets("amd64", required); err == nil {
		t.Error("pinnedAssets succeeded without a kata-image digest")
	}
}
