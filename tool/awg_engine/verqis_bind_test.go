// Copied into conn/ by tool/awg_engine_patch.dart.
package conn

import (
	"net"
	"net/netip"
	"testing"

	"golang.org/x/net/ipv4"
	"golang.org/x/net/ipv6"
)

func TestVerqisASplitPacketKeepsTheAddressItCameTo(t *testing.T) {
	messages := make([]ipv6.Message, 4)
	for i := range messages {
		messages[i] = ipv6.Message{Buffers: [][]byte{make([]byte, 8)}, OOB: make([]byte, 4)}
	}
	// Read into the tail, as with UDP GRO: one packet alone, then two in one buffer.
	messages[2].N, messages[2].NN = 4, copy(messages[2].OOB, "one")
	messages[3].N, messages[3].NN = 8, copy(messages[3].OOB, "two")
	segment := func(control []byte) (int, error) {
		if string(control) == "two" {
			return 4, nil
		}
		return 0, nil
	}

	count, err := splitCoalescedMessages(messages, 2, segment)
	if err != nil || count != 3 {
		t.Fatalf("split = %d, %v", count, err)
	}
	for i, want := range []string{"one", "two", "two"} {
		if got := string(messages[i].OOB[:messages[i].NN]); got != want {
			t.Errorf("packet %d has the control data %q, not %q", i, got, want)
		}
	}
}

func TestVerqisIPv6AddressIsWholeAfterAnIPv4Send(t *testing.T) {
	bind := NewStdNetBind().(*StdNetBind)
	pooled := &net.UDPAddr{IP: make([]byte, 16)}
	bind.udpAddrPool.New = func() any { return pooled }

	// On loopback alone: Windows asks the user about a test that listens on every interface.
	four, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer four.Close()
	six, err := net.ListenUDP("udp6", &net.UDPAddr{IP: net.IPv6loopback})
	if err != nil {
		t.Skip("no IPv6 loopback: ", err)
	}
	defer six.Close()
	bind.ipv4, bind.ipv4PC = four, ipv4.NewPacketConn(four)
	bind.ipv6, bind.ipv6PC = six, ipv6.NewPacketConn(six)

	for _, socket := range []*net.UDPConn{four, six} {
		to := socket.LocalAddr().(*net.UDPAddr).AddrPort()
		// Read off the address: Linux takes a truncated ::1 for loopback too.
		_ = bind.Send([][]byte{[]byte("x")}, &StdNetEndpoint{AddrPort: to})
		if sent, _ := netip.AddrFromSlice(pooled.IP); sent != to.Addr() {
			t.Fatalf("sent to %v, not to %v", sent, to.Addr())
		}
	}
}
