package socks5

import (
	"errors"
	"net"
	"net/netip"
	"testing"
)

// controlFrom is a control connection whose far end is [peer].
type controlFrom struct {
	net.Conn
	peer netip.AddrPort
}

func (c controlFrom) RemoteAddr() net.Addr { return net.TCPAddrFromAddrPort(c.peer) }

var caller = netip.MustParseAddrPort("192.168.1.20:40000")

func TestAnAssociationIsForTheHostThatAskedForIt(t *testing.T) {
	for _, test := range []struct {
		name  string
		where Target
		want  error
	}{
		{"the host itself", Target{Address: caller.Addr(), Port: 5000}, nil},
		{"the host as IPv4 in IPv6", Target{Address: netip.AddrFrom16(caller.Addr().As16())}, nil},
		{"an unspecified address", Target{Address: netip.IPv4Unspecified()}, nil},
		{"no address at all", Target{}, nil},
		{"a name", Target{Name: "laptop.local", Port: 5000}, nil},
		{"another host", Target{Address: netip.MustParseAddr("192.168.1.21")}, ErrForeignSender},
	} {
		t.Run(test.name, func(t *testing.T) {
			_, err := SenderFor(controlFrom{peer: caller}, test.where)
			if !errors.Is(err, test.want) {
				t.Errorf("SenderFor() = %v, want %v", err, test.want)
			}
		})
	}
}

func TestTheFirstDatagramFixesTheSender(t *testing.T) {
	sender, err := SenderFor(controlFrom{peer: caller}, Target{Address: netip.IPv4Unspecified()})
	if err != nil {
		t.Fatal(err)
	}
	first := netip.AddrPortFrom(caller.Addr(), 5000)

	if sender.Claim(netip.MustParseAddrPort("192.168.1.21:5000")) {
		t.Error("another host claimed the association")
	}
	if sender.Claimed().IsValid() {
		t.Error("a refused datagram fixed the sender")
	}
	if !sender.Claim(netip.AddrPortFrom(netip.AddrFrom16(first.Addr().As16()), first.Port())) {
		t.Fatal("the host's first datagram was refused")
	}
	if sender.Claimed() != first {
		t.Errorf("Claimed() = %v, want %v", sender.Claimed(), first)
	}
	if sender.Claim(netip.AddrPortFrom(caller.Addr(), 5001)) {
		t.Error("a second port of the host took over the association")
	}
}

func TestANamedPortIsTheOnlyOneHeard(t *testing.T) {
	sender, err := SenderFor(controlFrom{peer: caller}, Target{Address: caller.Addr(), Port: 5000})
	if err != nil {
		t.Fatal(err)
	}

	if sender.Claim(netip.AddrPortFrom(caller.Addr(), 5001)) {
		t.Error("a port the request did not name was heard")
	}
	if !sender.Claim(netip.AddrPortFrom(caller.Addr(), 5000)) {
		t.Error("the named port was refused")
	}
}
