package loopbind

import (
	"bytes"
	"net"
	"net/netip"
	"testing"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
)

func TestTheSocketsListenOnLoopbackAlone(t *testing.T) {
	bind := &Bind{}
	if _, _, err := bind.Open(0); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = bind.Close() })

	for _, socket := range []*net.UDPConn{bind.ipv4, bind.ipv6} {
		if socket == nil {
			continue
		}
		local, err := netip.ParseAddrPort(socket.LocalAddr().String())
		if err != nil || !local.Addr().IsLoopback() {
			t.Errorf("listening on %v", socket.LocalAddr())
		}
	}
}

func TestAnAnswerGoesBackToWhereTheDatagramCameFrom(t *testing.T) {
	near, far := New(), New()
	nearReceives, nearPort, err := near.Open(0)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = near.Close() })
	farReceives, farPort, err := far.Open(0)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = far.Close() })

	toFar, err := near.ParseEndpoint(netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), farPort).String())
	if err != nil {
		t.Fatal(err)
	}
	if err := near.Send([][]byte{[]byte("question")}, toFar); err != nil {
		t.Fatal(err)
	}
	question, fromNear := receive(t, farReceives[0])
	if string(question) != "question" || fromNear.DstToString() != netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), nearPort).String() {
		t.Fatalf("received %q from %s", question, fromNear.DstToString())
	}

	if err := far.Send([][]byte{[]byte("answer")}, fromNear); err != nil {
		t.Fatal(err)
	}
	if answer, _ := receive(t, nearReceives[0]); !bytes.Equal(answer, []byte("answer")) {
		t.Errorf("received %q", answer)
	}
}

func receive(t *testing.T, read conn.ReceiveFunc) ([]byte, conn.Endpoint) {
	t.Helper()
	packets := [][]byte{make([]byte, 1500)}
	sizes := make([]int, 1)
	endpoints := make([]conn.Endpoint, 1)
	if _, err := read(packets, sizes, endpoints); err != nil {
		t.Fatal(err)
	}
	return packets[0][:sizes[0]], endpoints[0]
}
