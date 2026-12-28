package direct

import (
	"context"
	"errors"
	"net"
	"testing"
)

type scriptedProtector struct {
	allow bool
	asked int
}

func (p *scriptedProtector) Protect(int) bool {
	p.asked++
	return p.allow
}

func TestAnUnprotectedSocketIsRefused(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	go func() {
		if connection, err := listener.Accept(); err == nil {
			connection.Close()
		}
	}()

	protector := &scriptedProtector{allow: false}
	_, err = NewDialer(protector).DialContext(
		context.Background(),
		"tcp",
		listener.Addr().String(),
	)
	if !errors.Is(err, ErrUnprotected) {
		t.Fatalf("error = %v, want %v", err, ErrUnprotected)
	}
	if protector.asked != 1 {
		t.Errorf("the protector was asked %d times", protector.asked)
	}
}

func TestEvenALocalAddressGoesThroughTheProtector(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	go func() {
		if connection, err := listener.Accept(); err == nil {
			connection.Close()
		}
	}()

	protector := &scriptedProtector{allow: true}
	connection, err := NewDialer(protector).DialContext(
		context.Background(),
		"tcp",
		listener.Addr().String(),
	)
	if err != nil {
		t.Fatalf("the dial failed: %v", err)
	}
	connection.Close()

	if protector.asked != 1 {
		t.Errorf("the protector was asked %d times", protector.asked)
	}
}

func TestADatagramSocketIsProtectedToo(t *testing.T) {
	protector := &scriptedProtector{allow: true}
	packets, err := NewDialer(protector).ListenPacket(context.Background(), "udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("the listen failed: %v", err)
	}
	packets.Close()

	if protector.asked != 1 {
		t.Errorf("the protector was asked %d times", protector.asked)
	}
}
