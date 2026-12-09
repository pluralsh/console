// Package dm drives device-mapper through the ioctls of /dev/mapper/control, so it needs neither dmsetup nor udev on
// the node. It manages block volume slots: device-mapper devices named SlotPrefix<n> that Substrate's atelet grants
// to every microVM worker on the node. Node setup creates them with an error table before the workers start, and the
// block driver's node plugin points a free one at a home's disk with a linear table while the box runs.
package dm

import (
	"bytes"
	"encoding/binary"
	"errors"
	"fmt"
	"strconv"
	"strings"
)

// SlotPrefix starts every slot's name. It must match Substrate's deviceplugin.BlockVolumeSlotPrefix.
const SlotPrefix = "ate-blk-"

// SlotName is the name of slot i.
func SlotName(i int) string { return SlotPrefix + strconv.Itoa(i) }

// ErrNotFound is returned for a device that doesn't exist.
var ErrNotFound = errors.New("no such device-mapper device")

// Device is a device-mapper device.
type Device struct {
	Name         string
	Major, Minor uint32
	// OpenCount is how many times the device is open, such as by a hypervisor using it.
	OpenCount int
}

// Node is the device's node under the node's devtmpfs, which the kernel creates for every block device.
func (d Device) Node() string { return fmt.Sprintf("/dev/dm-%d", d.Minor) }

// Target is a device's table, which slots keep to a single target.
type Target struct {
	// Length is in 512-byte sectors.
	Length uint64
	Type   string
	Params string
}

// ErrorTarget is the table of a free slot: every I/O fails.
func ErrorTarget() Target { return Target{Length: 8, Type: "error"} }

// LinearTarget maps a whole device, sectors long.
func LinearTarget(major, minor uint32, sectors uint64) Target {
	return Target{Length: sectors, Type: "linear", Params: fmt.Sprintf("%d:%d 0", major, minor)}
}

// LinearSource parses the device a linear table maps.
func (t Target) LinearSource() (major, minor uint32, ok bool) {
	if t.Type != "linear" {
		return 0, 0, false
	}
	dev, offset, _ := strings.Cut(t.Params, " ")
	maj, min, found := strings.Cut(dev, ":")
	if !found || offset != "0" {
		return 0, 0, false
	}
	m, err1 := strconv.ParseUint(maj, 10, 32)
	n, err2 := strconv.ParseUint(min, 10, 32)
	if err1 != nil || err2 != nil {
		return 0, 0, false
	}
	return uint32(m), uint32(n), true
}

// The layout of struct dm_ioctl and struct dm_target_spec in <linux/dm-ioctl.h>, which is the same on every
// architecture.
const (
	ioctlSize      = 312
	targetSpecSize = 40
	nameLen        = 128
	bufferSize     = 16 << 10

	offVersion     = 0
	offDataSize    = 12
	offDataStart   = 16
	offTargetCount = 20
	offOpenCount   = 24
	offFlags       = 28
	offDev         = 40
	offName        = 48

	// DM_STATUS_TABLE_FLAG and DM_BUFFER_FULL_FLAG.
	flagStatusTable = 0x10
	flagBufferFull  = 0x100
)

var order = binary.NativeEndian

// request builds an ioctl buffer for the device name with flags, followed by target when it has a type.
func request(name string, flags uint32, target Target) ([]byte, error) {
	if name == "" || len(name) >= nameLen {
		return nil, fmt.Errorf("invalid device-mapper name %q", name)
	}
	buf := make([]byte, bufferSize)
	// DM_VERSION_MAJOR; the kernel accepts any minor up to its own.
	order.PutUint32(buf[offVersion:], 4)
	order.PutUint32(buf[offDataSize:], bufferSize)
	order.PutUint32(buf[offDataStart:], ioctlSize)
	order.PutUint32(buf[offFlags:], flags)
	copy(buf[offName:offName+nameLen-1], name)
	if target.Type == "" {
		return buf, nil
	}
	if len(target.Type) >= 16 || ioctlSize+targetSpecSize+len(target.Params)+1 > bufferSize {
		return nil, fmt.Errorf("invalid device-mapper target %+v", target)
	}
	order.PutUint32(buf[offTargetCount:], 1)
	spec := buf[ioctlSize:]
	order.PutUint64(spec[8:], target.Length)
	// Next is the offset of the following spec; there is none, but it must be past this one's parameters.
	next := (targetSpecSize + len(target.Params) + 1 + 7) &^ 7
	order.PutUint32(spec[20:], uint32(next))
	copy(spec[24:40], target.Type)
	copy(spec[targetSpecSize:], target.Params)
	return buf, nil
}

// device reads the device a reply describes.
func device(buf []byte) Device {
	dev := order.Uint64(buf[offDev:])
	// The kernel's huge_encode_dev.
	return Device{
		Name:      cString(buf[offName : offName+nameLen]),
		Major:     uint32((dev >> 8) & 0xfff),
		Minor:     uint32((dev & 0xff) | ((dev >> 12) & 0xfff00)),
		OpenCount: int(int32(order.Uint32(buf[offOpenCount:]))),
	}
}

// table reads the single target of a DM_TABLE_STATUS reply.
func table(buf []byte) (Target, error) {
	if order.Uint32(buf[offFlags:])&flagBufferFull != 0 {
		return Target{}, errors.New("device-mapper table doesn't fit the buffer")
	}
	switch n := order.Uint32(buf[offTargetCount:]); n {
	case 0:
		return Target{}, nil
	case 1:
	default:
		return Target{}, fmt.Errorf("device has %d targets, slots have one", n)
	}
	start := int(order.Uint32(buf[offDataStart:]))
	if start+targetSpecSize > len(buf) {
		return Target{}, errors.New("short device-mapper reply")
	}
	spec := buf[start:]
	return Target{
		Length: order.Uint64(spec[8:]),
		Type:   cString(spec[24:40]),
		Params: cString(spec[targetSpecSize:]),
	}, nil
}

func cString(b []byte) string {
	if i := bytes.IndexByte(b, 0); i >= 0 {
		b = b[:i]
	}
	return string(b)
}
