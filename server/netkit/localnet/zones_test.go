package localnet

import (
	"net/netip"
	"testing"
)

func TestLocalZonesOwnOnlyWhatTheNetworkAlonePutsANameTo(t *testing.T) {
	zones := NewZones(
		[]netip.Prefix{
			netip.MustParsePrefix("10.0.0.0/8"),
			netip.MustParsePrefix("172.16.0.0/12"),
			netip.MustParsePrefix("192.168.0.0/16"),
			netip.MustParsePrefix("fe80::/10"),
		},
		[]netip.Prefix{
			netip.MustParsePrefix("10.8.1.0/24"),
			netip.MustParsePrefix("172.29.172.254/32"),
		},
	)

	for _, test := range []struct {
		name string
		want bool
	}{
		{"nas.lan", true},
		{"NAS.LAN.", true},
		{"printer.home.arpa", true},
		{"router.home", true},
		{"pc.localdomain", true},
		{"server.corp.local", true},
		{"lan", true},
		{"noutbuk.internal", false},
		{"www.example.com", false},
		{"plan.example", false},
		{"5.1.168.192.in-addr.arpa", true},
		{"168.192.in-addr.arpa", true},
		{"1.0.0.10.in-addr.arpa", true},
		{"172.in-addr.arpa", false},
		{"8.8.8.8.in-addr.arpa", false},
		{"2.1.8.10.in-addr.arpa", false},
		{"254.172.29.172.in-addr.arpa", false},
		{"8.10.in-addr.arpa", false},
		{"1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.8.e.f.ip6.arpa", true},
		{"1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.1.0.0.2.ip6.arpa", false},
		{"256.1.168.192.in-addr.arpa", false},
		{"01.1.168.192.in-addr.arpa", false},
		{"1.1.1.168.192.in-addr.arpa", false},
		{"in-addr.arpa", false},
		{"x.e.f.ip6.arpa", false},
	} {
		if got := zones.Owns(test.name); got != test.want {
			t.Errorf("%s: owned %v, want %v", test.name, got, test.want)
		}
	}
}

func TestNoLocalZonesOwnNothing(t *testing.T) {
	var zones *Zones

	if zones.Owns("nas.lan") {
		t.Error("an absent set of zones owned a local name")
	}
}
