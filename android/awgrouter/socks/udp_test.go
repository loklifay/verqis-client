package socks

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"verqis.local/netkit/proxyport/porttest"
	"verqis.local/netkit/socks5"
)

func TestAnAssociationBelongsToItsControlPeer(t *testing.T) {
	for _, tc := range []struct {
		name, intruderIP        string
		malformed, declaredPort bool
	}{
		{"another IP", "127.0.0.2", false, false},
		{"malformed first packet", "127.0.0.1", true, false},
		{"another port", "127.0.0.1", false, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			far := porttest.UDPEchoServer(t)
			server := serverOn(t, &recordingRoute{to: far})
			legitimate := associationCaller(t, "127.0.0.1")
			intruder := associationCaller(t, tc.intruderIP)
			request := Target{Address: netip.IPv4Unspecified()}
			if tc.declaredPort {
				request.Port = legitimate.LocalAddr().(*net.UDPAddr).AddrPort().Port()
			}
			_, code, bound := porttest.Associate(t, server.Address(), "user", "secret", request)
			if code != socks5.ReplySucceeded {
				t.Fatalf("association refused: %d", code)
			}
			packet := socks5.EncodeDatagram(Target{Address: far.Addr(), Port: far.Port()}, []byte("private flow"))
			first := packet
			if tc.malformed {
				first = []byte{0}
			}
			if _, err := intruder.WriteToUDPAddrPort(first, bound); err != nil {
				t.Fatal(err)
			}
			if _, err := legitimate.WriteToUDPAddrPort(packet, bound); err != nil {
				t.Fatal(err)
			}
			buffer := make([]byte, maxDatagram)
			count, _, err := legitimate.ReadFromUDPAddrPort(buffer)
			if err != nil {
				t.Fatalf("the first foreign packet took the association: %v", err)
			}
			_, payload, err := socks5.ParseDatagram(buffer[:count])
			if err != nil || string(payload) != "private flow" {
				t.Fatalf("unexpected reply: %q, %v", payload, err)
			}
		})
	}
}

func TestAnAssociationCannotNameAnotherControlPeer(t *testing.T) {
	server := serverOn(t, &recordingRoute{})
	_, code, _ := porttest.Associate(t, server.Address(), "user", "secret",
		Target{Address: netip.MustParseAddr("127.0.0.2"), Port: 1234})
	if code != socks5.ReplyNotAllowed {
		t.Fatalf("another peer was accepted: %d", code)
	}
}

func associationCaller(t *testing.T, ip string) *net.UDPConn {
	t.Helper()
	connection, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.ParseIP(ip)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { connection.Close() })
	if err := connection.SetDeadline(time.Now().Add(2 * time.Second)); err != nil {
		t.Fatal(err)
	}
	return connection
}

// stalledRoute resolves no name until the association asking ends, and opens
// every address to [to].
type stalledRoute struct {
	recordingRoute
	asked, gaveUp chan struct{}
}

func (r *stalledRoute) Resolve(ctx context.Context, _ string, _ Target) (Answer, error) {
	r.asked <- struct{}{}
	<-ctx.Done()
	r.gaveUp <- struct{}{}
	return Answer{}, ctx.Err()
}

func TestANameStillResolvingHoldsUpNoOtherDatagramOfItsAssociation(t *testing.T) {
	far := porttest.UDPEchoServer(t)
	route := &stalledRoute{recordingRoute: recordingRoute{to: far}, asked: make(chan struct{}, 1), gaveUp: make(chan struct{}, 1)}
	server := serverOn(t, route)
	caller := associationCaller(t, "127.0.0.1")
	control, code, bound := porttest.Associate(t, server.Address(), "user", "secret", Target{Address: netip.IPv4Unspecified()})
	if code != socks5.ReplySucceeded {
		t.Fatalf("association refused: %d", code)
	}

	named := Target{Name: "tracker.example", Port: far.Port()}
	if _, err := caller.WriteToUDPAddrPort(socks5.EncodeDatagram(named, []byte("announce")), bound); err != nil {
		t.Fatal(err)
	}
	select {
	case <-route.asked:
	case <-time.After(2 * time.Second):
		t.Fatal("the name was never looked up")
	}
	peer := Target{Address: far.Addr(), Port: far.Port()}
	if _, err := caller.WriteToUDPAddrPort(socks5.EncodeDatagram(peer, []byte("peer")), bound); err != nil {
		t.Fatal(err)
	}
	buffer := make([]byte, maxDatagram)
	count, _, err := caller.ReadFromUDPAddrPort(buffer)
	if err != nil {
		t.Fatalf("the datagram to a known address waited on the lookup: %v", err)
	}
	if _, body, err := socks5.ParseDatagram(buffer[:count]); err != nil || string(body) != "peer" {
		t.Errorf("heard %q (%v)", body, err)
	}

	_ = control.Close()
	select {
	case <-route.gaveUp:
	case <-time.After(2 * time.Second):
		t.Fatal("the lookup outlived the association that asked for it")
	}
}

// failingRoute resolves nothing and counts how often it was asked to resolve and to open.
type failingRoute struct{ asked, opened atomic.Int64 }

func (r *failingRoute) Resolve(context.Context, string, Target) (Answer, error) {
	r.asked.Add(1)
	return Answer{}, errors.New("no such host")
}

func (r *failingRoute) Open(context.Context, string, Target, Answer) (net.Conn, error) {
	r.opened.Add(1)
	return nil, errors.New("refused")
}

func TestANameThatDidNotResolveIsNotAskedForEveryDatagram(t *testing.T) {
	route := &failingRoute{}
	association := newAssociation(context.Background(), &Server{Route: route}, nil, nil)
	named := Target{Name: "nowhere.example", Port: 53}

	for range 5 {
		if _, err := association.answerFor(named); err == nil {
			t.Fatal("a name nothing answered for was resolved")
		}
	}
	if asked := route.asked.Load(); asked != 1 {
		t.Errorf("the name was asked %d times, want once", asked)
	}
}

type pipedRoute struct {
	recordingRoute
	opened chan net.Conn
}

func (r *pipedRoute) Open(context.Context, string, Target, Answer) (net.Conn, error) {
	near, far := net.Pipe()
	r.opened <- far
	return near, nil
}

type controlFrom struct {
	net.Conn
	peer net.IP
}

func (c controlFrom) RemoteAddr() net.Addr { return &net.TCPAddr{IP: c.peer} }

func TestASocketWrittenToWaitsForALateAnswerAndGoesOnceBothSidesAreQuiet(t *testing.T) {
	caller, client := associationCaller(t, "127.0.0.1"), associationCaller(t, "127.0.0.1")
	sender, err := socks5.SenderFor(controlFrom{peer: net.IPv4(127, 0, 0, 1)}, Target{})
	if err != nil || !sender.Claim(client.LocalAddr().(*net.UDPAddr).AddrPort()) {
		t.Fatalf("the client was not taken for the sender: %v", err)
	}
	opened := make(chan net.Conn, 1)
	synctest.Test(t, func(t *testing.T) {
		server := &Server{Route: &pipedRoute{opened: opened}}
		association := newAssociation(t.Context(), server, caller, sender)
		defer association.close()
		where := destinationAt(1)
		socket := association.socketFor(where, written(where))
		far := <-opened
		defer far.Close()
		heard := make([]byte, 16)

		for range 8 {
			time.Sleep(10 * time.Second)
			go association.send(socket, where, []byte("up"))
			if _, err := far.Read(heard); err != nil {
				t.Fatalf("a socket in use was closed: %v", err)
			}
		}
		if _, err := far.Write([]byte("late")); err != nil {
			t.Fatalf("the late answer found no socket: %v", err)
		}
		synctest.Wait()
		if association.socketFor(where, written(where)) != socket {
			t.Error("the destination got another socket")
		}

		time.Sleep(3 * datagramIdle)
		synctest.Wait()
		if open := openDestinations(association); len(open) != 0 || len(server.destinations.open) != 0 {
			t.Errorf("a quiet socket kept its place: %v", open)
		}
	})

	buffer := make([]byte, maxDatagram)
	count, _, err := client.ReadFromUDPAddrPort(buffer)
	if err != nil {
		t.Fatalf("the late answer did not reach the client: %v", err)
	}
	if _, body, err := socks5.ParseDatagram(buffer[:count]); err != nil || string(body) != "late" {
		t.Errorf("heard %q (%v)", body, err)
	}
}

func TestTwoNamesOnOneAddressGetASocketEach(t *testing.T) {
	silent, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer silent.Close()
	destination := silent.LocalAddr().(*net.UDPAddr).AddrPort()
	route := &recordingRoute{to: destination}
	association := newAssociation(context.Background(), serverOn(t, route), nil, nil)
	defer association.close()

	answer := Answer{Addresses: []netip.Addr{destination.Addr()}}
	first := association.socketFor(Target{Name: "a.example", Port: destination.Port()}, answer)
	second := association.socketFor(Target{Name: "b.example", Port: destination.Port()}, answer)

	if first == nil || second == nil || first == second {
		t.Fatalf("the two names share a socket: %p, %p", first, second)
	}
	if asked := route.targets(); len(asked) != 2 || asked[0].Name == asked[1].Name {
		t.Errorf("the route was asked for %+v", asked)
	}
}

func TestANewDestinationTakesThePlaceOfTheQuietest(t *testing.T) {
	server := budgetedServer(t, 2, time.Nanosecond)
	association := associationOn(t, server)
	first, second, third := destinationAt(1), destinationAt(2), destinationAt(3)

	association.socketFor(first, written(first))
	association.socketFor(second, written(second))
	time.Sleep(2 * time.Millisecond)
	association.send(association.socketFor(first, written(first)), first, []byte("still talking"))

	if association.socketFor(third, written(third)) == nil {
		t.Fatal("the new destination found no place")
	}
	if open := openDestinations(association); len(open) != 2 || !open[addressPort(first)] || !open[addressPort(third)] {
		t.Errorf("open after making room: %v", open)
	}
}

func TestADestinationInUseKeepsItsPlace(t *testing.T) {
	server := budgetedServer(t, 1, time.Hour)
	talking := associationOn(t, server)
	newcomer := associationOn(t, server)
	first, second := destinationAt(1), destinationAt(2)

	talking.socketFor(first, written(first))

	if newcomer.socketFor(second, written(second)) != nil {
		t.Fatal("a destination in use was closed to make room")
	}
	if open := openDestinations(talking); !open[addressPort(first)] {
		t.Errorf("open after the refusal: %v", open)
	}
}

func TestAClosedAssociationGivesItsPlacesBack(t *testing.T) {
	server := budgetedServer(t, 2, time.Hour)
	closing := associationOn(t, server)
	closing.socketFor(destinationAt(1), written(destinationAt(1)))
	closing.socketFor(destinationAt(2), written(destinationAt(2)))

	closing.close()

	next := associationOn(t, server)
	for _, where := range []Target{destinationAt(3), destinationAt(4)} {
		if next.socketFor(where, written(where)) == nil {
			t.Fatalf("%v found no place after the association closed", where.Port)
		}
	}
}

// budgetedServer dials every destination to one place that never answers.
func budgetedServer(t *testing.T, limit int, quiet time.Duration) *Server {
	t.Helper()
	silent, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { silent.Close() })
	server := serverOn(t, &recordingRoute{to: silent.LocalAddr().(*net.UDPAddr).AddrPort()})
	server.destinations.limit = limit
	server.destinations.quiet = quiet
	return server
}

func associationOn(t *testing.T, server *Server) *association {
	t.Helper()
	association := newAssociation(context.Background(), server, nil, nil)
	t.Cleanup(association.close)
	return association
}

func destinationAt(port uint16) Target {
	return Target{Address: netip.MustParseAddr("192.0.2.1"), Port: port}
}

func addressPort(where Target) netip.AddrPort {
	return netip.AddrPortFrom(where.Address, where.Port)
}

func openDestinations(association *association) map[netip.AddrPort]bool {
	association.mutex.Lock()
	defer association.mutex.Unlock()
	open := map[netip.AddrPort]bool{}
	for key := range association.far {
		open[key.destination] = true
	}
	return open
}
