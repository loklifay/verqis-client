package dpiprobe

import (
	"net/netip"
	"strings"
	"testing"
)

// The rule both platforms pick by: a few of each family that leads out, IPv4
// first, no address twice, a mapped IPv4 as the IPv4 it is.
func TestTheTargetsAreAFewOfEachFamilyThatLeadsOut(t *testing.T) {
	addresses := []netip.Addr{
		netip.MustParseAddr("203.0.113.1"),
		netip.MustParseAddr("203.0.113.2"),
		netip.MustParseAddr("203.0.113.3"),
		netip.MustParseAddr("2001:db8::1"),
		netip.MustParseAddr("2001:db8::2"),
		netip.MustParseAddr("::ffff:203.0.113.1"),
	}
	describe := func(targets []netip.Addr) string {
		named := make([]string, 0, len(targets))
		for _, target := range targets {
			named = append(named, target.String())
		}
		return strings.Join(named, " ")
	}

	for _, entry := range []struct {
		v4, v6 bool
		want   string
	}{
		{true, true, "203.0.113.1 203.0.113.2 2001:db8::1"},
		{true, false, "203.0.113.1 203.0.113.2"},
		{false, true, "2001:db8::1 2001:db8::2"},
		{false, false, ""},
	} {
		if got := describe(Targets(addresses, entry.v4, entry.v6)); got != entry.want {
			t.Errorf("v4 %v, v6 %v: %q, want %q", entry.v4, entry.v6, got, entry.want)
		}
	}
}

func TestAMappedAddressIsNamedByTheFamilyItIs(t *testing.T) {
	if family := Family(netip.MustParseAddr("::ffff:203.0.113.1").Unmap()); family != "IPv4" {
		t.Errorf("family = %s", family)
	}
	if family := Family(netip.MustParseAddr("2001:db8::1")); family != "IPv6" {
		t.Errorf("family = %s", family)
	}
}

// A block page on the resolver's own network, an intranet name or nowhere at all
// is no public site. One public address among them makes the answer a public one.
func TestOnlyAnAnswerOfReservedAddressesIsSpoofed(t *testing.T) {
	for _, entry := range []struct {
		addresses []string
		want      bool
	}{
		{[]string{"0.0.0.0"}, true},
		{[]string{"127.0.0.1", "::1"}, true},
		{[]string{"10.10.34.36", "::ffff:192.168.1.1"}, true},
		{[]string{"198.18.0.7"}, true},
		{[]string{"10.10.34.36", "203.0.113.1"}, false},
		{[]string{"2001:db8::1"}, false},
		{nil, false},
	} {
		addresses := make([]netip.Addr, 0, len(entry.addresses))
		for _, address := range entry.addresses {
			addresses = append(addresses, netip.MustParseAddr(address))
		}
		if got := Spoofed(addresses); got != entry.want {
			t.Errorf("Spoofed(%v) = %v, want %v", entry.addresses, got, entry.want)
		}
	}
}
