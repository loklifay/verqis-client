package awgrouter

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"testing"
	"time"

	"verqis-awg-router/classify"
	"verqis-awg-router/direct"
	"verqis-awg-router/socks"
	"verqis.local/netkit/proxyport"
	"verqis.local/netkit/proxyport/porttest"
	"verqis.local/netkit/socks5"
)

// guestRoute hands over the context a guest's flow is opened with.
type guestRoute struct{ flows chan context.Context }

func (g guestRoute) Resolve(context.Context, string, socks.Target) (socks.Answer, error) {
	return socks.Answer{}, errors.New("no name is asked of here")
}

func (g guestRoute) Open(ctx context.Context, _ string, _ socks.Target, _ socks.Answer) (net.Conn, error) {
	g.flows <- ctx
	<-ctx.Done()
	return nil, ctx.Err()
}

func guestFlow(t *testing.T, local bool) context.Context {
	t.Helper()
	flows := make(chan context.Context, 1)
	server := &socks.Server{
		Port:  proxyport.Port{Listen: netip.MustParseAddrPort("127.0.0.1:0"), User: "user", Password: "secret"},
		Route: guestRoute{flows},
	}
	if err := server.Start(); err != nil {
		t.Fatalf("the port would not open: %v", err)
	}
	t.Cleanup(server.Close)
	if err := server.Admit(proxyport.Guest{ID: "1", User: "anna", Password: "guest", Local: local}); err != nil {
		t.Fatalf("the guest was not let in: %v", err)
	}
	connection, _ := porttest.Knock(t, server.Address(), "anna", "guest")
	if _, err := connection.Write(porttest.Request(socks5.CommandConnect, socks5.Target{Address: netip.MustParseAddr("203.0.113.7"), Port: 80})); err != nil {
		t.Fatalf("the request was not sent: %v", err)
	}
	return <-flows
}

func TestAGuestReachesNoAddressItIsNotInvitedTo(t *testing.T) {
	listening := netEchoListener(t)
	guest := guestFlow(t, true)
	owner, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	t.Cleanup(cancel)
	for _, tc := range []struct {
		side    string
		address netip.Addr
		allowed bool
	}{
		{"tunnel", netip.MustParseAddr("203.0.113.7"), true},
		{"tunnel", netip.MustParseAddr("10.8.1.0"), false},
		{"tunnel", netip.MustParseAddr("fd00::1"), false},
		{"bypass", listening.Addr(), false},
	} {
		rules, err := classify.ParseRules(`{"default":"` + tc.side + `"}`)
		if err != nil {
			t.Fatal(err)
		}
		device, _ := deviceAnswering(tc.address.String())
		route := &proxyRoute{
			classifier: classify.NewClassifier(rules, nil, nil, nil),
			dialer:     direct.NewDialer(nil),
			insideDial: (&insideTo{alive: tc.address}).dial,
			device:     device,
			log:        func(string) {},
		}
		where := socks.Target{Name: "example.test", Port: listening.Port()}
		answer := socks.Answer{Addresses: []netip.Addr{tc.address}, Inside: tc.side == "tunnel"}
		for _, network := range []string{"tcp", "udp"} {
			connection, err := route.Open(owner, network, where, answer)
			if err != nil {
				t.Errorf("the owner was refused %v over %s: %v", tc.address, network, err)
			} else {
				_ = connection.Close()
			}
			connection, err = route.Open(guest, network, where, answer)
			if err == nil {
				_ = connection.Close()
			}
			if allowed := err == nil; allowed != tc.allowed || !allowed && !errors.Is(err, proxyport.ErrRefused) {
				t.Errorf("a name of %v over %s was answered %v, want allowed: %t", tc.address, network, err, tc.allowed)
			}
		}
	}
}

func TestTheRouterLetsAGuestInAndOutOfItsPort(t *testing.T) {
	subject := NewRouter(nil, nil, nil)
	if err := subject.AdmitProxyGuest("1", "anna", "guest", 0, false); err == nil {
		t.Error("a guest was let in with no port open")
	}
	if err := subject.StartProxy("127.0.0.1:0", "user", "password", 0, "", "", `{"default":"bypass"}`, ""); err != nil {
		t.Fatalf("the port would not open: %v", err)
	}
	defer subject.Stop()
	port := netip.MustParseAddrPort(subject.ProxyAddress())

	if err := subject.AdmitProxyGuest("1", "anna", "guest", time.Now().Add(time.Hour).UnixMilli(), false); err != nil {
		t.Fatalf("the guest was not let in: %v", err)
	}
	if _, code := porttest.Knock(t, port, "anna", "guest"); code != socks5.ReplySucceeded {
		t.Errorf("the guest was answered %d", code)
	}
	if !subject.RevokeProxyGuest("1") {
		t.Error("the invitation was not found")
	}
	if _, code := porttest.Knock(t, port, "anna", "guest"); code != socks5.ReplyNotAllowed {
		t.Errorf("a revoked guest was answered %d", code)
	}
	if err := subject.AdmitProxyGuest("2", "boris", "guest", time.Now().Add(-time.Hour).UnixMilli(), false); err == nil {
		t.Error("a guest was let in past the end of the invitation")
	}
}
