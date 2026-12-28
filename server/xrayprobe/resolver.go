package xrayprobe

import (
	"context"
	"fmt"
	"net"
	"net/netip"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/core"
	"verqis.local/netkit/resolverprobe"
)

// ResolverAnswers asks the resolver at [resolver] one question through each of
// [tags] of a core already carrying a session, and answers whether any got a response.
// It goes past the core's routing over TCP, unless [datagram] asks about UDP. A refused dial reads as silence.
func ResolverAnswers(ctx context.Context, instance *core.Instance, tags []string, resolver netip.AddrPort, datagram bool) (bool, error) {
	if len(tags) == 0 {
		return false, fmt.Errorf("%w: no outbound named", ErrInvalidDocument)
	}
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	answers := make(chan error, len(tags))
	address, port := xnet.IPAddress(resolver.Addr().AsSlice()), xnet.Port(resolver.Port())
	destination := xnet.TCPDestination(address, port)
	if datagram {
		destination = xnet.UDPDestination(address, port)
	}
	for _, tag := range tags {
		go func() {
			connection, err := core.Dial(session.SetForcedOutboundTagToContext(ctx, tag), instance, destination)
			if err != nil {
				answers <- err
				return
			}
			answers <- resolverprobe.Ask(ctx, connection, !datagram)
		}()
	}
	for range tags {
		if <-answers == nil {
			return true, nil
		}
	}
	return false, nil
}

// Lookup asks the resolver at [resolver] about [name] through each of [tags]
// together, over TCP as [ResolverAnswers] does, and reports the first that
// answered, or the last word of those that did not.
func Lookup(ctx context.Context, instance *core.Instance, tags []string, resolver netip.AddrPort, name string) (resolverprobe.Side, error) {
	if len(tags) == 0 {
		return resolverprobe.Side{}, fmt.Errorf("%w: no outbound named", ErrInvalidDocument)
	}
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	sides := make(chan resolverprobe.Side, len(tags))
	for _, tag := range tags {
		go func() {
			dial := func(ctx context.Context, _ string, destination netip.AddrPort) (net.Conn, error) {
				target := xnet.TCPDestination(xnet.IPAddress(destination.Addr().AsSlice()), xnet.Port(destination.Port()))
				return core.Dial(session.SetForcedOutboundTagToContext(ctx, tag), instance, target)
			}
			sides <- resolverprobe.Report(ctx, resolver, dial, true, name)
		}()
	}
	var last resolverprobe.Side
	for range tags {
		last = <-sides
		if last.Status == resolverprobe.StatusAnswered {
			return last, nil
		}
	}
	return last, nil
}
