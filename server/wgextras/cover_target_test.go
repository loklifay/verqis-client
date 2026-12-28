package wgextras

import (
	"net/netip"
	"slices"
	"testing"
	"time"
)

var (
	coverSource  = netip.MustParseAddr("10.8.1.2")
	coverGateway = netip.MustParseAddr("10.8.1.1")
	coverDNS     = netip.MustParseAddr("10.8.1.53")
)

func TestCoverAsksTheGatewayBeforeTheResolverAndSkipsTheOtherFamily(t *testing.T) {
	var asked []netip.Addr
	search := CoverSearch{
		Source:     coverSource,
		Candidates: []netip.Addr{netip.MustParseAddr("fd00::1"), coverGateway, coverDNS},
		Ask: func(candidate netip.Addr) bool {
			asked = append(asked, candidate)
			return candidate == coverDNS
		},
		Carried: func() uint64 { return 0 },
		Wait:    func(time.Duration) bool { return true },
	}

	target, found := search.Find()

	if !found || target != coverDNS {
		t.Fatalf("target = %v, %v; want the resolver", target, found)
	}
	if want := []netip.Addr{coverGateway, coverGateway, coverDNS}; !slices.Equal(asked, want) {
		t.Errorf("asked %v, want %v", asked, want)
	}
}

func TestCoverSearchesAgainOnceTheTunnelCarriesSomething(t *testing.T) {
	carried := uint64(0)
	waits, misses := 0, 0
	search := CoverSearch{
		Source:     coverSource,
		Candidates: []netip.Addr{coverGateway},
		Ask:        func(netip.Addr) bool { return carried > 0 },
		Carried:    func() uint64 { return carried },
		Wait: func(time.Duration) bool {
			waits++
			if waits == 3 {
				carried = 1500
			}
			return true
		},
		Missed: func() { misses++ },
	}

	target, found := search.Find()

	if !found || target != coverGateway {
		t.Fatalf("target = %v, %v; want the gateway once the tunnel carried something", target, found)
	}
	if misses != 1 || waits != 3 {
		t.Errorf("%d missed rounds over %d waits, want one round missed before traffic", misses, waits)
	}
}

func TestCoverGivesUpAfterItsRounds(t *testing.T) {
	carried := uint64(0)
	asks, misses := 0, 0
	search := CoverSearch{
		Source:     coverSource,
		Candidates: []netip.Addr{coverGateway},
		Ask: func(netip.Addr) bool {
			asks++
			return false
		},
		Carried: func() uint64 { return carried },
		Wait: func(time.Duration) bool {
			carried += 100
			return true
		},
		Missed: func() { misses++ },
	}

	if _, found := search.Find(); found {
		t.Fatal("a target nobody answers for was found")
	}
	if asks != CoverSearchRounds*CoverProbeAttempts || misses != CoverSearchRounds {
		t.Errorf("%d asks and %d missed rounds, want %d rounds of %d", asks, misses, CoverSearchRounds, CoverProbeAttempts)
	}
}

func TestCoverStopsWaitingWhenTheSessionEnds(t *testing.T) {
	asks := 0
	search := CoverSearch{
		Source:     coverSource,
		Candidates: []netip.Addr{coverGateway},
		Ask: func(netip.Addr) bool {
			asks++
			return false
		},
		Carried: func() uint64 { return 0 },
		Wait:    func(time.Duration) bool { return false },
	}

	if _, found := search.Find(); found {
		t.Fatal("a session that ended found a target")
	}
	if asks != CoverProbeAttempts {
		t.Errorf("%d asks, want the first round alone", asks)
	}
}
