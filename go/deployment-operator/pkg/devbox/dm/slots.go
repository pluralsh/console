package dm

import (
	"errors"
	"fmt"
)

// Mapper is the device-mapper calls slots need; Control implements it.
type Mapper interface {
	Status(name string) (Device, error)
	Create(name string, target Target) (Device, error)
	Reload(name string, target Target) error
	Table(name string) (Target, error)
}

// ErrNoFreeSlot is returned when every slot maps a disk.
var ErrNoFreeSlot = errors.New("every block volume slot is in use")

// EnsureSlots creates whichever of slots 0 to count-1 are missing, free, and reports how many it created. A slot
// left without a table by an earlier failure gets the error table.
func EnsureSlots(m Mapper, count int) (int, error) {
	created := 0
	for i := range count {
		name := SlotName(i)
		_, err := m.Status(name)
		if errors.Is(err, ErrNotFound) {
			if _, err := m.Create(name, ErrorTarget()); err != nil {
				return created, fmt.Errorf("creating slot %s: %w", name, err)
			}
			created++
			continue
		}
		if err != nil {
			return created, err
		}
		t, err := m.Table(name)
		if err != nil {
			return created, err
		}
		if t.Type == "" {
			if err := m.Reload(name, ErrorTarget()); err != nil {
				return created, fmt.Errorf("freeing slot %s: %w", name, err)
			}
		}
	}
	return created, nil
}

// Map points a slot at the disk major:minor, sectors long, and returns the slot. It takes the slot that already maps
// the disk, else the first free one. A slot that isn't open is loaded again, which picks up a grown disk, or a new
// disk that reuses the number of one that went away.
func Map(m Mapper, major, minor uint32, sectors uint64) (Device, error) {
	free := ""
	for i := 0; ; i++ {
		name := SlotName(i)
		d, err := m.Status(name)
		if errors.Is(err, ErrNotFound) {
			break
		}
		if err != nil {
			return Device{}, err
		}
		t, err := m.Table(name)
		if err != nil {
			return Device{}, err
		}
		if maj, min, ok := t.LinearSource(); ok && maj == major && min == minor {
			if d.OpenCount > 0 {
				return d, nil
			}
			if err := m.Reload(name, LinearTarget(major, minor, sectors)); err != nil {
				return Device{}, fmt.Errorf("mapping slot %s: %w", name, err)
			}
			return m.Status(name)
		}
		if free == "" && t.Type == "error" && d.OpenCount == 0 {
			free = name
		}
	}
	if free == "" {
		return Device{}, ErrNoFreeSlot
	}
	if err := m.Reload(free, LinearTarget(major, minor, sectors)); err != nil {
		return Device{}, fmt.Errorf("mapping slot %s: %w", free, err)
	}
	return m.Status(free)
}

// ErrSlotBusy is returned when freeing a slot that's still open.
var ErrSlotBusy = errors.New("block volume slot is still open")

// Unmap frees the slot. It fails while the slot is open, since the hypervisor using it hasn't stopped.
func Unmap(m Mapper, name string) error {
	d, err := m.Status(name)
	if err != nil {
		return err
	}
	if d.OpenCount > 0 {
		return fmt.Errorf("%s: %w", name, ErrSlotBusy)
	}
	t, err := m.Table(name)
	if err != nil {
		return err
	}
	if t.Type == "error" {
		return nil
	}
	return m.Reload(name, ErrorTarget())
}
