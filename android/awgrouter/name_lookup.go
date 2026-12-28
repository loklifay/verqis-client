package awgrouter

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"time"

	"verqis-awg-router/direct"
	"verqis.local/netkit/crashes"
	"verqis.local/netkit/resolverprobe"
)

// LookupInTunnel asks the resolver at [resolver] about [name] through the
// tunnel, past the classifier, and answers a [resolverprobe.Side] as JSON. An
// error is a session that cannot ask.
func (r *Router) LookupInTunnel(name string, resolver string, timeoutMillis int32) (_ string, failure error) {
	defer crashes.Caught(&failure)
	r.mutex.Lock()
	up := r.netstack != nil
	r.mutex.Unlock()
	if !up {
		return "", errors.New("the tunnel is not up")
	}
	return lookup(name, resolver, timeoutMillis, r.dialUpstreamInTunnel)
}

// LookupPastTunnel asks the resolver at [resolver] about [name] from a socket
// [protector] keeps out of the tunnel, giving the network's own answer. An empty [resolver] is a network that named none.
func LookupPastTunnel(name string, resolver string, timeoutMillis int32, protector Protector) (_ string, failure error) {
	defer crashes.Caught(&failure)
	if protector == nil {
		return "", direct.ErrUnprotected
	}
	dialer := direct.NewDialer(protectorAdapter{protector})
	return lookup(name, resolver, timeoutMillis, func(ctx context.Context, network string, destination netip.AddrPort) (net.Conn, error) {
		return dialer.DialContext(ctx, network, destination.String())
	})
}

func lookup(name string, resolver string, timeoutMillis int32, dial resolverprobe.Dial) (string, error) {
	var address netip.AddrPort
	if resolver != "" {
		parsed, err := netip.ParseAddr(resolver)
		if err != nil {
			return "", fmt.Errorf("the resolver address is not readable: %w", err)
		}
		address = netip.AddrPortFrom(parsed, resolverprobe.Port)
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(timeoutMillis)*time.Millisecond)
	defer cancel()
	encoded, err := json.Marshal(resolverprobe.Report(ctx, address, dial, false, name))
	if err != nil {
		return "", err
	}
	return string(encoded), nil
}
