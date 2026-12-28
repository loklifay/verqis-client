package socks5

import (
	"io"
	"net"
	"net/netip"
	"testing"
	"time"
)

// associating runs [Associate] over one end of a pipe whose far end is
// [caller], and answers the reply it wrote and whether the association ended.
func associating(t *testing.T, where Target) (reply []byte, served bool, ended chan struct{}) {
	t.Helper()
	near, far := net.Pipe()
	ended = make(chan struct{})
	servedOn := make(chan bool, 1)
	go func() {
		defer close(ended)
		Associate(controlFrom{Conn: near, peer: caller}, where, netip.MustParseAddr("127.0.0.1"),
			func(socket *net.UDPConn, sender *Sender) func() {
				servedOn <- socket != nil && sender != nil
				return func() {}
			})
		_ = near.Close()
	}()
	reply = make([]byte, 10)
	if _, err := io.ReadFull(far, reply); err != nil {
		t.Fatalf("no reply: %v", err)
	}
	select {
	case served = <-servedOn:
	case <-ended:
	}
	_ = far.Close()
	return reply, served, ended
}

func TestAnAssociationForAnotherHostIsRefused(t *testing.T) {
	reply, served, ended := associating(t, Target{Address: netip.MustParseAddr("192.168.1.99")})
	<-ended

	if reply[1] != ReplyNotAllowed {
		t.Errorf("reply code %d, want %d", reply[1], ReplyNotAllowed)
	}
	if served {
		t.Error("an association refused at the sender was served")
	}
}

func TestAnAssociationTellsWhereToSendAndEndsWithItsControl(t *testing.T) {
	reply, served, ended := associating(t, Target{})

	if reply[1] != ReplySucceeded {
		t.Fatalf("reply code %d, want %d", reply[1], ReplySucceeded)
	}
	if bound := netip.AddrFrom4([4]byte(reply[4:8])); bound != netip.MustParseAddr("127.0.0.1") || reply[8] == 0 && reply[9] == 0 {
		t.Errorf("told to send to %v:%d, want a port on the address asked for", bound, int(reply[8])<<8|int(reply[9]))
	}
	if !served {
		t.Error("the association was not handed to its side")
	}
	select {
	case <-ended:
	case <-time.After(5 * time.Second):
		t.Fatal("the association outlived its control connection")
	}
}

func TestOnlyTheSendersWellFormedDatagramsAreForwarded(t *testing.T) {
	socket, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	own, err := net.DialUDP("udp", nil, socket.LocalAddr().(*net.UDPAddr))
	if err != nil {
		t.Fatal(err)
	}
	defer own.Close()
	stranger, err := net.DialUDP("udp", nil, socket.LocalAddr().(*net.UDPAddr))
	if err != nil {
		t.Fatal(err)
	}
	defer stranger.Close()
	sender, err := SenderFor(controlFrom{peer: netip.MustParseAddrPort("127.0.0.1:0")}, Target{})
	if err != nil {
		t.Fatal(err)
	}

	forwarded := make(chan string, 4)
	done := make(chan struct{})
	go func() {
		defer close(done)
		ReadDatagrams(socket, sender, make([]byte, 2048), func(where Target, body []byte) {
			forwarded <- where.Name + " " + string(body)
		})
	}()
	destination := Target{Name: "example.com", Port: 53}
	_, _ = own.Write(EncodeDatagram(destination, []byte("first")))
	if got := <-forwarded; got != "example.com first" {
		t.Fatalf("forwarded %q", got)
	}
	_, _ = stranger.Write(EncodeDatagram(destination, []byte("stranger")))
	_, _ = own.Write([]byte{0, 0, 1})
	_, _ = own.Write(EncodeDatagram(destination, []byte("second")))
	if got := <-forwarded; got != "example.com second" {
		t.Errorf("forwarded %q, want the claimed sender's next datagram", got)
	}

	_ = socket.Close()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("reading outlived its socket")
	}
}
