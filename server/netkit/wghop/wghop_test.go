package wghop

import (
	"bytes"
	"net/netip"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun/netstack"
)

func TestAnEntryTooNarrowForASecondTunnelIsRefused(t *testing.T) {
	if _, err := StartOuter(Hop{Addresses: []netip.Addr{netip.MustParseAddr("10.0.0.2")}, MTU: 600}, nil, nil); err == nil {
		t.Fatal("an entry of 600 bytes was raised")
	}
}

func TestTheBindCarriesDatagramsOnTheOuterStack(t *testing.T) {
	local := netip.MustParseAddr("10.0.0.2")
	_, stack, err := netstack.CreateNetTUN([]netip.Addr{local}, nil, 1420)
	if err != nil {
		t.Fatal(err)
	}
	bind := NewNetstackBind(stack, []netip.Addr{local})
	receives, port, err := bind.Open(0)
	if err != nil {
		t.Fatal(err)
	}
	defer bind.Close()
	if len(receives) != 1 || port == 0 {
		t.Fatalf("%d receivers on port %d", len(receives), port)
	}

	peer, err := stack.DialUDPAddrPort(netip.AddrPort{}, netip.AddrPortFrom(local, port))
	if err != nil {
		t.Fatal(err)
	}
	defer peer.Close()
	if _, err := peer.Write([]byte("handshake")); err != nil {
		t.Fatal(err)
	}

	packets := [][]byte{make([]byte, 64)}
	sizes := []int{0}
	endpoints := []conn.Endpoint{nil}
	if _, err := receives[0](packets, sizes, endpoints); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(packets[0][:sizes[0]], []byte("handshake")) {
		t.Fatalf("received %q", packets[0][:sizes[0]])
	}

	if err := bind.Send([][]byte{[]byte("answer")}, endpoints[0]); err != nil {
		t.Fatal(err)
	}
	reply := make([]byte, 64)
	if err := peer.SetReadDeadline(time.Now().Add(2 * time.Second)); err != nil {
		t.Fatal(err)
	}
	read, err := peer.Read(reply)
	if err != nil || string(reply[:read]) != "answer" {
		t.Fatalf("the answer came back as %q, %v", reply[:read], err)
	}
}
