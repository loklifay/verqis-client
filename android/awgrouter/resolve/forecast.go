package resolve

import (
	"net/netip"

	"golang.org/x/net/dns/dnsmessage"

	"verqis.local/netkit/dnswire"
)

// Answerer is who a name is asked at, in the words of the desktop service.
type Answerer string

const (
	// BySession is the resolvers of the config, through the tunnel first.
	BySession Answerer = "session"

	// ByTunnel is the same resolvers with no way past the tunnel.
	ByTunnel Answerer = "tunnel"

	ByNetwork Answerer = "network"
	ByNamed   Answerer = "named"
	ByRecord  Answerer = "record"

	// ByNobody is a name kept to the network's resolvers on a network that has none for it.
	ByNobody Answerer = "none"
)

// Forecast tells who would be asked for the address of [name] now, asking nobody. The address
// goes with [ByNetwork] and [ByNamed] alone. False is a name no resolver is chosen for.
func (r *Resolver) Forecast(name string) (Answerer, netip.Addr, bool) {
	switch {
	case name == "" || dnswire.IsCanary(name):
		return "", netip.Addr{}, false
	case r.Recorded(name, dnsmessage.TypeA):
		return ByRecord, netip.Addr{}, true
	case r.tunnel == nil:
		return "", netip.Addr{}, false
	case r.open.Has(name):
		return ByTunnel, netip.Addr{}, true
	}

	var place Place
	if r.place != nil {
		place = r.place(name)
	}
	fallback := ByNobody
	var fits func(netip.Addr) bool
	switch place.Where {
	case AtNamed:
		return ByNamed, place.Resolver, true
	case AtNetworkOnly:
	case AtLocalZone:
		fits = r.inLocalNetwork
	default:
		fallback = BySession
		if r.bypass == nil {
			fallback = ByTunnel
		}
	}
	if place.Where != AtUpstream && r.network != nil && r.bypass != nil {
		current := r.network()
		if resolvers := current.fitting(fits); len(resolvers) > 0 {
			ordered, _ := current.order.Of(resolvers)
			return ByNetwork, ordered[0].Addr(), true
		}
	}
	return fallback, netip.Addr{}, true
}
