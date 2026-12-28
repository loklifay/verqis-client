package wghop

import (
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"io"
	"net/netip"
	"strings"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun/netstack"

	"verqis.local/netkit/loopbind"
)

func silent() *device.Logger { return device.NewLogger(device.LogLevelSilent, "") }

func keys(t *testing.T) (private, public string) {
	t.Helper()
	key, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	return hex.EncodeToString(key.Bytes()), hex.EncodeToString(key.PublicKey().Bytes())
}

func listenPort(t *testing.T, engine *device.Device) int {
	t.Helper()
	configuration, err := engine.IpcGet()
	if err != nil {
		t.Fatal(err)
	}
	for line := range strings.SplitSeq(configuration, "\n") {
		var port int
		if _, err := fmt.Sscanf(line, "listen_port=%d", &port); err == nil {
			return port
		}
	}
	t.Fatal("the server listens nowhere")
	return 0
}

// site is an address beyond the servers, which every one of them reaches.
var site = netip.MustParseAddr("198.51.100.80")

// far is a server of the stand as its own side sees it.
type far struct {
	stack   *netstack.Net
	address netip.Addr
}

// servers are [count] engines, each listening on the tunnel address of the one
// before it, and the hops a client goes through them by. Each takes a client
// only under the address it gave.
func servers(t *testing.T, count int) (hops []Hop, sides []far) {
	t.Helper()
	bind := loopbind.New()
	endpoint := netip.MustParseAddr("127.0.0.1")
	mtu := 1420
	for index := range count {
		serverPrivate, serverPublic := keys(t)
		clientPrivate, clientPublic := keys(t)
		server := netip.AddrFrom4([4]byte{10, 9, byte(index), 1})
		client := netip.AddrFrom4([4]byte{10, 9, byte(index), 2})

		descriptor, stack, err := netstack.CreateNetTUN([]netip.Addr{server, site}, nil, mtu)
		if err != nil {
			t.Fatal(err)
		}
		engine := device.NewDevice(descriptor, bind, silent())
		if err := engine.IpcSet(fmt.Sprintf(
			"private_key=%s\nlisten_port=0\npublic_key=%s\nallowed_ip=%s/32\n", serverPrivate, clientPublic, client,
		)); err != nil {
			t.Fatal(err)
		}
		if err := engine.Up(); err != nil {
			t.Fatal(err)
		}
		t.Cleanup(engine.Close)

		hops = append(hops, Hop{
			Configuration: fmt.Sprintf(
				"private_key=%s\npublic_key=%s\nallowed_ip=0.0.0.0/0\nendpoint=%s\n",
				clientPrivate, serverPublic, netip.AddrPortFrom(endpoint, uint16(listenPort(t, engine))),
			),
			Addresses: []netip.Addr{client},
			MTU:       mtu,
		})
		sides = append(sides, far{stack: stack, address: server})
		endpoint = server
		bind = NewNetstackBind(stack, []netip.Addr{server})
		mtu -= 80
	}
	return hops, sides
}

// serve answers every connection to [at] with [name] and then its own words.
func (f far) serve(t *testing.T, at netip.AddrPort, name string) {
	t.Helper()
	listener, err := f.stack.ListenTCPAddrPort(at)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	go func() {
		for {
			connection, err := listener.Accept()
			if err != nil {
				return
			}
			go func() {
				defer connection.Close()
				_, _ = io.WriteString(connection, name)
				_, _ = io.Copy(connection, connection)
			}()
		}
	}()
}

// echo sends [size] bytes to [at] and answers who returned them.
func echo(t *testing.T, through *netstack.Net, at netip.AddrPort, size int) string {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	connection, err := through.DialContextTCPAddrPort(ctx, at)
	if err != nil {
		t.Fatalf("%v was not reached: %v", at, err)
	}
	defer connection.Close()
	_ = connection.SetDeadline(time.Now().Add(10 * time.Second))
	name := make([]byte, 1)
	if _, err := io.ReadFull(connection, name); err != nil {
		t.Fatalf("nobody answered at %v: %v", at, err)
	}
	sent := strings.Repeat("x", size)
	go func() { _, _ = io.WriteString(connection, sent) }()
	received := make([]byte, size)
	if _, err := io.ReadFull(connection, received); err != nil || string(received) != sent {
		t.Fatalf("the echo of %v came back changed: %v", at, err)
	}
	return string(name)
}

func TestAChainReachesTheLastServerThroughEveryOther(t *testing.T) {
	for count := 1; count <= 4; count++ {
		t.Run(fmt.Sprintf("%d servers", count), func(t *testing.T) {
			hops, sides := servers(t, count)
			last := sides[count-1]
			at := netip.AddrPortFrom(last.address, 7)
			last.serve(t, at, "L")

			stack, err := StartStack(hops, loopbind.New(), silent())
			if err != nil {
				t.Fatal(err)
			}
			defer stack.Close()
			if devices := len(stack.Devices()); devices != count {
				t.Fatalf("%d devices", devices)
			}
			// More than one packet of the innermost size.
			if name := echo(t, stack.Last().stack, at, 32768); name != "L" {
				t.Fatalf("%s answered", name)
			}
		})
	}
}

func TestAHopThatDoesNotRiseTakesTheOthersDown(t *testing.T) {
	hops, _ := servers(t, 2)
	hops[1].Configuration = "private_key=none\n"
	if _, err := StartStack(hops, loopbind.New(), silent()); err == nil {
		t.Fatal("a chain with a broken server was raised")
	}
	if _, err := StartStack(nil, loopbind.New(), silent()); err == nil {
		t.Fatal("a chain of no servers was raised")
	}
}
