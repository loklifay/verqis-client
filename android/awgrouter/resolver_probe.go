package awgrouter

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"time"

	"verqis-awg-router/resolve"
	"verqis.local/netkit/crashes"
	"verqis.local/netkit/resolverprobe"
)

// ResolverAnswers asks whether a resolver at [address] answers through the
// tunnel within [timeoutMillis]. The question bypasses the classifier, so it tests the server's reach, not a rule.
// An error is a session that cannot ask, silence is false.
func (r *Router) ResolverAnswers(address string, timeoutMillis int32) (_ bool, failure error) {
	defer crashes.Caught(&failure)
	resolver, err := netip.ParseAddr(address)
	if err != nil {
		return false, fmt.Errorf("the resolver address is not readable: %w", err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(timeoutMillis)*time.Millisecond)
	defer cancel()
	connection, err := r.dialUpstreamInTunnel(ctx, "udp", netip.AddrPortFrom(resolver.Unmap(), resolve.Port))
	if err != nil {
		return false, err
	}
	return resolverprobe.Ask(ctx, connection, false) == nil, nil
}

// CheckResolver asks the resolver at [address] twice through the tunnel, each time under
// [timeoutMillis], and answers a [resolverprobe.Verdict] as JSON. An error is a
// session or a [transport] that cannot ask.
func (r *Router) CheckResolver(address string, transport string, timeoutMillis int32) (_ string, failure error) {
	defer crashes.Caught(&failure)
	resolver, err := netip.ParseAddr(address)
	if err != nil {
		return "", fmt.Errorf("the resolver address is not readable: %w", err)
	}
	r.mutex.Lock()
	up, classifier := r.netstack != nil, r.classifier
	r.mutex.Unlock()
	if !up {
		return "", errors.New("the tunnel is not up")
	}
	// The session asks such a resolver past the tunnel, which this would not test.
	if classifier != nil && classifier.InLocalNetwork(resolver.Unmap()) {
		return "", errors.New("the resolver is in the device's own network")
	}
	carried := resolverprobe.Transport(transport)
	port, err := carried.Port()
	if err != nil {
		return "", err
	}
	verdict, err := resolverprobe.Check(context.Background(), netip.AddrPortFrom(resolver, port), carried,
		r.dialUpstreamInTunnel, nil, time.Duration(timeoutMillis)*time.Millisecond)
	if err != nil {
		return "", err
	}
	encoded, err := json.Marshal(verdict)
	if err != nil {
		return "", err
	}
	return string(encoded), nil
}
