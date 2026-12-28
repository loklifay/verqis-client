package socks5

import (
	"errors"
	"net"
	"net/netip"
	"sync"
)

// ErrForeignSender is an association asked for on behalf of another host than
// the one asking: on a shared port, a way to hand a neighbour the datagrams.
var ErrForeignSender = errors.New("socks5: the association names another host")

// Sender is who may send the datagrams of one association: the host of the
// control connection, from the port the request named or from any. The first
// datagram that fits fixes the source, and any other source is refused.
type Sender struct {
	address netip.Addr
	port    uint16

	mutex   sync.Mutex
	claimed netip.AddrPort
}

// SenderFor answers who may send the datagrams [where] asks to associate over
// [control]. A name, an unspecified address and a zero port all stand for the
// control connection's host (RFC 1928 §6). Another address is refused.
func SenderFor(control net.Conn, where Target) (*Sender, error) {
	peer, ok := control.RemoteAddr().(*net.TCPAddr)
	if !ok {
		return nil, ErrForeignSender
	}
	host := peer.AddrPort().Addr().Unmap()
	if where.Address.IsValid() && !where.Address.IsUnspecified() && where.Address.Unmap() != host {
		return nil, ErrForeignSender
	}
	return &Sender{address: host, port: where.Port}, nil
}

// Claim answers whether a datagram from [from] belongs to the association.
func (s *Sender) Claim(from netip.AddrPort) bool {
	from = netip.AddrPortFrom(from.Addr().Unmap(), from.Port())
	if from.Addr() != s.address || (s.port != 0 && from.Port() != s.port) {
		return false
	}
	s.mutex.Lock()
	defer s.mutex.Unlock()
	if !s.claimed.IsValid() {
		s.claimed = from
		return true
	}
	return s.claimed == from
}

// Claimed is where the association's replies go, invalid before the first datagram.
func (s *Sender) Claimed() netip.AddrPort {
	s.mutex.Lock()
	defer s.mutex.Unlock()
	return s.claimed
}
