// Package loopbind is a [conn.Bind] on kernel sockets held to the loopback
// addresses, for engines under test: the default bind listens on every
// interface, and Windows asks the user about every new test binary that does.
package loopbind

import (
	"net"
	"net/netip"
	"sync"
	"syscall"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
)

type Bind struct {
	mutex sync.Mutex
	ipv4  *net.UDPConn
	ipv6  *net.UDPConn
}

var (
	_ conn.Bind               = (*Bind)(nil)
	_ conn.PeekLookAtSocketFd = (*Bind)(nil)
)

func New() conn.Bind { return &Bind{} }

func (b *Bind) ParseEndpoint(text string) (conn.Endpoint, error) {
	address, err := netip.ParseAddrPort(text)
	if err != nil {
		return nil, err
	}
	return &conn.StdNetEndpoint{AddrPort: address}, nil
}

// Open takes the port on 127.0.0.1 and, where the machine has it, the same one
// on ::1.
func (b *Bind) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) {
	b.mutex.Lock()
	defer b.mutex.Unlock()
	if b.ipv4 != nil || b.ipv6 != nil {
		return nil, 0, conn.ErrBindAlreadyOpen
	}
	ipv4, err := net.ListenUDP("udp4", net.UDPAddrFromAddrPort(netip.AddrPortFrom(netip.AddrFrom4([4]byte{127, 0, 0, 1}), port)))
	if err != nil {
		return nil, 0, err
	}
	bound, ok := ipv4.LocalAddr().(*net.UDPAddr)
	if !ok {
		_ = ipv4.Close()
		return nil, 0, syscall.EINVAL
	}
	port = uint16(bound.Port)
	b.ipv4 = ipv4
	receives := []conn.ReceiveFunc{receiveOn(ipv4)}
	if ipv6, err := net.ListenUDP("udp6", net.UDPAddrFromAddrPort(netip.AddrPortFrom(netip.IPv6Loopback(), port))); err == nil {
		b.ipv6 = ipv6
		receives = append(receives, receiveOn(ipv6))
	}
	return receives, port, nil
}

func receiveOn(socket *net.UDPConn) conn.ReceiveFunc {
	return func(packets [][]byte, sizes []int, endpoints []conn.Endpoint) (int, error) {
		read, from, err := socket.ReadFromUDPAddrPort(packets[0])
		if err != nil {
			return 0, err
		}
		sizes[0] = read
		endpoints[0] = &conn.StdNetEndpoint{AddrPort: netip.AddrPortFrom(from.Addr().Unmap(), from.Port())}
		return 1, nil
	}
}

func (b *Bind) Close() error {
	b.mutex.Lock()
	defer b.mutex.Unlock()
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

func (b *Bind) SetMark(uint32) error { return nil }

func (b *Bind) BatchSize() int { return 1 }

func (b *Bind) Send(packets [][]byte, endpoint conn.Endpoint) error {
	standard, ok := endpoint.(*conn.StdNetEndpoint)
	if !ok {
		return conn.ErrWrongEndpointType
	}
	destination := netip.AddrPortFrom(standard.Addr().Unmap(), standard.Port())
	socket := b.socketFor(destination.Addr().Is6())
	if socket == nil {
		return syscall.EAFNOSUPPORT
	}
	for _, packet := range packets {
		if _, err := socket.WriteToUDPAddrPort(packet, destination); err != nil {
			return err
		}
	}
	return nil
}

func (b *Bind) PeekLookAtSocketFd4() (int, error) { return descriptorOf(b.socketFor(false)) }

func (b *Bind) PeekLookAtSocketFd6() (int, error) { return descriptorOf(b.socketFor(true)) }

func (b *Bind) socketFor(ipv6 bool) *net.UDPConn {
	b.mutex.Lock()
	defer b.mutex.Unlock()
	if ipv6 {
		return b.ipv6
	}
	return b.ipv4
}

func descriptorOf(socket *net.UDPConn) (int, error) {
	if socket == nil {
		return -1, net.ErrClosed
	}
	raw, err := socket.SyscallConn()
	if err != nil {
		return -1, err
	}
	descriptor := -1
	if err := raw.Control(func(handle uintptr) { descriptor = int(handle) }); err != nil {
		return -1, err
	}
	return descriptor, nil
}
