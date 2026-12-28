package awgrouter

import (
	"context"
	"errors"
	"fmt"
	"math/rand/v2"
	"net"
	"net/netip"
	"slices"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"
	"verqis.local/enginecommon"
	"verqis.local/netkit/failover"
	"verqis.local/netkit/proxyport"
	"verqis.local/netkit/proxyport/porttest"
	"verqis.local/netkit/socks5"

	"verqis-awg-router/classify"
	"verqis-awg-router/direct"
	"verqis-awg-router/router"
	"verqis-awg-router/socks"
	"verqis.local/dpi"
)

func TestProxyDNSFollowsTheNameBeforeTheDefault(t *testing.T) {
	for _, tc := range []struct {
		direction string
		queries   int32
		device    int32
	}{
		{"tunnel", 0, 0}, {"block", 0, 0}, {"bypass", 0, 1},
	} {
		t.Run(tc.direction, func(t *testing.T) {
			upstream, queries := proxyDNS(t)
			rules, err := classify.ParseRules(`{"default":"bypass","rules":[{"kind":"domain","value":"example.test","direction":"` + tc.direction + `"}]}`)
			if err != nil {
				t.Fatal(err)
			}
			device, asked := deviceAnswering("203.0.113.7")
			route := &proxyRoute{
				classifier: classify.NewClassifier(rules, nil, nil, nil),
				dialer:     direct.NewDialer(nil), upstream: []netip.AddrPort{upstream},
				device: device,
				log:    func(string) {},
			}
			answer, err := route.Resolve(context.Background(), "tcp", socks.Target{Name: "example.test", Port: 443})
			if queries.Load() != tc.queries || asked.Load() != tc.device {
				t.Fatalf("resolver queries = %d, device lookups = %d; want %d and %d",
					queries.Load(), asked.Load(), tc.queries, tc.device)
			}
			if tc.direction == "block" && !errors.Is(err, proxyport.ErrRefused) {
				t.Fatalf("blocked name was resolved: %v", err)
			}
			if tc.direction == "tunnel" && (err == nil || len(answer.Addresses) != 0) {
				t.Fatal("an absent tunnel returned an external answer")
			}
			if tc.direction == "bypass" && (err != nil || !slices.Equal(answer.Addresses, []netip.Addr{netip.MustParseAddr("203.0.113.7")})) {
				t.Fatalf("allowed name was not resolved: %v, %v", answer.Addresses, err)
			}
		})
	}
}

// deviceAnswering stands in for the device's resolver and counts what it is asked.
func deviceAnswering(addresses ...string) (func(context.Context, string) ([]netip.Addr, error), *atomic.Int32) {
	asked := &atomic.Int32{}
	return func(context.Context, string) ([]netip.Addr, error) {
		asked.Add(1)
		var found []netip.Addr
		for _, address := range addresses {
			found = append(found, netip.MustParseAddr(address))
		}
		return found, nil
	}, asked
}

// deviceAnswer is what Resolve gives for a name asked of the device.
func deviceAnswer(addresses ...netip.Addr) socks.Answer {
	return socks.Answer{Addresses: addresses}
}

// loopbackResolvers reaches the configuration's resolvers on this machine, where
// a session would reach them through its tunnel.
func loopbackResolvers(ctx context.Context, network string, server netip.AddrPort) (net.Conn, error) {
	return (&net.Dialer{}).DialContext(ctx, network, server.String())
}

func TestProxyDNSStillSuppliesAddressesForIPRules(t *testing.T) {
	rules, err := classify.ParseRules(`{"default":"bypass","rules":[{"kind":"ip","value":"203.0.113.7/32","direction":"block"}]}`)
	if err != nil {
		t.Fatal(err)
	}
	device, asked := deviceAnswering("203.0.113.7")
	route := &proxyRoute{classifier: classify.NewClassifier(rules, nil, nil, nil), dialer: direct.NewDialer(nil), device: device, log: func(string) {}}
	answer, err := route.Resolve(context.Background(), "tcp", socks.Target{Name: "example.test", Port: 443})
	if err != nil || asked.Load() != 1 {
		t.Fatalf("IP rule lost its DNS answer: %v, %d lookups", err, asked.Load())
	}
	if route.classifier.DirectionFor("example.test", netip.AddrPortFrom(answer.Addresses[0], 443), router.ProtocolTCP) != router.DirectionBlock {
		t.Fatal("IP rule was bypassed")
	}
	if _, err := route.Open(context.Background(), "tcp", socks.Target{Name: "example.test", Port: 443}, answer); !errors.Is(err, proxyport.ErrRefused) {
		t.Fatalf("IP rule did not refuse the connection: %v", err)
	}
}

func TestAFlowPastTheTunnelIsDialledAtAnAddressTheRulesAllow(t *testing.T) {
	allowed := netEchoListener(t)
	rules, err := classify.ParseRules(`{"default":"bypass","rules":[{"kind":"ip","value":"203.0.113.0/24","direction":"block"}]}`)
	if err != nil {
		t.Fatal(err)
	}
	device, _ := deviceAnswering("203.0.113.9", allowed.Addr().String())
	route := &proxyRoute{classifier: classify.NewClassifier(rules, nil, nil, nil), dialer: direct.NewDialer(nil), device: device, log: func(string) {}}

	connection, err := route.Open(context.Background(), "tcp",
		socks.Target{Name: "example.test", Port: allowed.Port()}, socks.Answer{Addresses: []netip.Addr{allowed.Addr()}, Inside: true})
	if err != nil {
		t.Fatalf("the allowed address was not dialled: %v", err)
	}
	defer connection.Close()
	if remote := connection.RemoteAddr().String(); remote != allowed.String() {
		t.Errorf("connected to %s, want the allowed %s", remote, allowed)
	}
}

// portOn puts the proxy port in front of [route].
func portOn(t *testing.T, route *proxyRoute) *socks.Server {
	t.Helper()
	server := &socks.Server{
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

func TestAFlowThroughThePortIsResolvedOnceOnTheSideOfItsRule(t *testing.T) {
	listening := netEchoListener(t)
	for _, tc := range []struct {
		name   string
		port   uint16
		code   byte
		inside int32
		device int32
	}{
		{"the port let into the tunnel", 443, socks5.ReplySucceeded, 1, 0},
		{"a port the name is blocked on", 80, socks5.ReplyNotAllowed, 0, 0},
		{"the port let past the tunnel", listening.Port(), socks5.ReplySucceeded, 0, 1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			rules, err := classify.ParseRules(fmt.Sprintf(`{"default":"bypass","rules":[
				{"kind":"domain","value":"example.test","direction":"block"},
				{"kind":"domain","value":"example.test","direction":"tunnel","network":"tcp","ports":"443"},
				{"kind":"domain","value":"example.test","direction":"bypass","network":"tcp","ports":"%d"}
			]}`, listening.Port()))
			if err != nil {
				t.Fatal(err)
			}
			upstream, queries := proxyDNS(t)
			device, asked := deviceAnswering(listening.Addr().String())
			server := portOn(t, &proxyRoute{
				classifier: classify.NewClassifier(rules, nil, nil, nil),
				dialer:     direct.NewDialer(nil),
				insideDial: (&insideTo{alive: netip.MustParseAddr("203.0.113.7")}).dial,
				upstream:   []netip.AddrPort{upstream},
				device:     device,
				log:        func(string) {},
			})

			_, code := porttest.Speak(t, server.Address(), "user", "secret", socks.Target{Name: "example.test", Port: tc.port})

			if code != tc.code {
				t.Errorf("the flow was answered %d, want %d", code, tc.code)
			}
			if queries.Load() != tc.inside || asked.Load() != tc.device {
				t.Errorf("asked %d times inside and %d of the device, want %d and %d",
					queries.Load(), asked.Load(), tc.inside, tc.device)
			}
		})
	}
}

func TestTheDatagramsOfANameAreResolvedOnTheSideOfEachPort(t *testing.T) {
	echo := porttest.UDPEchoServer(t)
	rules, err := classify.ParseRules(fmt.Sprintf(`{"default":"bypass","rules":[
		{"kind":"domain","value":"example.test","direction":"block"},
		{"kind":"domain","value":"example.test","direction":"tunnel","network":"udp","ports":"443"},
		{"kind":"domain","value":"example.test","direction":"bypass","network":"udp","ports":"%d"}
	]}`, echo.Port()))
	if err != nil {
		t.Fatal(err)
	}
	upstream, queries := proxyDNS(t)
	device, asked := deviceAnswering(echo.Addr().String())
	inside := make(chan netip.AddrPort, 1)
	server := portOn(t, &proxyRoute{
		classifier: classify.NewClassifier(rules, nil, nil, nil),
		dialer:     direct.NewDialer(nil),
		insideDial: func(ctx context.Context, network string, destination netip.AddrPort) (net.Conn, error) {
			if destination == upstream {
				return loopbackResolvers(ctx, network, destination)
			}
			inside <- destination
			near, far := net.Pipe()
			_ = far.Close()
			return near, nil
		},
		upstream: []netip.AddrPort{upstream},
		device:   device,
		log:      func(string) {},
	})
	_, code, bound := porttest.Associate(t, server.Address(), "user", "secret", socks.Target{Address: netip.IPv4Unspecified()})
	if code != socks5.ReplySucceeded {
		t.Fatalf("the association was answered with %d", code)
	}
	caller, err := net.DialUDP("udp", nil, net.UDPAddrFromAddrPort(bound))
	if err != nil {
		t.Fatal(err)
	}
	defer caller.Close()
	if err = caller.SetDeadline(time.Now().Add(5 * time.Second)); err != nil {
		t.Fatal(err)
	}
	send := func(port uint16) {
		t.Helper()
		datagram := socks5.EncodeDatagram(socks.Target{Name: "example.test", Port: port}, []byte("hello"))
		if _, err := caller.Write(datagram); err != nil {
			t.Fatal(err)
		}
	}

	send(80)
	send(443)
	select {
	case destination := <-inside:
		if want := netip.MustParseAddrPort("203.0.113.7:443"); destination != want {
			t.Errorf("dialled %v inside the tunnel, want %v", destination, want)
		}
	case <-time.After(5 * time.Second):
		t.Error("the port let into the tunnel was never dialled there")
	}
	for range 2 {
		send(echo.Port())
		if _, err := caller.Read(make([]byte, 1500)); err != nil {
			t.Fatalf("nothing came back from the port let past the tunnel: %v", err)
		}
	}

	if queries.Load() != 1 || asked.Load() != 1 {
		t.Errorf("asked %d times inside and %d of the device, want once each", queries.Load(), asked.Load())
	}
}

func TestAnAnswerNamesTheAddressItsSocketTalksTo(t *testing.T) {
	echo := porttest.UDPEchoServer(t)
	rules, err := classify.ParseRules(`{"default":"tunnel","rules":[
		{"kind":"ip","value":"203.0.113.7/32","direction":"bypass"},
		{"kind":"ip","value":"127.0.0.1/32","direction":"bypass"}
	]}`)
	if err != nil {
		t.Fatal(err)
	}
	upstream, _ := proxyDNS(t)
	device, _ := deviceAnswering(echo.Addr().String())
	server := portOn(t, &proxyRoute{
		classifier: classify.NewClassifier(rules, nil, nil, nil),
		dialer:     direct.NewDialer(nil),
		insideDial: loopbackResolvers,
		upstream:   []netip.AddrPort{upstream},
		device:     device,
		log:        func(string) {},
	})
	_, code, bound := porttest.Associate(t, server.Address(), "user", "secret", socks.Target{Address: netip.IPv4Unspecified()})
	if code != socks5.ReplySucceeded {
		t.Fatalf("the association was answered with %d", code)
	}
	caller, err := net.DialUDP("udp", nil, net.UDPAddrFromAddrPort(bound))
	if err != nil {
		t.Fatal(err)
	}
	defer caller.Close()
	if err = caller.SetDeadline(time.Now().Add(5 * time.Second)); err != nil {
		t.Fatal(err)
	}

	datagram := socks5.EncodeDatagram(socks.Target{Name: "example.test", Port: echo.Port()}, []byte("hello"))
	if _, err = caller.Write(datagram); err != nil {
		t.Fatal(err)
	}
	buffer := make([]byte, 1500)
	count, err := caller.Read(buffer)
	if err != nil {
		t.Fatalf("nothing came back: %v", err)
	}
	from, _, err := socks5.ParseDatagram(buffer[:count])
	if err != nil {
		t.Fatal(err)
	}
	if got := netip.AddrPortFrom(from.Address, from.Port); got != echo {
		t.Errorf("the answer names %v, want %v", got, echo)
	}
}

func TestEachAddressOfARaceIsWrittenTheWayItsFamilyLearned(t *testing.T) {
	listening := netEchoListener(t)
	rules, err := classify.ParseRules(`{"default":"bypass","dpi":{"tls":{"split":["1"]}},"auto":{"names":[]}}`)
	if err != nil {
		t.Fatal(err)
	}
	for path, cut := range map[classify.Path]bool{classify.PathTCP6: false, classify.PathTCP4: true} {
		learned := classify.NewAutoList([]classify.AutoName{{Name: "example.test", Path: path}}, nil, 1)
		device, _ := deviceAnswering(listening.Addr().String())
		route := &proxyRoute{
			classifier: classify.NewClassifier(rules, nil, learned, nil),
			dialer:     direct.NewDialer(nil),
			device:     device,
			log:        func(string) {},
		}

		connection, err := route.Open(context.Background(), "tcp",
			socks.Target{Name: "example.test", Port: listening.Port()}, deviceAnswer(listening.Addr()))
		if err != nil {
			t.Fatalf("learned over %v: the address was not dialled: %v", path, err)
		}
		_ = connection.Close()
		if _, written := connection.(*dpi.Conn); written != cut {
			t.Errorf("learned over %v: the IPv4 flow was cut %v, want %v", path, written, cut)
		}
	}
}

// netEchoListener accepts on the loopback and answers nothing, at an address a rule can be written about.
func netEchoListener(t *testing.T) netip.AddrPort {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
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
			_ = connection.Close()
		}
	}()
	return listener.Addr().(*net.TCPAddr).AddrPort()
}

func TestProxyDNSRetriesOverTCPWhenTheDatagramIsTruncated(t *testing.T) {
	upstream := truncatingDNS(t, true)
	rules, err := classify.ParseRules(`{"default":"tunnel"}`)
	if err != nil {
		t.Fatal(err)
	}
	route := &proxyRoute{
		classifier: classify.NewClassifier(rules, nil, nil, nil),
		insideDial: loopbackResolvers,
		upstream:   []netip.AddrPort{upstream},
		log:        func(string) {},
	}
	answer, err := route.Resolve(context.Background(), "tcp", socks.Target{Name: "example.test", Port: 443})
	if err != nil {
		t.Fatalf("the truncated answer was not retried over TCP: %v", err)
	}
	if !slices.Equal(answer.Addresses, []netip.Addr{netip.MustParseAddr("203.0.113.7")}) {
		t.Fatalf("addresses = %v, want the one only the stream carried", answer.Addresses)
	}
}

func TestProxyDNSDoesNotWaitOutTheBudgetWhenTheStreamFails(t *testing.T) {
	upstream := truncatingDNS(t, false)
	rules, err := classify.ParseRules(`{"default":"tunnel"}`)
	if err != nil {
		t.Fatal(err)
	}
	route := &proxyRoute{
		classifier: classify.NewClassifier(rules, nil, nil, nil),
		insideDial: loopbackResolvers,
		upstream:   []netip.AddrPort{upstream},
		log:        func(string) {},
	}
	start := time.Now()
	if _, err := route.Resolve(context.Background(), "tcp", socks.Target{Name: "example.test", Port: 443}); err == nil {
		t.Fatal("a failed stream still produced an address")
	}
	if waited := time.Since(start); waited >= resolverTimeout {
		t.Fatalf("the failed retry waited %v, the whole budget", waited)
	}
}

// truncatingDNS serves the truncation bit over every datagram and, when answerOnStream, the address over the stream, else drops the stream at once.
// UDP and TCP share one port, the single address the resolver is reached at.
func truncatingDNS(t *testing.T, answerOnStream bool) netip.AddrPort {
	t.Helper()
	udp, tcp, port := twinListeners(t)

	datagrams := make(chan struct{})
	streams := make(chan struct{})
	t.Cleanup(func() { udp.Close(); tcp.Close(); <-datagrams; <-streams })

	go func() {
		defer close(datagrams)
		buffer := make([]byte, 1500)
		for {
			count, from, err := udp.ReadFromUDPAddrPort(buffer)
			if err != nil {
				return
			}
			response, err := dnsResponse(buffer[:count], true)
			if err != nil {
				t.Error(err)
				return
			}
			if _, err := udp.WriteToUDPAddrPort(response, from); err != nil {
				return
			}
		}
	}()

	go func() {
		defer close(streams)
		for {
			connection, err := tcp.Accept()
			if err != nil {
				return
			}
			if query, err := enginecommon.ReadFramed(connection); err == nil && answerOnStream {
				if response, err := dnsResponse(query, false); err == nil {
					_ = enginecommon.WriteFramed(connection, response)
				} else {
					t.Error(err)
				}
			}
			connection.Close()
		}
	}()

	return netip.AddrPortFrom(netip.AddrFrom4([4]byte{127, 0, 0, 1}), uint16(port))
}

// twinListeners binds UDP and TCP to one loopback port. Windows hands out
// neighbouring ports and reserves them in blocks, so it tries random ones.
func twinListeners(t *testing.T) (*net.UDPConn, *net.TCPListener, int) {
	t.Helper()
	ip := net.IPv4(127, 0, 0, 1)
	var lastErr error
	for range 20 {
		port := 10000 + rand.IntN(50000)
		udp, err := net.ListenUDP("udp4", &net.UDPAddr{IP: ip, Port: port})
		if err != nil {
			lastErr = err
			continue
		}
		tcp, err := net.ListenTCP("tcp4", &net.TCPAddr{IP: ip, Port: port})
		if err == nil {
			return udp, tcp, port
		}
		udp.Close()
		lastErr = err
	}
	t.Fatalf("no loopback port free for both UDP and TCP: %v", lastErr)
	return nil, nil, 0
}

// dnsResponse echoes a question, with the truncation bit set and no records, or
// with the one address a stream carries.
func dnsResponse(query []byte, truncate bool) ([]byte, error) {
	var asked dnsmessage.Message
	if err := asked.Unpack(query); err != nil {
		return nil, err
	}
	response := dnsmessage.Message{
		Header:    dnsmessage.Header{ID: asked.ID, Response: true, Truncated: truncate},
		Questions: asked.Questions,
	}
	if !truncate {
		response.Answers = []dnsmessage.Resource{{
			Header: dnsmessage.ResourceHeader{
				Name:  asked.Questions[0].Name,
				Type:  dnsmessage.TypeA,
				Class: dnsmessage.ClassINET,
				TTL:   60,
			},
			Body: &dnsmessage.AResource{A: [4]byte{203, 0, 113, 7}},
		}}
	}
	return response.Pack()
}

func proxyDNS(t *testing.T) (netip.AddrPort, *atomic.Int32) {
	t.Helper()
	server, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	var queries atomic.Int32
	done := make(chan struct{})
	t.Cleanup(func() { server.Close(); <-done })
	go func() {
		defer close(done)
		buffer := make([]byte, 1500)
		for {
			count, from, err := server.ReadFromUDPAddrPort(buffer)
			if err != nil {
				return
			}
			var asked dnsmessage.Message
			if err := asked.Unpack(buffer[:count]); err != nil {
				t.Error(err)
				return
			}
			queries.Add(1)
			response := dnsmessage.Message{
				Header: dnsmessage.Header{ID: asked.ID, Response: true}, Questions: asked.Questions,
				Answers: []dnsmessage.Resource{{Header: dnsmessage.ResourceHeader{Name: asked.Questions[0].Name, Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET, TTL: 60}, Body: &dnsmessage.AResource{A: [4]byte{203, 0, 113, 7}}}},
			}
			payload, err := response.Pack()
			if err != nil {
				t.Error(err)
				return
			}
			if _, err := server.WriteToUDPAddrPort(payload, from); err != nil {
				t.Error(err)
				return
			}
		}
	}()
	return server.LocalAddr().(*net.UDPAddr).AddrPort(), &queries
}

func TestProxyDNSDoesNotWaitOutASilentFirstResolver(t *testing.T) {
	silent, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = silent.Close() })
	answering, _ := proxyDNS(t)
	rules, err := classify.ParseRules(`{"default":"tunnel"}`)
	if err != nil {
		t.Fatal(err)
	}
	route := &proxyRoute{
		classifier: classify.NewClassifier(rules, nil, nil, nil),
		insideDial: loopbackResolvers,
		upstream:   []netip.AddrPort{silent.LocalAddr().(*net.UDPAddr).AddrPort(), answering},
		log:        func(string) {},
	}

	start := time.Now()
	answer, err := route.Resolve(context.Background(), "tcp", socks.Target{Name: "example.test", Port: 443})

	if err != nil || !slices.Equal(answer.Addresses, []netip.Addr{netip.MustParseAddr("203.0.113.7")}) {
		t.Fatalf("the second resolver's answer was lost: %v, %v", answer.Addresses, err)
	}
	if waited := time.Since(start); waited >= resolverTimeout {
		t.Fatalf("the answer waited %v, the silent resolver's whole budget", waited)
	}
}

func TestTheSilentResolverIsLetGoOfOnceAnotherAnswers(t *testing.T) {
	silent, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = silent.Close() })
	silentAddress := silent.LocalAddr().(*net.UDPAddr).AddrPort()
	answering, _ := proxyDNS(t)
	rules, err := classify.ParseRules(`{"default":"tunnel"}`)
	if err != nil {
		t.Fatal(err)
	}
	closed := make(chan struct{})
	var once sync.Once
	route := &proxyRoute{
		classifier: classify.NewClassifier(rules, nil, nil, nil),
		insideDial: func(ctx context.Context, network string, server netip.AddrPort) (net.Conn, error) {
			connection, err := loopbackResolvers(ctx, network, server)
			if err != nil || server != silentAddress {
				return connection, err
			}
			return &noteClose{Conn: connection, close: func() { once.Do(func() { close(closed) }) }}, nil
		},
		upstream: []netip.AddrPort{silentAddress, answering},
		log:      func(string) {},
	}

	if _, err := route.Resolve(context.Background(), "tcp", socks.Target{Name: "example.test", Port: 443}); err != nil {
		t.Fatalf("the second resolver's answer was lost: %v", err)
	}

	select {
	case <-closed:
	case <-time.After(time.Second):
		t.Fatal("the silent resolver's socket outlived the answer")
	}
}

type noteClose struct {
	net.Conn
	close func()
}

func (n *noteClose) Close() error {
	n.close()
	return n.Conn.Close()
}

// namesDNS answers each question with those of [addresses] of the family it asked
// for, and drops AAAA questions unanswered when [dropsAAAA].
func namesDNS(t *testing.T, dropsAAAA bool, addresses ...string) netip.AddrPort {
	t.Helper()
	paces := map[dnsmessage.Type]time.Duration{dnsmessage.TypeA: 0}
	if !dropsAAAA {
		paces[dnsmessage.TypeAAAA] = 0
	}
	return pacedDNS(t, paces, addresses...)
}

// pacedDNS answers a question of each type in [paces] that long after it came,
// with those of [addresses] of its family, and drops the types it does not name.
func pacedDNS(t *testing.T, paces map[dnsmessage.Type]time.Duration, addresses ...string) netip.AddrPort {
	t.Helper()
	server, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	done := make(chan struct{})
	t.Cleanup(func() { server.Close(); <-done })
	go func() {
		defer close(done)
		buffer := make([]byte, 1500)
		for {
			count, from, err := server.ReadFromUDPAddrPort(buffer)
			if err != nil {
				return
			}
			var asked dnsmessage.Message
			if err := asked.Unpack(buffer[:count]); err != nil {
				t.Error(err)
				return
			}
			question := asked.Questions[0]
			pace, answers := paces[question.Type]
			if !answers {
				continue
			}
			response := dnsmessage.Message{
				Header:    dnsmessage.Header{ID: asked.ID, Response: true},
				Questions: asked.Questions,
			}
			for _, text := range addresses {
				address := netip.MustParseAddr(text)
				header := dnsmessage.ResourceHeader{Name: question.Name, Class: dnsmessage.ClassINET, TTL: 60}
				switch {
				case address.Is4() && question.Type == dnsmessage.TypeA:
					header.Type = dnsmessage.TypeA
					response.Answers = append(response.Answers, dnsmessage.Resource{Header: header, Body: &dnsmessage.AResource{A: address.As4()}})
				case address.Is6() && question.Type == dnsmessage.TypeAAAA:
					header.Type = dnsmessage.TypeAAAA
					response.Answers = append(response.Answers, dnsmessage.Resource{Header: header, Body: &dnsmessage.AAAAResource{AAAA: address.As16()}})
				}
			}
			payload, err := response.Pack()
			if err != nil {
				t.Error(err)
				return
			}
			time.AfterFunc(pace, func() { _, _ = server.WriteToUDPAddrPort(payload, from) })
		}
	}()
	return server.LocalAddr().(*net.UDPAddr).AddrPort()
}

// insideTo is the tunnel of a test: resolvers on the loopback are reached there, a flow to alive connects,
// and one to any other address hangs until its dial is given up. What each flow was dialled at is kept.
type insideTo struct {
	alive netip.Addr

	mutex  sync.Mutex
	dialed []netip.Addr
}

func (i *insideTo) dial(ctx context.Context, network string, destination netip.AddrPort) (net.Conn, error) {
	if destination.Addr().IsLoopback() {
		return loopbackResolvers(ctx, network, destination)
	}
	i.mutex.Lock()
	i.dialed = append(i.dialed, destination.Addr())
	i.mutex.Unlock()
	if destination.Addr() != i.alive {
		<-ctx.Done()
		return nil, ctx.Err()
	}
	near, far := net.Pipe()
	_ = far.Close()
	return near, nil
}

func (i *insideTo) seen() []netip.Addr {
	i.mutex.Lock()
	defer i.mutex.Unlock()
	return slices.Clone(i.dialed)
}

func TestAFlowIntoTheTunnelGoesOnPastADeadAddress(t *testing.T) {
	for _, tc := range []struct {
		name      string
		addresses []string
		alive     string
	}{
		{"the second IPv4 address", []string{"198.51.100.7", "198.51.100.8"}, "198.51.100.8"},
		{"the IPv6 address", []string{"198.51.100.7", "2001:db8::8"}, "2001:db8::8"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			rules, err := classify.ParseRules(`{"default":"tunnel"}`)
			if err != nil {
				t.Fatal(err)
			}
			inside := &insideTo{alive: netip.MustParseAddr(tc.alive)}
			route := &proxyRoute{
				classifier: classify.NewClassifier(rules, nil, nil, nil),
				insideDial: inside.dial,
				upstream:   []netip.AddrPort{namesDNS(t, false, tc.addresses...)},
				ipv6:       true,
				log:        func(string) {},
			}
			where := socks.Target{Name: "example.test", Port: 443}

			answer, err := route.Resolve(context.Background(), "tcp", where)
			if err != nil {
				t.Fatalf("the name did not resolve inside the tunnel: %v", err)
			}
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			connection, err := route.Open(ctx, "tcp", where, answer)

			if err != nil {
				t.Fatalf("the live address was not reached: %v (dialled %v)", err, inside.seen())
			}
			_ = connection.Close()
			if seen := inside.seen(); len(seen) != 2 || seen[1] != inside.alive {
				t.Errorf("dialled %v, want the dead address and then %v", seen, inside.alive)
			}
		})
	}
}

func TestNoAddressTriedInsideTheTunnelGoesAnotherWay(t *testing.T) {
	rules, err := classify.ParseRules(`{"default":"tunnel","rules":[{"kind":"ip","value":"198.51.100.8/32","direction":"bypass"}]}`)
	if err != nil {
		t.Fatal(err)
	}
	inside := &insideTo{alive: netip.MustParseAddr("198.51.100.8")}
	route := &proxyRoute{
		classifier: classify.NewClassifier(rules, nil, nil, nil),
		insideDial: inside.dial,
		upstream:   []netip.AddrPort{namesDNS(t, false, "198.51.100.7", "198.51.100.8")},
		log:        func(string) {},
	}
	where := socks.Target{Name: "example.test", Port: 443}

	answer, err := route.Resolve(context.Background(), "tcp", where)
	if err != nil {
		t.Fatalf("the name did not resolve inside the tunnel: %v", err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	if connection, err := route.Open(ctx, "tcp", where, answer); err == nil {
		_ = connection.Close()
		t.Fatal("the flow reached an address the rules send past the tunnel")
	}
	if seen := inside.seen(); !slices.Equal(seen, []netip.Addr{netip.MustParseAddr("198.51.100.7")}) {
		t.Errorf("dialled %v, want the deciding address alone", seen)
	}
}

func TestAFailedLookupInsideKeepsTheAddressThatDecided(t *testing.T) {
	rules, err := classify.ParseRules(`{"default":"bypass","rules":[{"kind":"ip","value":"198.51.100.7/32","direction":"tunnel"}]}`)
	if err != nil {
		t.Fatal(err)
	}
	inside := &insideTo{alive: netip.MustParseAddr("198.51.100.7")}
	route := &proxyRoute{
		classifier: classify.NewClassifier(rules, nil, nil, nil),
		insideDial: inside.dial,
		upstream:   []netip.AddrPort{codedDNS(t, dnsmessage.RCodeServerFailure)},
		log:        func(string) {},
	}
	where := socks.Target{Name: "example.test", Port: 443}

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	connection, err := route.Open(ctx, "tcp", where, deviceAnswer(inside.alive))
	if err != nil {
		t.Fatalf("the flow was dropped: %v", err)
	}
	_ = connection.Close()
	if seen := inside.seen(); !slices.Equal(seen, []netip.Addr{inside.alive}) {
		t.Errorf("dialled %v, want the deciding address inside the tunnel", seen)
	}
}

func TestAResolverThatDropsAAAADoesNotHoldTheName(t *testing.T) {
	rules, err := classify.ParseRules(`{"default":"tunnel"}`)
	if err != nil {
		t.Fatal(err)
	}
	route := &proxyRoute{
		classifier: classify.NewClassifier(rules, nil, nil, nil),
		insideDial: loopbackResolvers,
		upstream:   []netip.AddrPort{namesDNS(t, true, "198.51.100.7")},
		ipv6:       true,
		log:        func(string) {},
	}

	start := time.Now()
	answer, err := route.Resolve(context.Background(), "tcp", socks.Target{Name: "example.test", Port: 443})

	if err != nil || !slices.Equal(answer.Addresses, []netip.Addr{netip.MustParseAddr("198.51.100.7")}) {
		t.Fatalf("the A answer was lost: %v, %v", answer.Addresses, err)
	}
	if waited := time.Since(start); waited >= failover.Stagger {
		t.Errorf("the name waited %v for an AAAA answer that never came", waited)
	}
}

func TestAnEmptyFamilyDoesNotCutTheOtherShort(t *testing.T) {
	const late = 4 * resolutionDelay
	for _, tc := range []struct {
		name    string
		paces   map[dnsmessage.Type]time.Duration
		address string
	}{
		{"an IPv4 host", map[dnsmessage.Type]time.Duration{dnsmessage.TypeA: late, dnsmessage.TypeAAAA: 0}, "198.51.100.7"},
		{"an IPv6 host", map[dnsmessage.Type]time.Duration{dnsmessage.TypeA: 0, dnsmessage.TypeAAAA: late}, "2001:db8::7"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			rules, err := classify.ParseRules(`{"default":"tunnel"}`)
			if err != nil {
				t.Fatal(err)
			}
			route := &proxyRoute{
				classifier: classify.NewClassifier(rules, nil, nil, nil),
				insideDial: loopbackResolvers,
				upstream:   []netip.AddrPort{pacedDNS(t, tc.paces, tc.address)},
				ipv6:       true,
				log:        func(string) {},
			}

			answer, err := route.Resolve(context.Background(), "tcp", socks.Target{Name: "example.test", Port: 443})

			if err != nil || !slices.Equal(answer.Addresses, []netip.Addr{netip.MustParseAddr(tc.address)}) {
				t.Fatalf("addresses = %v, %v; want %s", answer.Addresses, err, tc.address)
			}
		})
	}
}

// codedDNS answers every question with [code] and no record.
func codedDNS(t *testing.T, code dnsmessage.RCode) netip.AddrPort {
	t.Helper()
	return familyCodedDNS(t, code, code)
}

// familyCodedDNS answers a question for A with [a], one for AAAA with [aaaa],
// and no record either way.
func familyCodedDNS(t *testing.T, a, aaaa dnsmessage.RCode) netip.AddrPort {
	t.Helper()
	server, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	done := make(chan struct{})
	t.Cleanup(func() { server.Close(); <-done })
	go func() {
		defer close(done)
		buffer := make([]byte, 1500)
		for {
			count, from, err := server.ReadFromUDPAddrPort(buffer)
			if err != nil {
				return
			}
			var asked dnsmessage.Message
			if err := asked.Unpack(buffer[:count]); err != nil {
				t.Error(err)
				return
			}
			code := a
			if asked.Questions[0].Type == dnsmessage.TypeAAAA {
				code = aaaa
			}
			response := dnsmessage.Message{
				Header:    dnsmessage.Header{ID: asked.ID, Response: true, RCode: code},
				Questions: asked.Questions,
			}
			payload, err := response.Pack()
			if err != nil {
				t.Error(err)
				return
			}
			_, _ = server.WriteToUDPAddrPort(payload, from)
		}
	}()
	return server.LocalAddr().(*net.UDPAddr).AddrPort()
}

func TestAFailingResolverGivesTheNextItsTurn(t *testing.T) {
	for _, code := range []dnsmessage.RCode{dnsmessage.RCodeServerFailure, dnsmessage.RCodeRefused} {
		t.Run(code.String(), func(t *testing.T) {
			rules, err := classify.ParseRules(`{"default":"tunnel"}`)
			if err != nil {
				t.Fatal(err)
			}
			route := &proxyRoute{
				classifier: classify.NewClassifier(rules, nil, nil, nil),
				insideDial: loopbackResolvers,
				upstream:   []netip.AddrPort{codedDNS(t, code), namesDNS(t, false, "198.51.100.7")},
				log:        func(string) {},
			}

			answer, err := route.Resolve(context.Background(), "tcp", socks.Target{Name: "example.test", Port: 443})

			if err != nil || !slices.Equal(answer.Addresses, []netip.Addr{netip.MustParseAddr("198.51.100.7")}) {
				t.Fatalf("addresses = %v, %v; want the second resolver's", answer.Addresses, err)
			}
		})
	}
}

func TestAnEmptyFamilyBesideAFailedOneGivesTheNextResolverItsTurn(t *testing.T) {
	const (
		empty  = dnsmessage.RCodeSuccess
		failed = dnsmessage.RCodeServerFailure
		absent = dnsmessage.RCodeNameError
	)
	for _, tc := range []struct {
		name    string
		a, aaaa dnsmessage.RCode
		spare   bool
	}{
		{"no A, a failed AAAA", empty, failed, true},
		{"a failed A, no AAAA", failed, empty, true},
		{"neither family", empty, empty, false},
		{"no such name", absent, absent, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			rules, err := classify.ParseRules(`{"default":"tunnel"}`)
			if err != nil {
				t.Fatal(err)
			}
			route := &proxyRoute{
				classifier: classify.NewClassifier(rules, nil, nil, nil),
				insideDial: loopbackResolvers,
				upstream: []netip.AddrPort{
					familyCodedDNS(t, tc.a, tc.aaaa),
					namesDNS(t, false, "198.51.100.7", "2001:db8::7"),
				},
				ipv6: true,
				log:  func(string) {},
			}

			answer, err := route.Resolve(context.Background(), "tcp", socks.Target{Name: "example.test", Port: 443})

			if !tc.spare {
				if err == nil {
					t.Errorf("addresses = %v; want the first resolver's answer of none", answer.Addresses)
				}
				return
			}
			want := []netip.Addr{netip.MustParseAddr("198.51.100.7"), netip.MustParseAddr("2001:db8::7")}
			if err != nil || !slices.Equal(answer.Addresses, want) {
				t.Errorf("addresses = %v, %v; want the second resolver's", answer.Addresses, err)
			}
		})
	}
}

func TestProxyDNSAsksAgainWhenTheFirstDatagramIsLost(t *testing.T) {
	server, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	done := make(chan struct{})
	t.Cleanup(func() { server.Close(); <-done })
	go func() {
		defer close(done)
		seen := map[uint16]bool{}
		buffer := make([]byte, 1500)
		for {
			count, from, err := server.ReadFromUDPAddrPort(buffer)
			if err != nil {
				return
			}
			id := uint16(buffer[0])<<8 | uint16(buffer[1])
			if !seen[id] {
				seen[id] = true
				continue
			}
			response, err := dnsResponse(buffer[:count], false)
			if err != nil {
				t.Error(err)
				return
			}
			if _, err := server.WriteToUDPAddrPort(response, from); err != nil {
				return
			}
		}
	}()
	rules, err := classify.ParseRules(`{"default":"tunnel"}`)
	if err != nil {
		t.Fatal(err)
	}
	route := &proxyRoute{
		classifier: classify.NewClassifier(rules, nil, nil, nil),
		insideDial: loopbackResolvers,
		upstream:   []netip.AddrPort{server.LocalAddr().(*net.UDPAddr).AddrPort()},
		log:        func(string) {},
	}

	start := time.Now()
	answer, err := route.Resolve(context.Background(), "tcp", socks.Target{Name: "example.test", Port: 443})

	if err != nil || !slices.Equal(answer.Addresses, []netip.Addr{netip.MustParseAddr("203.0.113.7")}) {
		t.Fatalf("the question lost once was not answered: %v, %v", answer.Addresses, err)
	}
	if waited := time.Since(start); waited >= resolverTimeout {
		t.Errorf("the answer waited %v, the resolver's whole budget", waited)
	}
}

func TestAFlowThroughThePortIsDecidedOnTheStageOfTheWinner(t *testing.T) {
	listening := netEchoListener(t)
	rules, err := classify.ParseRules(`{"default":"bypassDpi","dpi":{"tls":{"split":["1"]}}}`)
	if err != nil {
		t.Fatal(err)
	}
	device, _ := deviceAnswering(listening.Addr().String())
	route := &proxyRoute{
		classifier: classify.NewClassifier(rules, nil, nil, nil),
		dialer:     direct.NewDialer(nil),
		device:     device,
		log:        func(string) {},
	}

	connection, err := route.Open(context.Background(), "tcp",
		socks.Target{Name: "example.test", Port: listening.Port()}, deviceAnswer(listening.Addr()))
	if err != nil {
		t.Fatalf("the address was not dialled: %v", err)
	}
	_ = connection.Close()
	if _, written := connection.(*dpi.Conn); !written {
		t.Error("the winner was handed back wrapped in something else than the bypass")
	}
	report := route.stages.Report()
	if len(report) != 1 || report[0].Path != "4t" || report[0].Mark != classify.MarkPolicy || report[0].Decided != 1 {
		t.Errorf("the stages read %+v, want one flow of 4t under the policy", report)
	}
}
