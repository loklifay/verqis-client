package classify

import (
	"fmt"
	"net/netip"
	"strings"

	"verqis.local/netkit/localnet"

	"verqis-awg-router/router"
)

// askNetwork is the word a rule names the resolvers of the network under the tunnel by.
const askNetwork = "network"

// ResolverRule says who a name is asked at, apart from where its flows go.
type ResolverRule struct {
	Kind  Kind   `json:"kind"`
	Value string `json:"value"`

	// Resolver is an address or [askNetwork].
	Resolver string `json:"resolver"`

	address netip.Addr
}

// readResolvers drops a rule that names no name or nobody to ask, keeping the rest.
func (r *Rules) readResolvers(list []ResolverRule) {
	for _, rule := range list {
		address, err := netip.ParseAddr(rule.Resolver)
		if err != nil && rule.Resolver != askNetwork || canonical(rule.Value) == "" {
			continue
		}
		rule.address = address.Unmap()
		switch rule.Kind {
		case KindDomain:
			r.resolvers.AddName(rule.Value, rule)
		case KindZone:
			r.resolvers.AddZone(rule.Value, rule)
		}
	}
}

// readPlainResolvers keeps them apart from [Rules.List], where one more entry
// would put every stream of the session on the slow path.
func (r *Rules) readPlainResolvers(list []string) {
	for _, written := range list {
		address, err := netip.ParseAddr(written)
		if err != nil {
			r.unread = append(r.unread, fmt.Errorf("a resolver asked openly alone was dropped: %w", err))
			continue
		}
		if r.plainResolvers == nil {
			r.plainResolvers = make(map[netip.Addr]struct{}, len(list))
		}
		r.plainResolvers[address.Unmap()] = struct{}{}
	}
}

// refusesEncrypted answers whether [flow] is DNS over TLS, QUIC or HTTP/3 to a
// resolver of [Policy.PlainResolvers].
func (r *Rules) refusesEncrypted(flow router.Flow) bool {
	port := flow.Target.Port()
	if port != encryptedResolverPort && (port != http3Port || flow.Protocol != router.ProtocolUDP) {
		return false
	}
	_, plain := r.plainResolvers[flow.Target.Addr().Unmap()]
	return plain
}

// ResolverOf answers the resolver a rule names for [name], the zero address for the network's
// own, and false where no rule does.
func (c *Classifier) ResolverOf(name string) (netip.Addr, bool) {
	rule, found := c.rules.Load().resolvers.Match(name)
	return rule.address, found
}

// LeavesPlainly answers whether the flows of [name] go past the tunnel unwritten. One written
// with the bypass does not count: a network that blocks a name answers it falsely too.
func (c *Classifier) LeavesPlainly(name string) bool {
	direction, _ := c.rules.Load().Match(name)
	return direction == router.DirectionDirect && !c.movesIntoTunnel(name, netip.Addr{}, Traffic{})
}

// AsksBypassedLocally is [Policy.ResolveBypassLocally].
func (c *Classifier) AsksBypassedLocally() bool { return c.rules.Load().ResolveBypassLocally }

// InLocalZone answers whether only the local network can tell [name]: a zone routers hand out,
// or the reverse zone of an address that leaves past the tunnel as local.
func (c *Classifier) InLocalZone(name string) bool {
	rules := c.rules.Load()
	if !rules.LocalNames {
		return false
	}
	var networks, tunnel []netip.Prefix
	if strings.HasSuffix(canonical(name), ".arpa") {
		networks, tunnel = rules.localAndTunnel()
	}
	return localnet.NewZones(networks, tunnel).Owns(name)
}

func (r *Rules) localAndTunnel() (networks, tunnel []netip.Prefix) {
	for _, rule := range r.Prefixes {
		switch {
		case rule.when != nil:
		case rule.Direction == router.DirectionTunnel && rule.Prefix.Bits() > 0:
			tunnel = append(tunnel, rule.Prefix)
		case rule.Origin != OriginLocalNetwork:
		case !rule.Connected:
			networks = append(networks, rule.Prefix)
		default:
			if held := connectedNetworks.Load(); held != nil {
				networks = append(networks, localnet.Narrow([]netip.Prefix{rule.Prefix}, *held)...)
			}
		}
	}
	return networks, tunnel
}

// KeptFromIPv6 answers whether a rule, not the default, keeps flows of [name] in the tunnel or
// refuses them. Where the tunnel carries no IPv6 the system sends that family past this router
// and the rule with it.
func (c *Classifier) KeptFromIPv6(name string) bool {
	rules := c.rules.Load()
	keeps := func(matched Match) bool {
		return matched.Direction == router.DirectionTunnel || matched.Direction == router.DirectionBlock
	}
	if matched, found := rules.MatchRule(name); found && keeps(matched) {
		return true
	}
	if rules.held == nil {
		return false
	}
	_, found := rules.held.lists.First(name, keeps)
	return found
}
