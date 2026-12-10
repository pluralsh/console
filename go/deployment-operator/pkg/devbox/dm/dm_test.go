package dm

import (
	"errors"
	"fmt"
	"testing"
)

func TestRequestAndReplyLayout(t *testing.T) {
	buf, err := request("ate-blk-3", flagStatusTable, LinearTarget(259, 4, 41943040))
	if err != nil {
		t.Fatal(err)
	}
	if got := order.Uint32(buf[offDataStart:]); got != ioctlSize {
		t.Errorf("data start = %d, want %d", got, ioctlSize)
	}
	if got := cString(buf[offName : offName+nameLen]); got != "ate-blk-3" {
		t.Errorf("name = %q", got)
	}
	got, err := table(buf)
	if err != nil {
		t.Fatal(err)
	}
	if want := (Target{Length: 41943040, Type: "linear", Params: "259:4 0"}); got != want {
		t.Errorf("table = %+v, want %+v", got, want)
	}
	if next := order.Uint32(buf[ioctlSize+20:]); next%8 != 0 || next < targetSpecSize+uint32(len("259:4 0"))+1 {
		t.Errorf("next = %d, want 8-aligned past the parameters", next)
	}

	// huge_encode_dev of 253:300.
	order.PutUint64(buf[offDev:], uint64(300&0xff)|uint64(253)<<8|uint64(300&^0xff)<<12)
	order.PutUint32(buf[offOpenCount:], 2)
	if d := device(buf); d.Major != 253 || d.Minor != 300 || d.OpenCount != 2 || d.Node() != "/dev/dm-300" {
		t.Errorf("device = %+v (%s)", d, d.Node())
	}

	if _, err := request(string(make([]byte, nameLen)), 0, Target{}); err == nil {
		t.Error("request accepted a name too long for dm_ioctl")
	}
}

func TestLinearSource(t *testing.T) {
	for _, tc := range []struct {
		target       Target
		major, minor uint32
		ok           bool
	}{
		{LinearTarget(259, 1, 8), 259, 1, true},
		{ErrorTarget(), 0, 0, false},
		{Target{Type: "linear", Params: "259:1 2048"}, 0, 0, false},
	} {
		major, minor, ok := tc.target.LinearSource()
		if major != tc.major || minor != tc.minor || ok != tc.ok {
			t.Errorf("%+v.LinearSource() = %d:%d %v", tc.target, major, minor, ok)
		}
	}
}

type fakeMapper struct {
	devs    map[string]*fakeDev
	reloads []string
}

type fakeDev struct {
	minor  uint32
	open   int
	target Target
}

func newFake() *fakeMapper { return &fakeMapper{devs: map[string]*fakeDev{}} }

func (f *fakeMapper) Status(name string) (Device, error) {
	d, ok := f.devs[name]
	if !ok {
		return Device{}, fmt.Errorf("%s: %w", name, ErrNotFound)
	}
	return Device{Name: name, Major: 253, Minor: d.minor, OpenCount: d.open}, nil
}

func (f *fakeMapper) Create(name string, target Target) (Device, error) {
	f.devs[name] = &fakeDev{minor: uint32(len(f.devs)), target: target}
	return f.Status(name)
}

func (f *fakeMapper) Reload(name string, target Target) error {
	f.devs[name].target = target
	f.reloads = append(f.reloads, name)
	return nil
}

func (f *fakeMapper) Table(name string) (Target, error) { return f.devs[name].target, nil }

func TestSlots(t *testing.T) {
	m := newFake()
	if n, err := EnsureSlots(m, 3); n != 3 || err != nil {
		t.Fatalf("EnsureSlots() = %d, %v", n, err)
	}
	m.devs[SlotName(1)].target = Target{}
	if n, err := EnsureSlots(m, 3); n != 0 || err != nil || m.devs[SlotName(1)].target != ErrorTarget() {
		t.Fatalf("EnsureSlots() again = %d, %v, slot 1 %+v", n, err, m.devs[SlotName(1)].target)
	}

	a, err := Map(m, 259, 1, 100)
	if err != nil || a.Name != SlotName(0) {
		t.Fatalf("Map() = %+v, %v, want slot 0", a, err)
	}
	b, err := Map(m, 259, 2, 100)
	if err != nil || b.Name != SlotName(1) {
		t.Fatalf("Map() = %+v, %v, want slot 1", b, err)
	}
	// Mapping the same disk again takes its slot, loaded at the disk's new size.
	if again, err := Map(m, 259, 1, 200); err != nil || again.Name != a.Name || m.devs[a.Name].target.Length != 200 {
		t.Fatalf("Map() again = %+v, %v, table %+v", again, err, m.devs[a.Name].target)
	}
	// An open slot is left alone.
	m.devs[a.Name].open = 1
	m.reloads = nil
	if again, err := Map(m, 259, 1, 300); err != nil || again.Name != a.Name || len(m.reloads) != 0 {
		t.Fatalf("Map() of an open slot = %+v, %v, reloads %v", again, err, m.reloads)
	}
	if err := Unmap(m, a.Name); !errors.Is(err, ErrSlotBusy) {
		t.Fatalf("Unmap() of an open slot = %v, want ErrSlotBusy", err)
	}
	m.devs[a.Name].open = 0
	if err := Unmap(m, a.Name); err != nil || m.devs[a.Name].target != ErrorTarget() {
		t.Fatalf("Unmap() = %v, table %+v", err, m.devs[a.Name].target)
	}

	for _, minor := range []uint32{3, 4} {
		if _, err := Map(m, 259, minor, 100); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := Map(m, 259, 5, 100); !errors.Is(err, ErrNoFreeSlot) {
		t.Fatalf("Map() with every slot in use = %v, want ErrNoFreeSlot", err)
	}
}
