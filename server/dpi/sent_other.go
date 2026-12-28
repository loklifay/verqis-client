//go:build !linux

package dpi

func waitUntilSent(func(func(uintptr)) error) {}

func retransmissions(func(func(uintptr)) error) uint32 { return 0 }

func waitForRetransmissions(func(func(uintptr)) error, uint32, int) {}

type driverReports struct{}

func reportDriver(func(func(uintptr)) error, int) (*driverReports, bool) { return nil, false }

func (*driverReports) waitFor(int) {}

func (*driverReports) stop() {}
