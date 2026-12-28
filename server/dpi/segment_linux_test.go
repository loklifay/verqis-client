//go:build linux

package dpi

import (
	"syscall"
	"testing"
)

// A segment smaller than the kernel allows is taken as the smallest it does:
// refused, the set would write the payload whole.
func TestATooSmallSegmentIsTheSmallestTheKernelTakes(t *testing.T) {
	socket, err := syscall.Socket(syscall.AF_INET, syscall.SOCK_STREAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer syscall.Close(socket)

	if err := SetMaxSegment(uintptr(socket), 40); err != nil {
		t.Fatalf("a segment of 40 was refused: %v", err)
	}
	segment, err := syscall.GetsockoptInt(socket, syscall.IPPROTO_TCP, syscall.TCP_MAXSEG)
	if err != nil {
		t.Fatal(err)
	}
	if segment != minSegment {
		t.Errorf("the socket holds a segment of %d, want %d", segment, minSegment)
	}
}
