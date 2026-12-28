package wghop

import (
	"bytes"
	"encoding/binary"
	"io"
	"net"
	"net/netip"
	"sync"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"

	"verqis.local/netkit/socks5"
)

// echoEntry is a SOCKS5 port that takes one password and sends every
// datagram of an association back as if its target had answered.
func echoEntry(t testing.TB, user, password string) netip.AddrPort {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	go func() {
		control, err := listener.Accept()
		if err != nil {
			return
		}
		defer control.Close()
		greeting := make([]byte, 3)
		if _, err := io.ReadFull(control, greeting); err != nil {
			return
		}
		_, _ = control.Write([]byte{5, 2})
		head := make([]byte, 2)
		_, _ = io.ReadFull(control, head)
		name := make([]byte, head[1])
		_, _ = io.ReadFull(control, name)
		length := make([]byte, 1)
		_, _ = io.ReadFull(control, length)
		secret := make([]byte, length[0])
		_, _ = io.ReadFull(control, secret)
		if string(name) != user || string(secret) != password {
			_, _ = control.Write([]byte{1, 1})
			return
		}
		_, _ = control.Write([]byte{1, 0})
		request := make([]byte, 10)
		if _, err := io.ReadFull(control, request); err != nil {
			return
		}
		relay, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
		if err != nil {
			return
		}
		defer relay.Close()
		reply := []byte{5, 0, 0, 1, 127, 0, 0, 1, 0, 0}
		binary.BigEndian.PutUint16(reply[8:], uint16(relay.LocalAddr().(*net.UDPAddr).Port))
		_, _ = control.Write(reply)
		buffer := make([]byte, 2048)
		for {
			read, from, err := relay.ReadFromUDPAddrPort(buffer)
			if err != nil {
				return
			}
			target, body, err := socks5.ParseDatagram(buffer[:read])
			if err != nil {
				continue
			}
			_, _ = relay.WriteToUDPAddrPort(socks5.EncodeDatagram(target, body), from)
		}
	}()
	return netip.MustParseAddrPort(listener.Addr().String())
}

func TestTheSessionSendsThroughTheEntryAssociation(t *testing.T) {
	entry := echoEntry(t, "verqis", "secret")
	bind := NewSocksBind(entry, "verqis", "secret")
	receives, port, err := bind.Open(0)
	if err != nil {
		t.Fatal(err)
	}
	defer bind.Close()
	if len(receives) != 1 || port == 0 {
		t.Fatalf("%d receivers on port %d", len(receives), port)
	}

	server := &conn.StdNetEndpoint{AddrPort: netip.MustParseAddrPort("203.0.113.7:51820")}
	if err := bind.Send([][]byte{[]byte("handshake")}, server); err != nil {
		t.Fatal(err)
	}

	packets := [][]byte{make([]byte, 64)}
	sizes := []int{0}
	endpoints := []conn.Endpoint{nil}
	if _, err := receives[0](packets, sizes, endpoints); err != nil {
		t.Fatal(err)
	}
	if string(packets[0][:sizes[0]]) != "handshake" {
		t.Fatalf("received %q", packets[0][:sizes[0]])
	}
	if endpoints[0].DstToString() != "203.0.113.7:51820" {
		t.Fatalf("from %s", endpoints[0].DstToString())
	}
}

func TestAWrongPasswordOpensNothing(t *testing.T) {
	entry := echoEntry(t, "verqis", "secret")
	if _, _, err := NewSocksBind(entry, "verqis", "guess").Open(0); err == nil {
		t.Fatal("the entry took a wrong password")
	}
}

func BenchmarkSendThroughTheAssociation(b *testing.B) {
	sink, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		b.Fatal(err)
	}
	defer sink.Close()
	socket, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		b.Fatal(err)
	}
	defer socket.Close()
	bind := &SocksBind{socket: socket, relay: sink.LocalAddr().(*net.UDPAddr).AddrPort()}
	server := &conn.StdNetEndpoint{AddrPort: netip.MustParseAddrPort("203.0.113.7:51820")}
	packets := [][]byte{make([]byte, 1200)}

	b.ReportAllocs()
	b.RunParallel(func(pb *testing.PB) {
		for pb.Next() {
			if err := bind.Send(packets, server); err != nil {
				b.Error(err)
				return
			}
		}
	})
}

func TestPacketsSentFromManyGoroutinesArriveWhole(t *testing.T) {
	sink, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer sink.Close()
	socket, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer socket.Close()
	bind := &SocksBind{socket: socket, relay: sink.LocalAddr().(*net.UDPAddr).AddrPort()}
	server := &conn.StdNetEndpoint{AddrPort: netip.MustParseAddrPort("203.0.113.7:51820")}

	const senders, each = 8, 40
	var group sync.WaitGroup
	for sender := range senders {
		group.Add(1)
		go func() {
			defer group.Done()
			for range each {
				body := bytes.Repeat([]byte{byte(sender)}, 100+sender*50)
				if err := bind.Send([][]byte{body}, server); err != nil {
					t.Error(err)
					return
				}
			}
		}()
	}
	group.Wait()

	_ = sink.SetReadDeadline(time.Now().Add(2 * time.Second))
	buffer := make([]byte, 2048)
	for range senders * each {
		count, _, err := sink.ReadFromUDPAddrPort(buffer)
		if err != nil {
			break
		}
		target, body, err := socks5.ParseDatagram(buffer[:count])
		if err != nil || target.Address != netip.MustParseAddr("203.0.113.7") || target.Port != 51820 {
			t.Fatalf("a datagram arrived as %v, %v, %v", target, body[:min(len(body), 4)], err)
		}
		if len(body) != 100+int(body[0])*50 || !bytes.Equal(body, bytes.Repeat(body[:1], len(body))) {
			t.Fatalf("a body of %d bytes arrived mixed", len(body))
		}
	}
}
