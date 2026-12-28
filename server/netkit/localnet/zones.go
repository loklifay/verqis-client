package localnet

import (
	"net/netip"
	"strconv"
	"strings"

	"verqis.local/netkit/nameindex"
)

// nameZones are answered by the network's own resolver or by nobody: home.arpa (RFC 8375),
// local beside mDNS, and the defaults routers hand out. internal is not here, the server's
// resolver serves the devices of the tunnel under it.
var nameZones = []string{"home.arpa", "local", "lan", "home", "localdomain"}

// Zones are the names only the network under the tunnel can answer: the
// fixed zones above and the reverse zones of addresses that leave past the
// tunnel as local. A nil value owns nothing.
type Zones struct {
	networks []netip.Prefix
	tunnel   []netip.Prefix
}

// NewZones owns the reverse zones inside [networks], except where a
// narrower prefix of [tunnel] keeps the addresses in the tunnel, as the longer
// route does with their traffic.
func NewZones(networks, tunnel []netip.Prefix) *Zones {
	return &Zones{networks: networks, tunnel: tunnel}
}

// Owns answers whether [name] belongs to the network rather than to any
// resolver across the tunnel.
func (z *Zones) Owns(name string) bool {
	if z == nil {
		return false
	}
	name = nameindex.Canonical(name)
	for _, zone := range nameZones {
		if name == zone || strings.HasSuffix(name, "."+zone) {
			return true
		}
	}
	reversed, ok := reversePrefix(name)
	return ok && z.leavesLocally(reversed)
}

// Answers reports whether a resolver at [address] may be asked about these names: one on this
// machine or in the local network. A public one the network hands out knows none of them and
// would only see them in the open.
func (z *Zones) Answers(address netip.Addr) bool {
	address = address.Unmap().WithZone("")
	return address.IsLoopback() || z.leavesLocally(netip.PrefixFrom(address, address.BitLen()))
}

func (z *Zones) leavesLocally(asked netip.Prefix) bool {
	for _, network := range z.networks {
		if network.Bits() > asked.Bits() || !network.Contains(asked.Addr()) {
			continue
		}
		kept := false
		for _, inside := range z.tunnel {
			if inside.Bits() > network.Bits() && inside.Overlaps(asked) {
				kept = true
				break
			}
		}
		if !kept {
			return true
		}
	}
	return false
}

// reversePrefix reads a name under in-addr.arpa or ip6.arpa as the prefix it
// stands for: 168.192.in-addr.arpa is 192.168.0.0/16.
func reversePrefix(name string) (netip.Prefix, bool) {
	if labels, ok := strings.CutSuffix(name, ".in-addr.arpa"); ok {
		return reverseV4(strings.Split(labels, "."))
	}
	if labels, ok := strings.CutSuffix(name, ".ip6.arpa"); ok {
		return reverseV6(strings.Split(labels, "."))
	}
	return netip.Prefix{}, false
}

func reverseV4(labels []string) (netip.Prefix, bool) {
	if len(labels) > 4 {
		return netip.Prefix{}, false
	}
	var octets [4]byte
	for index, label := range labels {
		value, err := strconv.ParseUint(label, 10, 8)
		if err != nil || strconv.FormatUint(value, 10) != label {
			return netip.Prefix{}, false
		}
		octets[len(labels)-1-index] = byte(value)
	}
	return netip.PrefixFrom(netip.AddrFrom4(octets), 8*len(labels)), true
}

func reverseV6(labels []string) (netip.Prefix, bool) {
	if len(labels) > 32 {
		return netip.Prefix{}, false
	}
	var bytes [16]byte
	for index, label := range labels {
		if len(label) != 1 {
			return netip.Prefix{}, false
		}
		nibble, err := strconv.ParseUint(label, 16, 4)
		if err != nil {
			return netip.Prefix{}, false
		}
		position := len(labels) - 1 - index
		if position%2 == 0 {
			bytes[position/2] |= byte(nibble) << 4
		} else {
			bytes[position/2] |= byte(nibble)
		}
	}
	return netip.PrefixFrom(netip.AddrFrom16(bytes), 4*len(labels)), true
}
