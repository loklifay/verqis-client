package resolve

import (
	"context"
	"net/netip"

	"golang.org/x/net/dns/dnsmessage"

	"verqis.local/netkit/failover"
)

// Where is whom a name is asked at.
type Where uint8

const (
	// AtUpstream is the resolvers of the config.
	AtUpstream Where = iota

	// AtNetwork is the resolvers of the network under the tunnel, and those of the config where it has none.
	AtNetwork

	// AtNetworkOnly is the same with nobody to fall back on, for a name a rule sends there.
	AtNetworkOnly

	// AtLocalZone is the network's resolvers that stand in the local network. Without one the
	// name does not exist, as nobody else holds the zone (RFC 6303).
	AtLocalZone

	// AtNamed is [Place.Resolver] alone.
	AtNamed
)

// Place is where one name is asked. Every place but [AtUpstream] is asked in the open on [Port].
type Place struct {
	Where    Where
	Resolver netip.Addr

	// Direct asks [Place.Resolver] past the tunnel, the way the name's own flows go.
	Direct bool
}

// Network is the resolvers of one network the device stood on. Another value is another network,
// even with the same addresses, so an answer can be told from one of a network already left.
type Network struct {
	resolvers []netip.AddrPort
	order     failover.Order[netip.AddrPort]
}

func NewNetwork(resolvers []netip.Addr) *Network {
	network := &Network{resolvers: make([]netip.AddrPort, 0, len(resolvers))}
	for _, resolver := range resolvers {
		network.resolvers = append(network.resolvers, netip.AddrPortFrom(resolver.Unmap(), Port))
	}
	return network
}

// askPlaced answers a name asked anywhere but at the upstream, with what learns from the answer,
// and false where it is the upstream's after all.
func (r *Resolver) askPlaced(
	ctx context.Context, place Place, network string, query []byte,
	header dnsmessage.Header, question dnsmessage.Question,
) (answer []byte, observe func(payload []byte), placed bool) {
	switch place.Where {
	case AtNamed:
		observe = r.observe()
		return r.askNamed(ctx, place, network, query), observe, true
	case AtNetworkOnly:
		answer, observe, _ = r.askNetwork(ctx, network, query, nil)
		return answer, observe, true
	case AtLocalZone:
		answer, observe, placed = r.askNetwork(ctx, network, query, r.inLocalNetwork)
		if !placed {
			answer = refusal(header, question, dnsmessage.RCodeNameError)
		}
		return answer, observe, true
	case AtNetwork:
		return r.askNetwork(ctx, network, query, nil)
	}
	return nil, nil, false
}

func (r *Resolver) askNamed(ctx context.Context, place Place, network string, query []byte) []byte {
	dial, past := r.tunnel, false
	if r.bypass != nil && (dial == nil || place.Direct || r.local != nil && r.local(place.Resolver)) {
		dial, past = r.bypass, true
	}
	var order failover.Order[netip.AddrPort]
	named := []netip.AddrPort{netip.AddrPortFrom(place.Resolver, Port)}
	answer, declined, _ := r.askInOrder(ctx, &order, named, dial, past, true, network, query)
	if answer == nil {
		return declined
	}
	return answer
}

// askNetwork asks the network's resolvers that [fits] takes, nil takes all, and answers false
// where there is none. An answer of a network left meanwhile is dropped and asked for once more.
func (r *Resolver) askNetwork(
	ctx context.Context, network string, query []byte, fits func(netip.Addr) bool,
) (_ []byte, observe func(payload []byte), asked bool) {
	// Before the network is read, so an answer of the one left is never learned as the new one's.
	observe = r.observe()
	if r.network == nil || r.bypass == nil {
		return nil, observe, false
	}
	for range 2 {
		current := r.network()
		resolvers := current.fitting(fits)
		if len(resolvers) == 0 {
			return nil, observe, asked
		}
		asked = true
		answer, declined, _ := r.askInOrder(ctx, &current.order, resolvers, r.bypass, true, true, network, query)
		if r.network() != current {
			observe = r.observe()
			continue
		}
		if answer == nil {
			return declined, observe, true
		}
		return answer, observe, true
	}
	return nil, observe, true
}

// fitting are the resolvers [fits] takes, nil takes all.
func (n *Network) fitting(fits func(netip.Addr) bool) []netip.AddrPort {
	if n == nil {
		return nil
	}
	if fits == nil {
		return n.resolvers
	}
	fitting := make([]netip.AddrPort, 0, len(n.resolvers))
	for _, resolver := range n.resolvers {
		if fits(resolver.Addr()) {
			fitting = append(fitting, resolver)
		}
	}
	return fitting
}

// inLocalNetwork keeps a public resolver the network hands out from a local name: it knows none
// and would only see it in the open.
func (r *Resolver) inLocalNetwork(address netip.Addr) bool {
	return address.IsLoopback() || r.local != nil && r.local(address.WithZone(""))
}
