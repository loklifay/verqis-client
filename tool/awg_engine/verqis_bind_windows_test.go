// Copied into conn/ by tool/awg_engine_patch.dart.
package conn

import (
	"bytes"
	"fmt"
	"net"
	"testing"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn/winrio"
)

func TestVerqisPortUnreachableKeepsTheSocketReceiving(t *testing.T) {
	t.Run("as opened", func(t *testing.T) {
		receiveAfterUnreachable(t, false)
	})
	t.Run("reporting", func(t *testing.T) {
		receiveAfterUnreachable(t, true)
	})
}

func receiveAfterUnreachable(t *testing.T, reporting bool) {
	if !winrio.Initialize() {
		t.Skip("registered I/O is not available")
	}
	bind := new(WinRingBind)
	receive, port := openOnLoopback(t, bind)
	if reporting {
		socket, err := bind.PeekLookAtSocketFd4()
		if err != nil {
			t.Fatal(err)
		}
		reports, returned := uint32(1), uint32(0)
		err = windows.WSAIoctl(windows.Handle(socket), windows.SIO_UDP_CONNRESET, (*byte)(unsafe.Pointer(&reports)), uint32(unsafe.Sizeof(reports)), nil, 0, &returned, nil, 0)
		if err != nil {
			t.Fatal(err)
		}
	}

	closed, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	unreachable := closed.LocalAddr().(*net.UDPAddr).Port
	closed.Close()
	endpoint, err := bind.ParseEndpoint(fmt.Sprintf("127.0.0.1:%d", unreachable))
	if err != nil {
		t.Fatal(err)
	}
	if err := bind.Send([][]byte{[]byte("unheard")}, endpoint); err != nil {
		t.Fatal(err)
	}
	// The ICMP report has to be queued ahead of the datagram that follows.
	time.Sleep(200 * time.Millisecond)

	sender, err := net.DialUDP("udp4", nil, &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: port})
	if err != nil {
		t.Fatal(err)
	}
	defer sender.Close()
	if _, err := sender.Write([]byte("heard")); err != nil {
		t.Fatal(err)
	}

	bufs := [][]byte{make([]byte, 1500)}
	sizes := make([]int, 1)
	endpoints := make([]Endpoint, 1)
	received := make(chan error, 1)
	go func() {
		_, err := receive(bufs, sizes, endpoints)
		received <- err
	}()
	select {
	case err := <-received:
		if err != nil {
			t.Fatalf("the receive routine would stop on %v", err)
		}
		if !bytes.Equal(bufs[0][:sizes[0]], []byte("heard")) {
			t.Fatalf("received %q", bufs[0][:sizes[0]])
		}
	case <-time.After(3 * time.Second):
		t.Fatal("the datagram never arrived")
	}
}

// openOnLoopback avoids the firewall prompt for a binary that listens on every interface.
func openOnLoopback(t *testing.T, bind *WinRingBind) (ReceiveFunc, int) {
	t.Helper()
	bind.mu.Lock()
	defer bind.mu.Unlock()
	bound, err := bind.v4.Open(windows.AF_INET, &windows.SockaddrInet4{Addr: [4]byte{127, 0, 0, 1}})
	for range packetsPerRing {
		if err != nil {
			break
		}
		err = bind.v4.InsertReceiveRequest()
	}
	address, ok := bound.(*windows.SockaddrInet4)
	if err != nil || !ok {
		bind.closeAndZero()
		t.Fatalf("bound to %v: %v", bound, err)
	}
	bind.isOpen.Store(1)
	t.Cleanup(func() { bind.Close() })
	return bind.receiveIPv4, address.Port
}
