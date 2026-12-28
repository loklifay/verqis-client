package awgrouter

import (
	"context"
	"io"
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
	"verqis.local/netkit/telegram"
)

// loopbackDatacenter takes 127.0.0.1 for a datacenter, where a test can listen.
type loopbackDatacenter struct{ direct.Telegram }

func (loopbackDatacenter) Match(address netip.Addr) (int, bool) {
	return 2, address.IsLoopback()
}

// servingRelay stands in for the bridge and reports when its flow was called off.
type servingRelay struct {
	destinations chan netip.AddrPort
	left         chan struct{}
}

func (s *servingRelay) Match(netip.Addr) (int, bool) { return 2, true }

func (s *servingRelay) Serve(ctx context.Context, _ int, destination netip.AddrPort, client net.Conn) (int64, int64, []byte) {
	defer client.Close()
	s.destinations <- destination
	_, _ = io.Copy(client, client)
	<-ctx.Done()
	close(s.left)
	return 0, 0, nil
}

func telegramPort(t *testing.T, policy string, relay direct.Telegram) netip.AddrPort {
	t.Helper()
	rules, err := classify.ParseRules(policy)
	if err != nil {
		t.Fatal(err)
	}
	server := &socks.Server{
		Port: proxyport.Port{Listen: netip.MustParseAddrPort("127.0.0.1:0"), User: "user", Password: "password"},
		Route: &proxyRoute{
			classifier: classify.NewClassifier(rules, nil, nil, nil),
			dialer:     direct.NewDialer(nil),
			telegram:   relay,
			log:        func(string) {},
		},
	}
	if err := server.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(server.Close)
	return server.Address()
}

func speak(t *testing.T, port, target netip.AddrPort) net.Conn {
	t.Helper()
	connection, code := porttest.Speak(t, port, "user", "password", socks5.Target{Address: target.Addr(), Port: target.Port()})
	if code != socks5.ReplySucceeded {
		t.Fatalf("the port answered %d", code)
	}
	return connection
}

func echoes(t *testing.T, connection net.Conn, said string) {
	t.Helper()
	if _, err := io.WriteString(connection, said); err != nil {
		t.Fatal(err)
	}
	heard := make([]byte, len(said))
	if _, err := io.ReadFull(connection, heard); err != nil || string(heard) != said {
		t.Fatalf("%q came back, %v", heard, err)
	}
}

func TestAFlowOfTheProxyToADatacenterGoesOverTheRelay(t *testing.T) {
	relay := &servingRelay{destinations: make(chan netip.AddrPort, 1), left: make(chan struct{})}
	datacenter := netip.MustParseAddrPort("149.154.167.51:443")
	connection := speak(t, telegramPort(t, bypassEverything, relay), datacenter)

	echoes(t, connection, "over the relay")
	if reached := <-relay.destinations; reached != datacenter {
		t.Errorf("the relay was given %v", reached)
	}

	_ = connection.Close()
	select {
	case <-relay.left:
	case <-time.After(5 * time.Second):
		t.Error("the relay outlived the flow it served")
	}
}

func TestWhatIsNoTelegramAtADatacenterGoesOnWhole(t *testing.T) {
	site := porttest.EchoServer(t)
	relay := loopbackDatacenter{telegram.New(nil, telegram.Endpoints{}, nil)}
	connection := speak(t, telegramPort(t, bypassEverything, relay), site)

	// An HTTP request is no handshake of MTProto, and longer than the relay reads.
	echoes(t, connection, "GET / HTTP/1.1\r\nHost: web.telegram.org\r\nUser-Agent: a browser behind the port\r\n\r\n")
	echoes(t, connection, "and the rest of it")
}

func TestTheRelayOfTheProxyTakesNoFlowBoundForTheTunnelOrBlocked(t *testing.T) {
	for _, policy := range []string{tunnelEverything, `{"default":"block"}`} {
		relay := &servingRelay{destinations: make(chan netip.AddrPort, 1), left: make(chan struct{})}
		_, code := porttest.Speak(t, telegramPort(t, policy, relay), "user", "password",
			socks5.Target{Address: netip.MustParseAddr("149.154.167.51"), Port: 443})
		if code == socks5.ReplySucceeded {
			t.Errorf("%s: the flow was opened", policy)
		}
		if len(relay.destinations) != 0 {
			t.Errorf("%s: the relay was asked", policy)
		}
	}
}

func TestAProxySessionRaisesTheRelayItsPolicyAsksFor(t *testing.T) {
	for policy, wanted := range map[string]bool{
		`{"default":"bypass","telegramRelay":true}`: true,
		bypassEverything: false,
	} {
		subject := NewRouter(nil, nil, nil)
		if err := subject.StartProxy("127.0.0.1:0", "user", "password", 0, "", "", policy, ""); err != nil {
			t.Fatal(err)
		}
		if raised := subject.proxyRoute.telegram != nil; raised != wanted || (subject.telegram != nil) != wanted {
			t.Errorf("%s: the relay is raised: %t", policy, raised)
		}
		subject.Stop()
	}
}
