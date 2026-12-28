package telegram

import (
	"net/netip"
	"testing"
)

func TestTheDatacenterIsReadFromTheAddress(t *testing.T) {
	for address, want := range map[string]int{
		"149.154.175.53":        1, // in DC1's Miami /24
		"149.154.175.5":         1, // an address no exact entry names falls to DC1
		"149.154.167.51":        2, // in DC2's Amsterdam /24
		"149.154.167.7":         2,
		"149.154.175.100":       3, // DC3 named out of DC1's /24 by value
		"149.154.167.91":        4, // DC4 named out of DC2's /24 by value
		"149.154.171.5":         5,
		"91.108.56.130":         5,
		"91.108.59.7":           5,
		"149.154.175.10":        1, // test
		"2001:b28:f23d:f001::a": 1,
		"2001:67c:4e8:f002::a":  2,
		"2001:b28:f23f:f005::a": 5,
	} {
		if got, ok := datacenterOf(netip.MustParseAddr(address)); !ok || got != want {
			t.Errorf("%s = %d (ok %v), wanted %d", address, got, ok, want)
		}
	}
}

func TestAnAddressOutsideTelegramIsNotRelayed(t *testing.T) {
	for _, address := range []string{
		"8.8.8.8",
		"149.154.160.1",         // Telegram's range but not a datacenter address
		"2001:4860:4860::8888",  // a coincidental f00N would decide nothing here
		"2001:b28:f23d:f009::a", // in range, but no ninth datacenter
	} {
		if _, ok := datacenterOf(netip.MustParseAddr(address)); ok {
			t.Errorf("%s was taken for a datacenter", address)
		}
	}
}
