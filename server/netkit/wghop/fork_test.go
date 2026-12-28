package wghop

import (
	"fmt"
	"net/netip"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun/netstack"

	"verqis.local/netkit/loopbind"
)

// session raises the last of [hops] as a session's own engine on a forked
// interface, the rest as its chain.
func session(t *testing.T, hops []Hop) (*netstack.Net, *Fork) {
	t.Helper()
	before, own := hops[:len(hops)-1], hops[len(hops)-1]
	chain, err := StartStack(before, loopbind.New(), silent())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(chain.Close)

	descriptor, stack, err := netstack.CreateNetTUN(own.Addresses, nil, own.MTU)
	if err != nil {
		t.Fatal(err)
	}
	fork := NewFork(descriptor)
	fork.Follow(chain.Servers())
	engine := device.NewDevice(fork, chain.Last().Bind(), silent())
	if err := engine.IpcSet(own.Configuration); err != nil {
		t.Fatal(err)
	}
	if err := engine.Up(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(engine.Close)
	return stack, fork
}

func stayOf(prefixes ...string) Stay {
	var parsed []netip.Prefix
	for _, prefix := range prefixes {
		parsed = append(parsed, netip.MustParsePrefix(prefix))
	}
	return StayOf(parsed)
}

func TestWhatStaysLeavesFromItsOwnServer(t *testing.T) {
	at := netip.AddrPortFrom(site, 80)
	for keeping := range 3 {
		t.Run(fmt.Sprintf("kept by server %d of 3", keeping+1), func(t *testing.T) {
			hops, sides := servers(t, 3)
			for index, side := range sides {
				side.serve(t, at, fmt.Sprint(index+1))
				side.serve(t, netip.AddrPortFrom(side.address, 7), "o")
			}
			want := "3"
			if keeping < 2 {
				hops[keeping].Stay = stayOf("198.51.100.0/24")
				want = fmt.Sprint(keeping + 1)
			}
			stack, fork := session(t, hops)

			if name := echo(t, stack, at, 200_000); name != want {
				t.Errorf("the site was reached from server %s, want %s", name, want)
			}
			if name := echo(t, stack, netip.AddrPortFrom(sides[2].address, 7), 50_000); name != "o" {
				t.Errorf("the rest went to %q", name)
			}
			if diverted := fork.Diverted() > 0; diverted != (keeping < 2) {
				t.Errorf("diverted %d bytes", fork.Diverted())
			}
		})
	}
}

// returnDatagrams sends back every datagram that comes to [at].
func (f far) returnDatagrams(t *testing.T, at netip.AddrPort) {
	t.Helper()
	listener, err := f.stack.ListenUDPAddrPort(at)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	go func() {
		buffer := make([]byte, 1500)
		for {
			read, from, err := listener.ReadFrom(buffer)
			if err != nil {
				return
			}
			_, _ = listener.WriteTo(buffer[:read], from)
		}
	}()
}

func TestTheDoorOfAServerTakesConnectionsAndDatagrams(t *testing.T) {
	hops, sides := servers(t, 2)
	sides[0].returnDatagrams(t, netip.AddrPortFrom(site, 53))
	stack, err := StartStack(hops, loopbind.New(), silent())
	if err != nil {
		t.Fatal(err)
	}
	defer stack.Close()
	door, err := stack.Servers()[0].OpenPort(0, "verqis", "s3cret", nil)
	if err != nil {
		t.Fatal(err)
	}
	defer door.Close()

	bind := NewSocksBind(door.Address(), "verqis", "s3cret")
	receives, _, err := bind.Open(0)
	if err != nil {
		t.Fatal(err)
	}
	defer bind.Close()
	endpoint, _ := bind.ParseEndpoint(netip.AddrPortFrom(site, 53).String())
	if err := bind.Send([][]byte{[]byte("name?")}, endpoint); err != nil {
		t.Fatal(err)
	}
	packets, sizes, endpoints := [][]byte{make([]byte, 64)}, []int{0}, []conn.Endpoint{nil}
	if _, err := receives[0](packets, sizes, endpoints); err != nil || string(packets[0][:sizes[0]]) != "name?" {
		t.Fatalf("the datagram came back as %q, %v", packets[0][:sizes[0]], err)
	}
	if from := endpoints[0].DstToString(); from != netip.AddrPortFrom(site, 53).String() {
		t.Errorf("it came from %s", from)
	}
}

func TestDatagramsAndEchoesOfWhatStaysComeBack(t *testing.T) {
	hops, sides := servers(t, 2)
	hops[0].Stay = stayOf("198.51.100.0/24")
	stack, _ := session(t, hops)

	sides[0].returnDatagrams(t, netip.AddrPortFrom(site, 53))
	asking, err := stack.DialUDPAddrPort(netip.AddrPort{}, netip.AddrPortFrom(site, 53))
	if err != nil {
		t.Fatal(err)
	}
	defer asking.Close()
	_ = asking.SetDeadline(time.Now().Add(5 * time.Second))
	if _, err := asking.Write([]byte("name?")); err != nil {
		t.Fatal(err)
	}
	answer := make([]byte, 16)
	if read, err := asking.Read(answer); err != nil || string(answer[:read]) != "name?" {
		t.Fatalf("the datagram came back as %q, %v", answer[:read], err)
	}

	ping, err := stack.DialPingAddr(netip.Addr{}, site)
	if err != nil {
		t.Fatal(err)
	}
	defer ping.Close()
	_ = ping.SetDeadline(time.Now().Add(5 * time.Second))
	request := []byte{8, 0, 0, 0, 0, 0, 0, 1, 'p', 'i', 'n', 'g'}
	if _, err := ping.Write(request); err != nil {
		t.Fatal(err)
	}
	if read, err := ping.Read(answer); err != nil || string(answer[8:read]) != "ping" {
		t.Fatalf("the echo came back as %q, %v", answer[:read], err)
	}
}

func TestAChainLeftBehindKeepsNothing(t *testing.T) {
	hops, sides := servers(t, 2)
	hops[0].Stay = stayOf("198.51.100.0/24")
	for index, side := range sides {
		side.serve(t, netip.AddrPortFrom(site, 80), fmt.Sprint(index+1))
	}
	stack, fork := session(t, hops)

	fork.Follow(nil)
	if name := echo(t, stack, netip.AddrPortFrom(site, 80), 100); name != "2" {
		t.Errorf("the site was reached from server %s", name)
	}
}
