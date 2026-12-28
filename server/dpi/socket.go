package dpi

import (
	"errors"
	"fmt"
	"net"
	"syscall"
)

// socket is a strategy's way onto a real connection: the payload goes through
// the connection itself, and the two tricks go through its descriptor.
type socket struct {
	connection net.Conn
	raw        syscall.RawConn
	sixed      bool
}

// NewTransport wraps a connection so that a strategy can be written through it.
// Without a reachable descriptor it still writes segments and the calls that
// need the descriptor answer [ErrNoSocketControl], so callers ask [Controllable].
func NewTransport(connection net.Conn) Transport {
	transport := &socket{connection: connection, sixed: sixed(connection.RemoteAddr())}
	if provider, ok := connection.(syscall.Conn); ok {
		if raw, err := provider.SyscallConn(); err == nil {
			transport.raw = raw
		}
	}
	return transport
}

func (s *socket) Write(payload []byte) (int, error) {
	return s.connection.Write(payload)
}

func (s *socket) Controllable() bool { return s.raw != nil }

func (s *socket) WriteWithHops(payload []byte, hops int) (int, error) {
	if s.raw == nil {
		return 0, ErrNoSocketControl
	}
	previous, err := s.swapHops(hops)
	if err != nil {
		return 0, fmt.Errorf("%w: %v", errSocketSetup, err)
	}

	count, writeErr := s.connection.Write(payload)

	// A write returns once the kernel holds the bytes, and a limit put back before they left defeats the disorder.
	waitUntilSent(s.raw.Control)

	// The kernel retransmits with whatever limit the socket carries then.
	if _, err := s.swapHops(previous); err != nil && writeErr == nil {
		writeErr = err
	}
	return count, writeErr
}

func (s *socket) WriteFake(decoy []byte, real []byte, hops int, repeats int) (int, error) {
	if s.raw == nil {
		return 0, ErrNoSocketControl
	}
	if len(decoy) != len(real) {
		return 0, ErrDecoyLength
	}
	previous, err := s.swapHops(hops)
	if err != nil {
		return 0, fmt.Errorf("%w: %v", errSocketSetup, err)
	}

	since := retransmissions(s.raw.Control)
	reports, reported := reportDriver(s.raw.Control, len(decoy))
	count, writeErr := sendFake(s.raw, decoy, real, func() {
		waitUntilSent(s.raw.Control)
		if reported {
			reports.waitFor(1)
		}
		waitForRetransmissions(s.raw.Control, since, repeats)
		if reported && repeats > 0 {
			reports.waitFor(1 + repeats)
		}
	})
	if reported {
		reports.stop()
	}

	// The limit goes back before the kernel retransmits, so the replacement arrives.
	if _, err := s.swapHops(previous); err != nil && writeErr == nil {
		writeErr = err
	}
	return count, writeErr
}

func (s *socket) WriteOutOfBand(value byte) error {
	if s.raw == nil {
		return ErrNoSocketControl
	}
	var failure error
	err := s.raw.Write(func(descriptor uintptr) bool {
		failure = sendOutOfBand(descriptor, value)
		return !errors.Is(failure, syscall.EAGAIN)
	})
	if err != nil {
		return err
	}
	return failure
}

// oobPoison is written over the urgent position, so a box reading out-of-band
// data inline never sees the real byte.
const oobPoison = 'a'

func (s *socket) WriteOutOfBandSegment(segment []byte, hops int) (int, error) {
	if s.raw == nil {
		return 0, ErrNoSocketControl
	}
	if len(segment) == 0 {
		return 0, nil
	}
	poisoned := make([]byte, len(segment))
	copy(poisoned, segment)
	poisoned[len(poisoned)-1] = oobPoison

	previous := 0
	if hops > 0 {
		var err error
		if previous, err = s.swapHops(hops); err != nil {
			return 0, fmt.Errorf("%w: %v", errSocketSetup, err)
		}
	}

	var sent int
	var failure error
	err := s.raw.Write(func(descriptor uintptr) bool {
		sent, failure = sendOutOfBandData(descriptor, poisoned)
		return !errors.Is(failure, syscall.EAGAIN)
	})
	if err == nil {
		err = failure
	}
	if err != nil && sent <= 0 {
		err = fmt.Errorf("%w: %v", errSocketSetup, err)
	}
	// Taken in part, the urgent mark fell on a real byte the server drops.
	if err == nil && sent != len(poisoned) {
		err = errUrgentShort
	}
	if hops > 0 {
		if err == nil {
			waitUntilSent(s.raw.Control)
		}
		if _, restore := s.swapHops(previous); restore != nil && err == nil {
			err = restore
		}
	}
	if err != nil {
		return 0, err
	}
	// The urgent byte is not part of the stream the server assembles.
	return len(segment) - 1, nil
}

var errUrgentShort = errors.New("the kernel took part of an urgent segment")

// swapHops sets the hop limit and answers the one that was there.
func (s *socket) swapHops(hops int) (int, error) {
	var previous int
	var failure error
	err := s.raw.Control(func(descriptor uintptr) {
		previous, failure = readHops(descriptor, s.sixed)
		if failure != nil {
			return
		}
		failure = writeHops(descriptor, s.sixed, hops)
	})
	if err != nil {
		return 0, err
	}
	return previous, failure
}

// datagram is the same for an association, with one fixed destination.
type datagram struct {
	connection net.PacketConn
	address    net.Addr
	raw        syscall.RawConn
	sixed      bool
}

// NewDatagramTransport wraps one direction of an association.
func NewDatagramTransport(connection net.PacketConn, address net.Addr) HopWriter {
	transport := &datagram{connection: connection, address: address, sixed: sixed(address)}
	if provider, ok := connection.(syscall.Conn); ok {
		if raw, err := provider.SyscallConn(); err == nil {
			transport.raw = raw
		}
	}
	return transport
}

func (d *datagram) Controllable() bool { return d.raw != nil }

func (d *datagram) WriteWithHops(payload []byte, hops int) (int, error) {
	if d.raw == nil {
		return 0, ErrNoSocketControl
	}
	previous, err := d.swapHops(hops)
	if err != nil {
		return 0, err
	}
	count, writeErr := d.connection.WriteTo(payload, d.address)
	if _, err := d.swapHops(previous); err != nil && writeErr == nil {
		writeErr = err
	}
	return count, writeErr
}

func (d *datagram) swapHops(hops int) (int, error) {
	var previous int
	var failure error
	err := d.raw.Control(func(descriptor uintptr) {
		previous, failure = readHops(descriptor, d.sixed)
		if failure != nil {
			return
		}
		failure = writeHops(descriptor, d.sixed, hops)
	})
	if err != nil {
		return 0, err
	}
	return previous, failure
}

// sixed answers which of the two hop limit options a socket wants. The address
// decides it, as dialed addresses are already unmapped.
func sixed(address net.Addr) bool {
	host, _, err := net.SplitHostPort(address.String())
	if err != nil {
		host = address.String()
	}
	parsed := net.ParseIP(host)
	return parsed != nil && parsed.To4() == nil
}
