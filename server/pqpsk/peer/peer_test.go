package main

import (
	"net"
	"net/netip"
	"testing"
)

func TestTheListenerIsBoundToTheTunnelAddressAndNothingElse(t *testing.T) {
	for _, address := range []string{"0.0.0.0", "::"} {
		if listener, err := listen(netip.MustParseAddr(address), 0); err == nil {
			listener.Close()
			t.Fatalf("listen took %s", address)
		}
	}
	listener, err := listen(netip.MustParseAddr("127.0.0.1"), 0)
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	bound := netip.MustParseAddrPort(listener.Addr().String())
	if bound.Addr() != netip.MustParseAddr("127.0.0.1") {
		t.Fatalf("bound to %s", bound)
	}
}

func TestTheTunnelAddressIsTheIPv4OneOfTheInterface(t *testing.T) {
	addresses := []net.Addr{
		&net.IPNet{IP: net.ParseIP("fd00::1"), Mask: net.CIDRMask(64, 128)},
		&net.IPNet{IP: net.ParseIP("10.8.1.1").To4(), Mask: net.CIDRMask(24, 32)},
	}
	address, found := tunnelAddress(addresses)
	if !found || address != netip.MustParseAddr("10.8.1.1") {
		t.Fatalf("tunnelAddress = %s, %v", address, found)
	}
	if _, found := tunnelAddress(addresses[:1]); found {
		t.Fatal("an interface without IPv4 gave an address")
	}
}
