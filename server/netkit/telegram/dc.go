// Package telegram bridges a Telegram flow blocked at its datacenter to the same content over a TLS WebSocket to
// `kwsN.web.telegram.org`, as Flowseal's tg-ws-proxy (MIT) does, with no MTProto proxy secret. The payload stays
// end-to-end encrypted, and the names, addresses and datacenter table are Telegram's own and keep their names.
package telegram

import "net/netip"

// datacenterOf answers which datacenter an address belongs to, as a direct connection carries none in its header.
// IPv6 has it in the fourth hextet, `f00N` for datacenter N. IPv4 does not, as two datacenters share a /24, so the
// second of a pair is matched by value. A wrong one is not fatal, the client migrates.
func datacenterOf(address netip.Addr) (int, bool) {
	address = address.Unmap()
	if address.Is4() {
		if dc, ok := dcByIPv4[address]; ok {
			return dc, true
		}
		for _, block := range dcByIPv4Prefix {
			if block.prefix.Contains(address) {
				return block.dc, true
			}
		}
		return 0, false
	}
	if address.Is6() {
		for _, prefix := range ipv6Ranges {
			if prefix.Contains(address) {
				bytes := address.As16()
				if bytes[6] == 0xf0 && bytes[7] >= 1 && bytes[7] <= 5 {
					return int(bytes[7]), true
				}
				return 0, false
			}
		}
	}
	return 0, false
}

// The addresses that name the second datacenter of a shared /24, matched by
// value so the prefix table below can hand the rest of the /24 to the first.
// DC3 sits in DC1's Miami /24 and DC4 in DC2's Amsterdam /24, as do the test datacenters.
var dcByIPv4 = map[netip.Addr]int{
	netip.MustParseAddr("149.154.175.100"): 3,
	netip.MustParseAddr("149.154.175.117"): 3, // test
	netip.MustParseAddr("149.154.167.91"):  4,
	netip.MustParseAddr("149.154.167.92"):  4,
	netip.MustParseAddr("149.154.167.40"):  2, // test, in DC2's range already
	netip.MustParseAddr("149.154.175.10"):  1, // test, in DC1's range already
}

// The Telegram IPv4 ranges and the datacenter each falls to when no exact
// address above claimed it. The Miami /24 is DC1 and the Amsterdam /24 is DC2, the
// busier of each pair. The two Singapore ranges are DC5's alone.
var dcByIPv4Prefix = []struct {
	prefix netip.Prefix
	dc     int
}{
	{netip.MustParsePrefix("149.154.175.0/24"), 1},
	{netip.MustParsePrefix("149.154.167.0/24"), 2},
	{netip.MustParsePrefix("149.154.171.0/24"), 5},
	{netip.MustParsePrefix("91.108.56.0/22"), 5},
}

// The IPv6 ranges the datacenter nibble is trusted inside. Read outside them a
// coincidental `f00N` would name a datacenter for an address that is not
// Telegram's at all.
var ipv6Ranges = []netip.Prefix{
	netip.MustParsePrefix("2001:b28:f23c::/47"),
	netip.MustParsePrefix("2001:b28:f23f::/48"),
	netip.MustParsePrefix("2001:67c:4e8::/48"),
}
