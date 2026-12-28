// Package localnet narrows the local networks a session sends past the tunnel
// to the subnets of the networks the device stands on, the same way on every
// platform that reads them.
package localnet

import (
	"cmp"
	"net/netip"
	"slices"
)

// Subnets are the networks [addresses] stand on, each address masked to its
// on-link length: loopback, link-local, multicast and a zero length aside,
// since none of them says which network a host is on.
func Subnets(addresses []netip.Prefix) []netip.Prefix {
	subnets := make([]netip.Prefix, 0, len(addresses))
	for _, address := range addresses {
		ip := address.Addr().Unmap()
		if !address.IsValid() || address.Bits() == 0 || ip.IsUnspecified() || ip.IsLoopback() ||
			ip.IsLinkLocalUnicast() || ip.IsMulticast() {
			continue
		}
		bits := address.Bits()
		if address.Addr().Is4In6() {
			bits -= 96
		}
		if subnet, err := ip.Prefix(bits); err == nil {
			subnets = append(subnets, subnet)
		}
	}
	return sorted(subnets)
}

// Narrow is the part of [candidates] inside [connected]: a candidate holding a
// subnet gives the subnet, one inside a subnet stays itself, and one meeting
// none gives nothing.
func Narrow(candidates, connected []netip.Prefix) []netip.Prefix {
	var narrowed []netip.Prefix
	for _, candidate := range candidates {
		candidate = candidate.Masked()
		for _, subnet := range connected {
			subnet = subnet.Masked()
			if candidate.Addr().Is4() != subnet.Addr().Is4() {
				continue
			}
			switch {
			case candidate.Bits() <= subnet.Bits() && candidate.Contains(subnet.Addr()):
				narrowed = append(narrowed, subnet)
			case subnet.Bits() <= candidate.Bits() && subnet.Contains(candidate.Addr()):
				narrowed = append(narrowed, candidate)
			}
		}
	}
	return sorted(narrowed)
}

// sorted keeps one of each, IPv4 first, so two readings of one network compare
// equal.
func sorted(prefixes []netip.Prefix) []netip.Prefix {
	slices.SortFunc(prefixes, func(left, right netip.Prefix) int {
		return cmp.Or(
			cmp.Compare(left.Addr().BitLen(), right.Addr().BitLen()),
			left.Addr().Compare(right.Addr()),
			cmp.Compare(left.Bits(), right.Bits()),
		)
	})
	return slices.Compact(prefixes)
}
