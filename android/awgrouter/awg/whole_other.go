//go:build !linux

package awg

// sendWhole is asked for on Android alone.
func sendWhole(int, bool, bool) error { return nil }
