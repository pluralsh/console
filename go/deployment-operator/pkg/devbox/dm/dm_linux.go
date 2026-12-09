package dm

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"unsafe"

	"golang.org/x/sys/unix"
)

// The misc device number of /dev/mapper/control. Opening it loads dm-mod when the kernel builds it as a module.
const controlMajor, controlMinor = 10, 236

// Control is an open /dev/mapper/control.
type Control struct{ f *os.File }

// Open opens the control device at path, making its node first when it's missing, as it is on nodes that never
// loaded dm-mod or run no udev.
func Open(path string) (*Control, error) {
	f, err := os.OpenFile(path, os.O_RDWR|unix.O_CLOEXEC, 0)
	if errors.Is(err, os.ErrNotExist) {
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			return nil, err
		}
		if err := unix.Mknod(path, unix.S_IFCHR|0o600, int(unix.Mkdev(controlMajor, controlMinor))); err != nil && !errors.Is(err, unix.EEXIST) {
			return nil, fmt.Errorf("making %s: %w", path, err)
		}
		f, err = os.OpenFile(path, os.O_RDWR|unix.O_CLOEXEC, 0)
	}
	if err != nil {
		return nil, fmt.Errorf("opening %s, the kernel may not support device-mapper: %w", path, err)
	}
	return &Control{f: f}, nil
}

func (c *Control) Close() error { return c.f.Close() }

func (c *Control) ioctl(op uintptr, name string, flags uint32, target Target) ([]byte, error) {
	buf, err := request(name, flags, target)
	if err != nil {
		return nil, err
	}
	_, _, errno := unix.Syscall(unix.SYS_IOCTL, c.f.Fd(), op, uintptr(unsafe.Pointer(&buf[0])))
	switch errno {
	case 0:
		return buf, nil
	case unix.ENXIO:
		return nil, fmt.Errorf("%s: %w", name, ErrNotFound)
	default:
		return nil, fmt.Errorf("device-mapper ioctl %#x on %s: %w", op, name, errno)
	}
}

// Status reports the device, or ErrNotFound.
func (c *Control) Status(name string) (Device, error) {
	buf, err := c.ioctl(unix.DM_DEV_STATUS, name, 0, Target{})
	if err != nil {
		return Device{}, err
	}
	return device(buf), nil
}

// Create creates the device with target as its live table.
func (c *Control) Create(name string, target Target) (Device, error) {
	if _, err := c.ioctl(unix.DM_DEV_CREATE, name, 0, Target{}); err != nil {
		return Device{}, err
	}
	if err := c.Reload(name, target); err != nil {
		return Device{}, err
	}
	return c.Status(name)
}

// Reload swaps the device's live table for target. Resuming with a new table suspends the device first, which waits
// for the I/O in flight and flushes it.
func (c *Control) Reload(name string, target Target) error {
	if _, err := c.ioctl(unix.DM_TABLE_LOAD, name, 0, target); err != nil {
		return err
	}
	_, err := c.ioctl(unix.DM_DEV_SUSPEND, name, 0, Target{})
	return err
}

// Table reports the device's live table.
func (c *Control) Table(name string) (Target, error) {
	buf, err := c.ioctl(unix.DM_TABLE_STATUS, name, flagStatusTable, Target{})
	if err != nil {
		return Target{}, err
	}
	return table(buf)
}
