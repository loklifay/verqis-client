package awgrouter

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"strings"
	"time"

	"verqis-awg-router/direct"
	"verqis.local/netkit/crashes"
	"verqis.local/netkit/serverdns"
)

// ResolveServer asks encrypted resolvers for [host] from sockets [protector] keeps out of the tunnel.
// It answers the addresses one per line and the resolver that gave them on the last.
// The network's own resolver is the caller's to ask after an error, as only the platform knows it.
func ResolveServer(host string, upstreams string, ipv4, ipv6 bool, timeoutMillis int32, protector Protector) (_ string, failure error) {
	defer crashes.Caught(&failure)
	if protector == nil {
		return "", direct.ErrUnprotected
	}
	listed, unreadable := serverdns.Upstreams(strings.Split(upstreams, "\n"))
	dialer := direct.NewDialer(protectorAdapter{protector})
	resolver := &serverdns.Resolver{
		Upstreams: listed,
		Dial: func(ctx context.Context, network string, address netip.AddrPort) (net.Conn, error) {
			return dialer.DialContext(ctx, network, address.String())
		},
		Families: func() serverdns.Families { return serverdns.Families{IPv4: ipv4, IPv6: ipv6} },
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(timeoutMillis)*time.Millisecond)
	defer cancel()
	answer, err := resolver.Lookup(ctx, host)
	if err != nil {
		return "", errors.Join(err, unreadable)
	}
	lines := make([]string, 0, len(answer.Addresses)+1)
	for _, address := range answer.Addresses {
		lines = append(lines, address.String())
	}
	return strings.Join(append(lines, answer.By), "\n"), nil
}
