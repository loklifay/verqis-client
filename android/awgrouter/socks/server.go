// Package socks puts the router behind the proxy port of [verqis.local/netkit/proxyport],
// for a session that takes traffic on a port and not on a tun interface.
// The port knows the protocol, a [Route] decides where a flow goes.
package socks

import (
	"context"
	"net"
	"net/netip"
	"time"

	"verqis.local/netkit/proxyport"
	"verqis.local/netkit/socks5"
)

// How long a datagram socket of an association keeps its place after the last
// datagram through it.
const datagramIdle = 60 * time.Second

type Target = socks5.Target

// Answer is the addresses of a target, most preferred first. Inside is whether a
// resolver inside the tunnel gave them, so a flow sent past it has them asked for again.
type Answer struct {
	Addresses []netip.Addr
	Inside    bool
}

// Route decides which way a flow goes and what a name resolves to.
type Route interface {
	// Resolve turns the name of [where] into its addresses, for a flow to it on `tcp` or `udp`.
	Resolve(ctx context.Context, network string, where Target) (Answer, error)

	// Open dials the target on `tcp` or `udp`, the rules deciding by the first address of [answer].
	Open(ctx context.Context, network string, where Target, answer Answer) (net.Conn, error)
}

// Server is the listener with a [Route] behind it.
type Server struct {
	proxyport.Port
	Route Route

	destinations destinations
}

func (s *Server) Start() error {
	s.Dial = s.open
	s.Associate = s.associate
	return s.Port.Start()
}

// open resolves what has to be resolved and asks the route for a connection.
// A name the route could not resolve ends the flow, as the same side would be asked again.
func (s *Server) open(ctx context.Context, where Target) (net.Conn, error) {
	if !where.Named() {
		return s.Route.Open(ctx, "tcp", where, written(where))
	}
	resolved, err := s.Route.Resolve(ctx, "tcp", where)
	if err != nil {
		return nil, err
	}
	return s.Route.Open(ctx, "tcp", where, resolved)
}

// written is the answer of a target that came as an address.
func written(where Target) Answer {
	return Answer{Addresses: []netip.Addr{where.Address}}
}
