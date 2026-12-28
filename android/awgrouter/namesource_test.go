package awgrouter

import (
	"net/netip"
	"testing"
	"time"
)

// The words the screen reads. A wrong one looks exactly like a working session.
func TestWhereTheNamesOfASessionComeFrom(t *testing.T) {
	for _, want := range []struct {
		source         string
		resolving      bool
		sinceElsewhere time.Duration
		names          int
	}{
		// Nothing on the device used its own encrypted resolver, so ours answers.
		{source: "resolver", resolving: true, sinceElsewhere: never},

		// Strict Private DNS: a connection to 8.8.4.4 on 853 goes through the tunnel every few seconds.
		{source: "ignored", resolving: true, sinceElsewhere: 3 * time.Second},

		// The setting was turned off again and nothing has gone there since.
		{source: "resolver", resolving: true, sinceElsewhere: 10 * time.Minute},

		{source: "observed", sinceElsewhere: never, names: 30},
		{source: "sniffed", sinceElsewhere: never},

		// Another encrypted resolver with none of ours to compare against is not reported.
		{source: "sniffed", sinceElsewhere: time.Second},
	} {
		got := nameSourceOf(want.resolving, want.sinceElsewhere, want.names)
		if got != want.source {
			t.Errorf(
				"resolver %v, elsewhere %v ago, %d names: %q, want %q",
				want.resolving, want.sinceElsewhere, want.names, got, want.source,
			)
		}
	}
}

func TestSomethingThatNeverHappenedIsNotRecent(t *testing.T) {
	if since(0) != never {
		t.Errorf("a moment that never came is %v ago", since(0))
	}
	if age := since(time.Now().UnixNano()); age > time.Second {
		t.Errorf("a moment just now is %v ago", age)
	}
}

func TestTheFamiliesOfAResolverAreNamed(t *testing.T) {
	for _, want := range []struct {
		families  string
		addresses []string
	}{
		{families: "IPv4", addresses: []string{"198.18.0.53"}},
		{families: "IPv6", addresses: []string{"fd00:198:18::53"}},
		{families: "IPv4 and IPv6", addresses: []string{"198.18.0.53", "fd00:198:18::53"}},
		{families: "IPv4"},
	} {
		addresses := make([]netip.Addr, 0, len(want.addresses))
		for _, address := range want.addresses {
			addresses = append(addresses, netip.MustParseAddr(address))
		}
		if got := familiesOf(addresses); got != want.families {
			t.Errorf("%v named %q, want %q", want.addresses, got, want.families)
		}
	}
}
