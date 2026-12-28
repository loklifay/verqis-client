// Package wghop carries one WireGuard session inside another on the client:
// the outer device runs on a userspace stack and the inner one sends its UDP through
// it. Adapted from WG Tunnel (wgtunnel-core, bind/netstack.go and hop/outer.go, MIT).
package wghop

import (
	"net"
	"net/netip"
	"sync"
	"syscall"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun/netstack"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
)

// NetstackBind is a [conn.Bind] whose sockets live on the outer device's
// stack: what the inner device sends leaves through the outer tunnel.
type NetstackBind struct {
	stack  *netstack.Net
	locals []netip.Addr

	mutex  sync.Mutex
	ipv4   *gonet.UDPConn
	ipv6   *gonet.UDPConn
	closed bool
}

func NewNetstackBind(stack *netstack.Net, locals []netip.Addr) *NetstackBind {
	return &NetstackBind{stack: stack, locals: locals}
}

func (b *NetstackBind) ParseEndpoint(text string) (conn.Endpoint, error) {
	address, err := netip.ParseAddrPort(text)
	if err != nil {
		return nil, err
	}
	return &conn.StdNetEndpoint{AddrPort: address}, nil
}

func (b *NetstackBind) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) {
	b.mutex.Lock()
	defer b.mutex.Unlock()
	if b.ipv4 != nil || b.ipv6 != nil {
		return nil, 0, conn.ErrBindAlreadyOpen
	}
	b.closed = false

	var receives []conn.ReceiveFunc
	var failures [2]error
	v4, v6 := b.listenOn()
	for index, local := range []netip.Addr{v4, v6} {
		if !local.IsValid() {
			continue
		}
		socket, err := b.stack.ListenUDPAddrPort(netip.AddrPortFrom(local, port))
		if err != nil {
			failures[index] = err
			continue
		}
		if bound, ok := socket.LocalAddr().(*net.UDPAddr); ok && port == 0 {
			port = uint16(bound.Port)
		}
		if local.Is4() {
			b.ipv4 = socket
		} else {
			b.ipv6 = socket
		}
		receives = append(receives, b.receiveOn(socket))
	}
	if len(receives) == 0 {
		for _, err := range failures {
			if err != nil {
				return nil, 0, err
			}
		}
		return nil, 0, syscall.EAFNOSUPPORT
	}
	return receives, port, nil
}

func (b *NetstackBind) receiveOn(socket *gonet.UDPConn) conn.ReceiveFunc {
	return func(packets [][]byte, sizes []int, endpoints []conn.Endpoint) (int, error) {
		read, from, err := socket.ReadFrom(packets[0])
		if err != nil {
			b.mutex.Lock()
			closed := b.closed
			b.mutex.Unlock()
			if closed {
				return 0, net.ErrClosed
			}
			return 0, err
		}
		sender, ok := from.(*net.UDPAddr)
		if !ok {
			return 0, syscall.EINVAL
		}
		sizes[0] = read
		endpoints[0] = &conn.StdNetEndpoint{AddrPort: netip.AddrPortFrom(sender.AddrPort().Addr().Unmap(), sender.AddrPort().Port())}
		return 1, nil
	}
}

func (b *NetstackBind) Close() error {
	b.mutex.Lock()
	defer b.mutex.Unlock()
	b.closed = true
	var failures [2]error
	if b.ipv4 != nil {
		failures[0] = b.ipv4.Close()
		b.ipv4 = nil
	}
	if b.ipv6 != nil {
		failures[1] = b.ipv6.Close()
		b.ipv6 = nil
	}
	if failures[0] != nil {
		return failures[0]
	}
	return failures[1]
}

func (b *NetstackBind) SetMark(uint32) error { return nil }

func (b *NetstackBind) BatchSize() int { return 1 }

func (b *NetstackBind) Send(packets [][]byte, endpoint conn.Endpoint) error {
	standard, ok := endpoint.(*conn.StdNetEndpoint)
	if !ok {
		return conn.ErrWrongEndpointType
	}
	destination := netip.AddrPortFrom(standard.AddrPort.Addr().Unmap(), standard.AddrPort.Port())

	b.mutex.Lock()
	socket := b.ipv4
	if destination.Addr().Is6() {
		socket = b.ipv6
	}
	b.mutex.Unlock()
	if socket == nil {
		return syscall.EAFNOSUPPORT
	}
	address := net.UDPAddrFromAddrPort(destination)
	for _, packet := range packets {
		if _, err := socket.WriteTo(packet, address); err != nil {
			return err
		}
	}
	return nil
}

// listenOn is the first address of each family the outer device holds. A
// family it holds none of is not opened, and with none named both are.
func (b *NetstackBind) listenOn() (v4, v6 netip.Addr) {
	if len(b.locals) == 0 {
		return netip.IPv4Unspecified(), netip.IPv6Unspecified()
	}
	return firstOfEach(b.locals)
}
