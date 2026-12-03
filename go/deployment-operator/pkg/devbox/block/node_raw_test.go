package block

import (
	"context"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/container-storage-interface/spec/lib/go/csi"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"

	"github.com/pluralsh/console/go/deployment-operator/pkg/devbox/dm"
)

// fakeRaw maps devices onto slots by their minor number, and links a device once its path is in devices.
type fakeRaw struct {
	mu       sync.Mutex
	devices  map[string]uint32
	mapped   map[uint32]string
	open     map[string]int
	prepared []string
	unmapped []string
}

func (f *fakeRaw) Device(path string) (uint32, uint32, int64, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	minor, ok := f.devices[path]
	if !ok {
		return 0, 0, 0, os.ErrNotExist
	}
	return 259, minor, 10 << 30, nil
}

func (f *fakeRaw) Map(_, minor uint32, _ int64) (dm.Device, error) {
	name, ok := f.mapped[minor]
	if !ok {
		name = dm.SlotName(len(f.mapped))
		f.mapped[minor] = name
	}
	return dm.Device{Name: name, Major: 253, Minor: 10 + minor, OpenCount: f.open[name]}, nil
}

func (f *fakeRaw) Unmap(slot dm.Device) error {
	if f.open[slot.Name] > 0 {
		return dm.ErrSlotBusy
	}
	f.unmapped = append(f.unmapped, slot.Name)
	return nil
}

func (f *fakeRaw) Prepare(node string, _ Owner) error {
	f.prepared = append(f.prepared, node)
	return nil
}

func blockCapability() *csi.VolumeCapability {
	return &csi.VolumeCapability{
		AccessType: &csi.VolumeCapability_Block{Block: &csi.VolumeCapability_BlockVolume{}},
		AccessMode: &csi.VolumeCapability_AccessMode{Mode: csi.VolumeCapability_AccessMode_SINGLE_NODE_WRITER},
	}
}

func TestNodeMapsBlockVolumesOntoSlots(t *testing.T) {
	ctx := context.Background()
	n, m, root := newTestNode(t)
	n.DevRoot = "/host/dev"
	n.MountWait = time.Minute
	raw := &fakeRaw{devices: map[string]uint32{}, mapped: map[uint32]string{}, open: map[string]int{}}
	n.Raw = raw
	source := "pods/0b9f/volumeDevices/kubernetes.io~csi/pvc-1"
	staging := filepath.Join(root, "ate/volumes/a1/staging")
	target := filepath.Join(root, "ate/actors/a1/volumes/home")
	go func() {
		time.Sleep(10 * time.Millisecond)
		raw.mu.Lock()
		raw.devices[filepath.Join(n.KubeletRoot, source)] = 3
		raw.mu.Unlock()
	}()

	stage := &csi.NodeStageVolumeRequest{
		VolumeId: "substrate-a1-home", StagingTargetPath: staging, VolumeCapability: blockCapability(),
		PublishContext: map[string]string{PublishContextSource: source},
	}
	if _, err := n.NodeStageVolume(ctx, stage); err != nil {
		t.Fatalf("staging should wait for the kubelet to link the disk: %v", err)
	}
	if len(raw.prepared) != 1 || raw.prepared[0] != "/host/dev/dm-13" {
		t.Fatalf("the home should be prepared on the slot, got %v", raw.prepared)
	}
	if ok, _ := m.IsMounted(staging); ok {
		t.Fatal("a block volume's staging path isn't mounted")
	}
	if _, err := n.NodeStageVolume(ctx, stage); err != nil || len(raw.prepared) != 1 {
		t.Fatalf("staging again should leave the home alone: %v, prepared %v", err, raw.prepared)
	}

	publish := &csi.NodePublishVolumeRequest{
		VolumeId: "substrate-a1-home", StagingTargetPath: staging, TargetPath: target, VolumeCapability: blockCapability(),
	}
	if _, err := n.NodePublishVolume(ctx, publish); err != nil {
		t.Fatal(err)
	}
	if got := m.mounts[target].source; got != "/host/dev/dm-13" {
		t.Fatalf("publish should bind-mount the slot's node, got %q", got)
	}
	if fi, err := os.Stat(target); err != nil || fi.IsDir() {
		t.Fatalf("the target should be a file: %v", err)
	}
	if _, err := n.NodeUnpublishVolume(ctx, &csi.NodeUnpublishVolumeRequest{VolumeId: "substrate-a1-home", TargetPath: target}); err != nil {
		t.Fatal(err)
	}

	unstage := &csi.NodeUnstageVolumeRequest{VolumeId: "substrate-a1-home", StagingTargetPath: staging}
	raw.open[dm.SlotName(0)] = 1
	if _, err := n.NodeUnstageVolume(ctx, unstage); status.Code(err) != codes.Unavailable {
		t.Fatalf("unstaging while the hypervisor holds the slot = %v, want Unavailable", err)
	}
	raw.open[dm.SlotName(0)] = 0
	if _, err := n.NodeUnstageVolume(ctx, unstage); err != nil {
		t.Fatal(err)
	}
	if len(raw.unmapped) != 1 || raw.unmapped[0] != dm.SlotName(0) {
		t.Fatalf("unstaging should free the slot, got %v", raw.unmapped)
	}
	if _, err := n.NodeUnstageVolume(ctx, unstage); err != nil || len(raw.unmapped) != 1 {
		t.Fatalf("unstaging again = %v, unmapped %v", err, raw.unmapped)
	}
}

func TestNodeRefusesBlockVolumesWithoutSlots(t *testing.T) {
	n, _, root := newTestNode(t)
	_, err := n.NodeStageVolume(context.Background(), &csi.NodeStageVolumeRequest{
		VolumeId: "substrate-a1-home", StagingTargetPath: filepath.Join(root, "ate/volumes/a1/staging"), VolumeCapability: blockCapability(),
		PublishContext: map[string]string{PublishContextSource: "pods/0b9f/volumeDevices/kubernetes.io~csi/pvc-1"},
	})
	if status.Code(err) != codes.FailedPrecondition {
		t.Fatalf("staging a block volume without slots = %v, want FailedPrecondition", err)
	}
}

func TestClassifyHome(t *testing.T) {
	ext := make([]byte, 4096)
	ext[1080], ext[1081] = 0x53, 0xef
	other := make([]byte, 4096)
	other[0] = 0xeb
	for _, tc := range []struct {
		head []byte
		want homeKind
	}{{make([]byte, 4096), homeBlank}, {ext, homeExt}, {other, homeOther}} {
		if got := classifyHome(tc.head); got != tc.want {
			t.Errorf("classifyHome() = %v, want %v", got, tc.want)
		}
	}
}
