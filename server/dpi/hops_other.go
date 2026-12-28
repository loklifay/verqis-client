//go:build !linux

package dpi

// Everything done to a descriptor is a Linux socket option. Elsewhere the rest of
// the package builds and is tested with a double, a real socket answers
// [ErrNoSocketControl].

func readHops(uintptr, bool) (int, error) { return 0, ErrNoSocketControl }

func writeHops(uintptr, bool, int) error { return ErrNoSocketControl }

func sendOutOfBand(uintptr, byte) error { return ErrNoSocketControl }

func sendOutOfBandData(uintptr, []byte) (int, error) { return 0, ErrNoSocketControl }
