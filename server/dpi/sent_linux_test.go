//go:build linux

package dpi

import (
	"io"
	"net"
	"testing"
	"time"
)

func TestAWrittenSegmentIsSeenLeaving(t *testing.T) {
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	go func() {
		accepted, err := listener.Accept()
		if err == nil {
			_, _ = io.Copy(io.Discard, accepted)
		}
	}()

	connection, err := net.Dial("tcp4", listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer connection.Close()
	if _, err := connection.Write([]byte("hello")); err != nil {
		t.Fatal(err)
	}

	raw, err := connection.(*net.TCPConn).SyscallConn()
	if err != nil {
		t.Fatal(err)
	}
	control := func(action func(uintptr)) error { return raw.Control(action) }

	started := time.Now()
	waitUntilSent(control)
	if waited := time.Since(started); waited >= sentWait {
		t.Errorf("waited the whole %v for a segment on loopback", waited)
	}
	var left uint32
	var known bool
	_ = control(func(descriptor uintptr) { left, known = unsent(descriptor) })
	if !known || left != 0 {
		t.Errorf("the kernel says %d bytes are unsent (known: %v)", left, known)
	}
}

func TestTheDriverReportsTakingAWrite(t *testing.T) {
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	go func() {
		accepted, err := listener.Accept()
		if err == nil {
			_, _ = io.Copy(io.Discard, accepted)
		}
	}()

	connection, err := net.Dial("tcp4", listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer connection.Close()
	raw, err := connection.(*net.TCPConn).SyscallConn()
	if err != nil {
		t.Fatal(err)
	}
	control := func(action func(uintptr)) error { return raw.Control(action) }

	payload := []byte("hello")
	reports, reported := reportDriver(control, len(payload))
	if !reported {
		t.Fatal("the kernel gave no reports")
	}
	defer reports.stop()
	if _, err := connection.Write(payload); err != nil {
		t.Fatal(err)
	}

	started := time.Now()
	reports.waitFor(1)
	if waited := time.Since(started); waited >= sentWait || reports.seen != 1 {
		t.Errorf("waited %v and saw %d reports of a write on loopback", waited, reports.seen)
	}
}
