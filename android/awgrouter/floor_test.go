package awgrouter

import (
	"net/netip"
	"testing"
)

func address(t *testing.T, text string) netip.Addr {
	t.Helper()
	parsed, err := netip.ParseAddr(text)
	if err != nil {
		t.Fatalf("%s is not an address: %v", text, err)
	}
	return parsed
}

// A measurement may lower the interface, but not below what its families require: IPv6 needs 1280.
func TestATunnelCarryingIPv6NeverGoesBelowItsMinimum(t *testing.T) {
	only4 := []netip.Addr{address(t, "10.8.1.2")}
	if floor := floorFor(only4); floor != minimumMtuV4 {
		t.Errorf("an IPv4-only tunnel got a floor of %d", floor)
	}

	both := []netip.Addr{address(t, "10.8.1.2"), address(t, "fd12:3456:789a::a08:102")}
	if floor := floorFor(both); floor != minimumMtuV6 {
		t.Errorf("a dual-stack tunnel got a floor of %d", floor)
	}
}
