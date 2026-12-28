//go:build linux

package awgrouter

import (
	"context"
	"net"
	"syscall"
	"testing"

	"verqis-awg-router/direct"
	"verqis.local/dpi"
)

// The largest segment goes into the SYN, so it must be set before connecting.
func TestAProbeSocketCarriesTheCandidatesLargestSegment(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("no listener: %v", err)
	}
	defer listener.Close()
	go func() {
		connection, err := listener.Accept()
		if err == nil {
			defer connection.Close()
			_, _ = connection.Read(make([]byte, 1))
		}
	}()

	var socket probeSocket
	connection, err := segmentedDial(
		context.Background(), direct.NewDialer(nil), dpi.Strategy{MaxSegment: 536}, &socket,
	)(context.Background(), "tcp", listener.Addr().String())
	if err != nil {
		t.Fatalf("the probe did not connect: %v", err)
	}
	defer connection.Close()

	raw, err := connection.(*net.TCPConn).SyscallConn()
	if err != nil {
		t.Fatal(err)
	}
	segment := 0
	_ = raw.Control(func(descriptor uintptr) {
		segment, err = syscall.GetsockoptInt(int(descriptor), syscall.IPPROTO_TCP, syscall.TCP_MAXSEG)
	})
	if err != nil {
		t.Fatal(err)
	}
	if segment == 0 || segment > 536 {
		t.Errorf("TCP_MAXSEG = %d, want at most 536", segment)
	}
}
