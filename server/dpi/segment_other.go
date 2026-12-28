//go:build !linux

package dpi

// The largest segment is a Linux socket option.

func SetMaxSegment(uintptr, int) error { return ErrNoSocketControl }
