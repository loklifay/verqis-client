package wghop

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"sync"
	"syscall"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"

	"verqis.local/netkit/socks5"
)

// handshakeTimeout bounds the greeting with the local entry: it answers at
// once or not at all.
const handshakeTimeout = 5 * time.Second

// SocksBind is a [conn.Bind] whose datagrams leave through a SOCKS5 UDP
// association: the entry is another engine of this process, XRay, listening
// on loopback, and the session inside it is WireGuard.
type SocksBind struct {
	server   netip.AddrPort
	user     string
	password string

	mutex   sync.Mutex
	control net.Conn
	socket  *net.UDPConn
	relay   netip.AddrPort
	closed  bool
}

func NewSocksBind(server netip.AddrPort, user, password string) *SocksBind {
	return &SocksBind{server: server, user: user, password: password}
}

func (b *SocksBind) ParseEndpoint(text string) (conn.Endpoint, error) {
	address, err := netip.ParseAddrPort(text)
	if err != nil {
		return nil, err
	}
	return &conn.StdNetEndpoint{AddrPort: address}, nil
}

// Open asks the entry for an association, the port is the local socket's as the session's own is behind the entry.
func (b *SocksBind) Open(uint16) ([]conn.ReceiveFunc, uint16, error) {
	b.mutex.Lock()
	defer b.mutex.Unlock()
	if b.control != nil {
		return nil, 0, conn.ErrBindAlreadyOpen
	}
	control, relay, err := associate(b.server, b.user, b.password)
	if err != nil {
		return nil, 0, err
	}
	socket, err := net.ListenUDP("udp", net.UDPAddrFromAddrPort(netip.AddrPortFrom(b.server.Addr(), 0)))
	if err != nil {
		_ = control.Close()
		return nil, 0, err
	}
	b.control, b.socket, b.relay, b.closed = control, socket, relay, false
	local, _ := socket.LocalAddr().(*net.UDPAddr)
	port := uint16(0)
	if local != nil {
		port = uint16(local.Port)
	}
	return []conn.ReceiveFunc{b.receiveOn(socket)}, port, nil
}

func (b *SocksBind) receiveOn(socket *net.UDPConn) conn.ReceiveFunc {
	buffer := make([]byte, 65535)
	return func(packets [][]byte, sizes []int, endpoints []conn.Endpoint) (int, error) {
		for {
			read, from, err := socket.ReadFromUDPAddrPort(buffer)
			if err != nil {
				b.mutex.Lock()
				closed := b.closed
				b.mutex.Unlock()
				if closed {
					return 0, net.ErrClosed
				}
				return 0, err
			}
			if from.Addr().Unmap() != b.relay.Addr().Unmap() {
				continue
			}
			target, body, err := socks5.ParseDatagram(buffer[:read])
			if err != nil || target.Named() {
				continue
			}
			sizes[0] = copy(packets[0], body)
			endpoints[0] = &conn.StdNetEndpoint{AddrPort: netip.AddrPortFrom(target.Address.Unmap(), target.Port)}
			return 1, nil
		}
	}
}

func (b *SocksBind) Close() error {
	b.mutex.Lock()
	defer b.mutex.Unlock()
	b.closed = true
	var failures []error
	if b.socket != nil {
		failures = append(failures, b.socket.Close())
		b.socket = nil
	}
	if b.control != nil {
		failures = append(failures, b.control.Close())
		b.control = nil
	}
	return errors.Join(failures...)
}

func (b *SocksBind) SetMark(uint32) error { return nil }

func (b *SocksBind) BatchSize() int { return 1 }

func (b *SocksBind) Send(packets [][]byte, endpoint conn.Endpoint) error {
	standard, ok := endpoint.(*conn.StdNetEndpoint)
	if !ok {
		return conn.ErrWrongEndpointType
	}
	b.mutex.Lock()
	socket, relay := b.socket, b.relay
	b.mutex.Unlock()
	if socket == nil {
		return syscall.ENOTCONN
	}
	target := socks5.Target{Address: standard.AddrPort.Addr().Unmap(), Port: standard.AddrPort.Port()}
	datagram := datagrams.Get().(*[]byte)
	defer datagrams.Put(datagram)
	for _, packet := range packets {
		*datagram = socks5.AppendDatagram((*datagram)[:0], target, packet)
		if _, err := socket.WriteToUDPAddrPort(*datagram, relay); err != nil {
			return err
		}
	}
	return nil
}

// datagrams are the buffers [SocksBind.Send] frames a packet in: the packets
// belong to the engine, and Send runs on several goroutines at once.
var datagrams = sync.Pool{New: func() any {
	buffer := make([]byte, 0, socks5.DatagramHeadroom+2048)
	return &buffer
}}

// associate greets [server] with a user and a password and asks for a UDP
// association, answering the control connection, which the association lives
// as long as, and where the datagrams go.
func associate(server netip.AddrPort, user, password string) (net.Conn, netip.AddrPort, error) {
	ctx, cancel := context.WithTimeout(context.Background(), handshakeTimeout)
	defer cancel()
	var dialer net.Dialer
	control, err := dialer.DialContext(ctx, "tcp", server.String())
	if err != nil {
		return nil, netip.AddrPort{}, err
	}
	fail := func(err error) (net.Conn, netip.AddrPort, error) {
		_ = control.Close()
		return nil, netip.AddrPort{}, fmt.Errorf("the entry refused the association: %w", err)
	}
	if err := control.SetDeadline(time.Now().Add(handshakeTimeout)); err != nil {
		return fail(err)
	}
	if _, err := control.Write([]byte{5, 1, 2}); err != nil {
		return fail(err)
	}
	var choice [2]byte
	if _, err := io.ReadFull(control, choice[:]); err != nil {
		return fail(err)
	}
	if choice[1] != 2 {
		return fail(errors.New("no password method"))
	}
	credentials := []byte{1, byte(len(user))}
	credentials = append(credentials, user...)
	credentials = append(credentials, byte(len(password)))
	credentials = append(credentials, password...)
	if _, err := control.Write(credentials); err != nil {
		return fail(err)
	}
	var verdict [2]byte
	if _, err := io.ReadFull(control, verdict[:]); err != nil {
		return fail(err)
	}
	if verdict[1] != 0 {
		return fail(errors.New("the password was not taken"))
	}
	if _, err := control.Write([]byte{5, 3, 0, 1, 0, 0, 0, 0, 0, 0}); err != nil {
		return fail(err)
	}
	code, bound, err := socks5.ReadRequest(control)
	switch {
	case err != nil:
		return fail(err)
	case code != socks5.ReplySucceeded:
		return fail(fmt.Errorf("the request failed with code %d", code))
	case bound.Named():
		return fail(errors.New("the relay is named, not addressed"))
	}
	relay := netip.AddrPortFrom(bound.Address, bound.Port)
	if relay.Addr().IsUnspecified() {
		relay = netip.AddrPortFrom(server.Addr(), relay.Port())
	}
	if err := control.SetDeadline(time.Time{}); err != nil {
		return fail(err)
	}
	return control, relay, nil
}

// DialContext opens a connection inside the entry, for a SOCKS port that
// carries another engine's session through it.
func (o *Outer) DialContext(ctx context.Context, network, address string) (net.Conn, error) {
	return o.stack.DialContext(ctx, network, address)
}
