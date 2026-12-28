// Package direct is the branch that does not go through the tunnel.
//
// Without root only a socket kept out of the tunnel by `protect()` can leave past
// it, so this branch terminates TCP with the application.
package direct

import (
	"context"
	"errors"
	"net"
	"syscall"

	"verqis.local/dpi"
)

// ErrUnprotected means the socket could loop back into the tunnel.
var ErrUnprotected = errors.New("the socket could not be kept out of the tunnel")

// Protector lets a socket out past the tunnel, implemented by `VpnService.protect`.
type Protector interface {
	Protect(descriptor int) bool
}

// Dialer opens sockets that leave the device past the tunnel.
//
// Every socket is protected, private addresses included: the tun carries a
// default route, so a local connection would loop back into it.
type Dialer struct {
	protector Protector
}

func NewDialer(protector Protector) *Dialer {
	return &Dialer{protector: protector}
}

func (d *Dialer) control(_, _ string, connection syscall.RawConn) error {
	protected := false
	if err := connection.Control(func(descriptor uintptr) {
		protected = d.protector == nil || d.protector.Protect(int(descriptor))
	}); err != nil {
		return err
	}
	if !protected {
		return ErrUnprotected
	}
	return nil
}

func (d *Dialer) DialContext(ctx context.Context, network, address string) (net.Conn, error) {
	dialer := net.Dialer{Control: d.control}
	return dialer.DialContext(ctx, network, address)
}

// DialSegmented opens a socket that cuts its writes into segments of at most
// [segment]. A limit that cannot be set is reported and the connection opens anyway.
func (d *Dialer) DialSegmented(
	ctx context.Context,
	network string,
	address string,
	segment int,
	report func(string),
) (net.Conn, error) {
	if segment <= 0 {
		return d.DialContext(ctx, network, address)
	}
	control := func(network, address string, connection syscall.RawConn) error {
		if err := d.control(network, address, connection); err != nil {
			return err
		}
		var failure error
		if err := connection.Control(func(descriptor uintptr) {
			failure = dpi.SetMaxSegment(descriptor, segment)
		}); err != nil {
			failure = err
		}
		if failure != nil && report != nil {
			report("the largest segment could not be set; the bypass is writing the payload only")
		}
		return nil
	}
	dialer := net.Dialer{Control: control}
	return dialer.DialContext(ctx, network, address)
}

func (d *Dialer) ListenPacket(ctx context.Context, network, address string) (net.PacketConn, error) {
	config := net.ListenConfig{Control: d.control}
	return config.ListenPacket(ctx, network, address)
}

// Addresses a connected UDP socket is pointed at to see whether the family has
// a route. Nothing is sent: TEST-NET-1 and the first global unicast address.
const (
	probe4 = "192.0.2.1:9"
	probe6 = "[2000::]:9"
)

// Reaches reports whether a protected socket of this family could leave the
// device, at the cost of one syscall and no packet.
func (d *Dialer) Reaches(network string) bool {
	address := probe4
	if network == "udp6" {
		address = probe6
	}
	connection, err := d.DialContext(context.Background(), network, address)
	if err != nil {
		return false
	}
	_ = connection.Close()
	return true
}
