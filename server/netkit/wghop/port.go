package wghop

import (
	"context"
	"net"
	"net/netip"
	"sync"

	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"

	"verqis.local/netkit/proxyport"
	"verqis.local/netkit/relay"
	"verqis.local/netkit/socks5"
)

// maxDatagram fits a reassembled datagram, not just a link's size.
const maxDatagram = 64 * 1024

// OpenPort is the door another engine of this process goes through the entry
// by: SOCKS5 on loopback [port], each connect and datagram opened inside the
// entry. Datagrams go to addresses alone. The caller closes it with the session.
func (o *Outer) OpenPort(port uint16, user, password string, log func(string)) (*proxyport.Port, error) {
	door := &proxyport.Port{
		Listen:   netip.AddrPortFrom(netip.AddrFrom4([4]byte{127, 0, 0, 1}), port),
		User:     user,
		Password: password,
		Dial: func(ctx context.Context, where socks5.Target) (net.Conn, error) {
			return o.DialContext(ctx, "tcp", where.HostPort())
		},
		Log: log,
	}
	door.Associate = func(ctx context.Context, control net.Conn, where socks5.Target) {
		socks5.Associate(control, where, door.Listen.Addr(), o.associate)
	}
	if err := door.Start(); err != nil {
		return nil, err
	}
	return door, nil
}

// inside is one family's socket of an association on the entry's stack. A full
// queue of it blocks a write with no deadline for good.
type inside struct {
	*gonet.UDPConn
	writing relay.Deadline
}

// associate carries one caller's datagrams by a socket of each family the
// entry has an address in.
func (o *Outer) associate(caller *net.UDPConn, sender *socks5.Sender) (end func()) {
	sockets := map[bool]*inside{}
	v4, v6 := firstOfEach(o.addresses)
	for _, local := range []netip.Addr{v4, v6} {
		if !local.IsValid() {
			continue
		}
		socket, err := o.stack.ListenUDPAddrPort(netip.AddrPortFrom(local, 0))
		if err != nil {
			continue
		}
		sockets[local.Is6()] = &inside{
			UDPConn: socket, writing: relay.NewDeadline(socket.SetWriteDeadline, proxyport.OpenTimeout),
		}
		go giveBack(socket, caller, sender)
	}
	go socks5.ReadDatagrams(caller, sender, make([]byte, maxDatagram), func(where socks5.Target, body []byte) {
		to := where.Address.Unmap()
		socket := sockets[to.Is6()]
		if where.Named() || socket == nil || socket.writing.Extend() != nil {
			return
		}
		_, _ = socket.WriteTo(body, net.UDPAddrFromAddrPort(netip.AddrPortFrom(to, where.Port)))
	})
	var once sync.Once
	return func() {
		once.Do(func() {
			for _, socket := range sockets {
				_ = socket.Close()
			}
		})
	}
}

// giveBack carries what comes back on [socket] to the caller that claimed the association.
func giveBack(socket *gonet.UDPConn, caller *net.UDPConn, sender *socks5.Sender) {
	buffer := make([]byte, maxDatagram)
	framed := make([]byte, 0, socks5.DatagramHeadroom+maxDatagram)
	for {
		count, from, err := socket.ReadFrom(buffer)
		if err != nil {
			return
		}
		source, ok := from.(*net.UDPAddr)
		client := sender.Claimed()
		if !ok || !client.IsValid() {
			continue
		}
		at := source.AddrPort()
		framed = socks5.AppendDatagram(framed[:0], socks5.Target{Address: at.Addr().Unmap(), Port: at.Port()}, buffer[:count])
		if _, err := caller.WriteToUDPAddrPort(framed, client); err != nil {
			return
		}
	}
}
