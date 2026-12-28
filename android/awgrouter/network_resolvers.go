package awgrouter

import (
	"fmt"
	"net/netip"
	"strings"

	"verqis.local/netkit/crashes"

	"verqis-awg-router/classify"
	"verqis-awg-router/resolve"
)

// SetNetworkResolvers names the resolvers of the network under the tunnel, one address a line, before
// [Router.Start] too. It is called on every change of network, even to the same addresses, as an
// answer of the network left does not hold on the new one. An unreadable line changes nothing.
func (r *Router) SetNetworkResolvers(list string) (failure error) {
	defer crashes.Caught(&failure)
	var resolvers []netip.Addr
	for _, line := range strings.Split(list, "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		address, err := netip.ParseAddr(line)
		if err != nil {
			return fmt.Errorf("a resolver of the network is not readable: %w", err)
		}
		resolvers = append(resolvers, address)
	}
	r.network.Store(resolve.NewNetwork(resolvers))
	return nil
}

// placeOf is the order the desktop service asks in: a rule, a local zone, then the network for a
// name that leaves past the tunnel.
func placeOf(classifier *classify.Classifier) func(name string) resolve.Place {
	return func(name string) resolve.Place {
		if resolver, ruled := classifier.ResolverOf(name); ruled {
			if !resolver.IsValid() {
				return resolve.Place{Where: resolve.AtNetworkOnly}
			}
			return resolve.Place{
				Where: resolve.AtNamed, Resolver: resolver, Direct: classifier.LeavesPlainly(name),
			}
		}
		if classifier.InLocalZone(name) {
			return resolve.Place{Where: resolve.AtLocalZone}
		}
		if classifier.AsksBypassedLocally() && classifier.LeavesPlainly(name) {
			return resolve.Place{Where: resolve.AtNetwork}
		}
		return resolve.Place{}
	}
}

func carriesIPv6(local []netip.Addr) bool {
	for _, address := range local {
		if address.Is6() && !address.Is4In6() {
			return true
		}
	}
	return false
}
