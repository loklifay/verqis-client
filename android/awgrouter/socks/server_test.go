package socks

import (
	"context"
	"io"
	"net"
	"net/netip"
	"sync"
	"testing"
	"time"

	"verqis.local/netkit/proxyport"
	"verqis.local/netkit/proxyport/porttest"
	"verqis.local/netkit/socks5"
)

// recordingRoute sends every flow to one address and remembers what it was
// asked for, so a test reads the decision without a second network.
type recordingRoute struct {
	to      netip.AddrPort
	refuse  bool
	resolve netip.Addr

	mutex sync.Mutex
	asked []Target
}

func (r *recordingRoute) Resolve(context.Context, string, Target) (Answer, error) {
	if r.resolve.IsValid() {
		return Answer{Addresses: []netip.Addr{r.resolve}}, nil
	}
	return Answer{Addresses: []netip.Addr{r.to.Addr()}}, nil
}

func (r *recordingRoute) Open(
	ctx context.Context,
	network string,
	where Target,
	_ Answer,
) (net.Conn, error) {
	r.mutex.Lock()
	r.asked = append(r.asked, where)
	r.mutex.Unlock()
	if r.refuse {
		return nil, proxyport.ErrRefused
	}
	return (&net.Dialer{}).DialContext(ctx, network, r.to.String())
}

func (r *recordingRoute) targets() []Target {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	return append([]Target(nil), r.asked...)
}

func serverOn(t *testing.T, route Route) *Server {
	t.Helper()
	server := &Server{
		Port: proxyport.Port{
			Listen:   netip.MustParseAddrPort("127.0.0.1:0"),
			User:     "user",
			Password: "secret",
		},
		Route: route,
	}
	if err := server.Start(); err != nil {
		t.Fatalf("the port would not open: %v", err)
	}
	t.Cleanup(server.Close)
	return server
}

func TestAnAssociationCarriesTheAnswersBack(t *testing.T) {
	far := porttest.UDPEchoServer(t)
	server := serverOn(t, &recordingRoute{to: far})

	_, code, bound := porttest.Associate(t, server.Address(), "user", "secret", Target{Address: netip.IPv4Unspecified()})
	if code != socks5.ReplySucceeded {
		t.Fatalf("the association was answered with %d", code)
	}
	caller, err := net.DialUDP("udp", nil, net.UDPAddrFromAddrPort(bound))
	if err != nil {
		t.Fatalf("the association port did not answer: %v", err)
	}
	defer caller.Close()
	if err = caller.SetDeadline(time.Now().Add(5 * time.Second)); err != nil {
		t.Fatalf("no deadline: %v", err)
	}

	for _, body := range []string{"first", "a longer second answer", "3rd"} {
		datagram := socks5.EncodeDatagram(Target{Address: far.Addr(), Port: far.Port()}, []byte(body))
		if _, err = caller.Write(datagram); err != nil {
			t.Fatalf("the datagram was not sent: %v", err)
		}
		answer := make([]byte, maxDatagram)
		count, err := caller.Read(answer)
		if err != nil {
			t.Fatalf("no answer to %q: %v", body, err)
		}
		where, payload, err := socks5.ParseDatagram(answer[:count])
		if err != nil {
			t.Fatalf("the answer to %q is malformed: %v", body, err)
		}
		if where.Address != far.Addr() || where.Port != far.Port() {
			t.Errorf("the answer to %q came from %v", body, where)
		}
		if string(payload) != body {
			t.Errorf("%q came back as %q", body, payload)
		}
	}
	if volume := server.Volume(); volume.Sent == 0 || volume.Received == 0 {
		t.Errorf("volume = %d out, %d in, want the datagrams counted", volume.Sent, volume.Received)
	}
}

func TestANamedFlowReachesTheRouteAsAName(t *testing.T) {
	route := &recordingRoute{to: porttest.EchoServer(t)}
	server := serverOn(t, route)

	connection, code := porttest.Speak(t, server.Address(), "user", "secret", Target{Name: "example.com", Port: 443})
	if code != socks5.ReplySucceeded {
		t.Fatalf("the flow was answered %d, want success", code)
	}
	asked := route.targets()
	if len(asked) != 1 || asked[0].Name != "example.com" || asked[0].Port != 443 {
		t.Fatalf("the route was asked for %v, want example.com:443", asked)
	}
	if _, err := connection.Write([]byte("hello")); err != nil {
		t.Fatalf("nothing was sent: %v", err)
	}
	if _, err := io.ReadFull(connection, make([]byte, 5)); err != nil {
		t.Fatalf("nothing came back: %v", err)
	}
}

func TestANameThatDidNotResolveIsNotOpened(t *testing.T) {
	route := &failingRoute{}
	server := serverOn(t, route)

	if _, code := porttest.Speak(t, server.Address(), "user", "secret", Target{Name: "example.com", Port: 443}); code != socks5.ReplyHostUnreachable {
		t.Errorf("the flow was answered %d, want host unreachable", code)
	}
	if asked, opened := route.asked.Load(), route.opened.Load(); asked != 1 || opened != 0 {
		t.Errorf("resolved %d and opened %d times, want once and never", asked, opened)
	}
}

func TestARefusedFlowIsAnsweredWithARefusal(t *testing.T) {
	server := serverOn(t, &recordingRoute{to: porttest.EchoServer(t), refuse: true})

	if _, code := porttest.Speak(t, server.Address(), "user", "secret", Target{Name: "ads.example.com", Port: 443}); code != socks5.ReplyNotAllowed {
		t.Errorf("the refused flow was answered %d, want a refusal", code)
	}
}

// hangingRoute answers nothing until the flow's context ends, like a blackholed destination.
type hangingRoute struct {
	asked chan struct{}
}

func (r *hangingRoute) Resolve(ctx context.Context, _ string, _ Target) (Answer, error) {
	r.asked <- struct{}{}
	<-ctx.Done()
	return Answer{}, ctx.Err()
}

func (r *hangingRoute) Open(ctx context.Context, _ string, _ Target, _ Answer) (net.Conn, error) {
	r.asked <- struct{}{}
	<-ctx.Done()
	return nil, ctx.Err()
}

func TestClosingThePortEndsALookupInFlight(t *testing.T) {
	route := &hangingRoute{asked: make(chan struct{}, 1)}
	server := serverOn(t, route)
	connection, code := porttest.Knock(t, server.Address(), "user", "secret")
	if code != socks5.ReplySucceeded {
		t.Fatalf("the credentials were refused: %d", code)
	}
	if _, err := connection.Write(porttest.Request(socks5.CommandConnect, Target{Name: "example.com", Port: 80})); err != nil {
		t.Fatalf("the request was not sent: %v", err)
	}
	<-route.asked

	porttest.ClosesPromptly(t, server.Close)
}
