package dpiprobe

import (
	"errors"
	"net/netip"
	"slices"
)

// TargetsPerFamily and TargetsAtMost bound a candidate to a few handshakes: a full walk stretches the
// search, and a burst of handshakes for one name is what a box freezes an address for.
const (
	TargetsPerFamily = 2
	TargetsAtMost    = 3
)

// Targets takes IPv4 first, which every network carries, then IPv6, each only
// where [v4] or [v6] says the family leads out, and no address twice. Whether
// it does is the platform's to say.
func Targets(addresses []netip.Addr, v4, v6 bool) []netip.Addr {
	var targets []netip.Addr
	for _, family := range []struct {
		is        func(netip.Addr) bool
		reachable bool
	}{{netip.Addr.Is4, v4}, {netip.Addr.Is6, v6}} {
		if !family.reachable {
			continue
		}
		taken := 0
		for _, address := range addresses {
			address = address.Unmap()
			if !family.is(address) || taken == TargetsPerFamily || len(targets) == TargetsAtMost {
				continue
			}
			if slices.Contains(targets, address) {
				continue
			}
			targets = append(targets, address)
			taken++
		}
	}
	return targets
}

// Family names an address's family in a candidate's failure.
func Family(address netip.Addr) string {
	if address.Is4() {
		return "IPv4"
	}
	return "IPv6"
}

// ErrSpoofed is a name the network's resolver answered only with addresses no
// public site has: a block page or a split-horizon zone alike, and either way
// every candidate would fail on them for no fault of its own.
var ErrSpoofed = errors.New("the network's resolver answered only reserved addresses")

// reserved is where a resolver points a name it blocks: nowhere, this device,
// its own network or a carrier's, or the benchmark range fake-IP proxies use.
var reserved = []netip.Prefix{
	netip.MustParsePrefix("0.0.0.0/8"),
	netip.MustParsePrefix("10.0.0.0/8"),
	netip.MustParsePrefix("100.64.0.0/10"),
	netip.MustParsePrefix("127.0.0.0/8"),
	netip.MustParsePrefix("169.254.0.0/16"),
	netip.MustParsePrefix("172.16.0.0/12"),
	netip.MustParsePrefix("192.168.0.0/16"),
	netip.MustParsePrefix("198.18.0.0/15"),
	netip.MustParsePrefix("224.0.0.0/3"),
	netip.MustParsePrefix("::/127"),
	netip.MustParsePrefix("fc00::/7"),
	netip.MustParsePrefix("fe80::/10"),
	netip.MustParsePrefix("ff00::/8"),
}

// Spoofed is [addresses] holding something and all of it reserved.
func Spoofed(addresses []netip.Addr) bool {
	if len(addresses) == 0 {
		return false
	}
	for _, address := range addresses {
		address = address.Unmap()
		if !slices.ContainsFunc(reserved, func(prefix netip.Prefix) bool { return prefix.Contains(address) }) {
			return false
		}
	}
	return true
}
