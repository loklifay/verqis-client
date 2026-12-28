package awgrouter

import (
	"context"
	"net"
	"net/netip"
	"strconv"

	"golang.org/x/net/dns/dnsmessage"
	"verqis.local/netkit/dnswire"
	"verqis.local/netkit/race"

	"verqis-awg-router/direct"
	"verqis-awg-router/resolve"
)

// telegramDialer opens the WebSocket side of the Telegram relay: the endpoint is resolved
// by the session's own resolver and dialled on a protected socket, past the tunnel and the system resolver.
type telegramDialer struct {
	dialer *direct.Dialer

	// resolver is nil for a session that raised none.
	resolver exchanger
}

// exchanger is the part of [resolve.Resolver] the relay asks.
type exchanger interface {
	Exchange(ctx context.Context, network string, query []byte) []byte
}

func (d telegramDialer) Dial(ctx context.Context, hostport string) (net.Conn, error) {
	host, port, err := endpointOf(hostport)
	if err != nil {
		return nil, err
	}

	// An address dials straight through: the fallback for a flow that turned out not to be Telegram.
	if address, err := netip.ParseAddr(host); err == nil {
		return d.dialer.DialContext(ctx, "tcp", netip.AddrPortFrom(address, port).String())
	}
	if d.resolver == nil {
		return d.dialer.DialContext(ctx, "tcp", hostport)
	}

	addresses, err := d.lookup(ctx, host)
	if err == nil && len(addresses) == 0 {
		err = errNothingAnswered
	}
	if err != nil {
		return nil, err
	}
	return dialAny(ctx, d.dialer, addresses, port)
}

// endpointOf reads the `host:port` the relay dials.
func endpointOf(hostport string) (string, uint16, error) {
	host, portText, err := net.SplitHostPort(hostport)
	if err != nil {
		return "", 0, err
	}
	port, err := strconv.ParseUint(portText, 10, 16)
	if err != nil {
		return "", 0, err
	}
	return host, uint16(port), nil
}

// dialAny races the addresses of one endpoint on protected sockets.
func dialAny(ctx context.Context, dialer *direct.Dialer, addresses []netip.Addr, port uint16) (net.Conn, error) {
	return race.Dial(ctx, addresses, func(ctx context.Context, address netip.Addr) (net.Conn, error) {
		return dialer.DialContext(ctx, "tcp", netip.AddrPortFrom(address, port).String())
	})
}

// lookup asks the session's resolver for both families of a name, keeping it off the system stub.
// A truncated answer is asked again over a stream.
func (d telegramDialer) lookup(ctx context.Context, host string) ([]netip.Addr, error) {
	kinds := []dnsmessage.Type{dnsmessage.TypeA, dnsmessage.TypeAAAA}
	return eachFamily(ctx, kinds, func(ctx context.Context, kind dnsmessage.Type) ([]netip.Addr, error) {
		query, err := resolve.Query(host, kind)
		if err != nil {
			return nil, err
		}
		answer := d.resolver.Exchange(ctx, "udp", query)
		if truncated(answer) {
			answer = d.resolver.Exchange(ctx, "tcp", query)
		}
		if answer == nil || dnswire.Unanswered(answer) {
			return nil, errUnanswered
		}
		return addressesIn(answer, kind), nil
	})
}
