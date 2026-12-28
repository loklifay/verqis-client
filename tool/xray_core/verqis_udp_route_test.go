// Copied into proxy/tun by tool/xray_sources.dart.
package tun

import (
	"context"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	dns "github.com/xtls/xray-core/app/dns/types"
	"github.com/xtls/xray-core/app/outbound"
	"github.com/xtls/xray-core/app/routing"
	"github.com/xtls/xray-core/common"
	"github.com/xtls/xray-core/common/buf"
	"github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/session"
)

type verqisDatagram struct {
	flow    net.Conn
	payload string
	target  net.Destination
}

type verqisFlows struct {
	mu       sync.Mutex
	flows    []net.Conn
	firsts   []net.Destination
	received chan verqisDatagram
}

func (f *verqisFlows) count() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(f.flows)
}

func (f *verqisFlows) next(t *testing.T) verqisDatagram {
	t.Helper()
	select {
	case datagram := <-f.received:
		return datagram
	case <-time.After(2 * time.Second):
		t.Fatal("no datagram reached a flow")
		return verqisDatagram{}
	}
}

func (f *verqisFlows) none(t *testing.T) {
	t.Helper()
	select {
	case datagram := <-f.received:
		t.Fatalf("%q to %v reached a flow", datagram.payload, datagram.target)
	case <-time.After(200 * time.Millisecond):
	}
}

func verqisHandler(t *testing.T, exitOf func(source, target net.Destination) string) (*udpConnectionHandler, *verqisFlows) {
	flows := &verqisFlows{received: make(chan verqisDatagram, 8192)}
	handler := newUdpConnectionHandler(func(conn net.Conn, dest net.Destination) {
		defer conn.Close()
		flows.mu.Lock()
		flows.flows = append(flows.flows, conn)
		flows.firsts = append(flows.firsts, dest)
		flows.mu.Unlock()
		reader := conn.(buf.Reader)
		for {
			mb, err := reader.ReadMultiBuffer()
			if err != nil {
				return
			}
			for _, b := range mb {
				flows.received <- verqisDatagram{flow: conn, payload: string(b.Bytes()), target: *b.UDP}
				b.Release()
			}
		}
	}, func([]byte, net.Destination, net.Destination) error { return nil })
	handler.exitOf = exitOf
	t.Cleanup(handler.closeAll)
	return handler, flows
}

func verqisGate(t *testing.T, gate Admit) {
	SetAdmit(gate)
	t.Cleanup(func() { SetAdmit(nil) })
}

var (
	verqisSource   = net.UDPDestination(net.IPAddress([]byte{10, 255, 0, 2}), 40000)
	verqisTunneled = net.UDPDestination(net.IPAddress([]byte{203, 0, 113, 7}), 3478)
	verqisDirect   = net.UDPDestination(net.IPAddress([]byte{198, 51, 100, 9}), 3478)
)

func verqisExits(exits map[net.Destination]string) func(source, target net.Destination) string {
	return func(_, target net.Destination) string { return exits[target] }
}

func TestVerqisUDPTargetsOnTwoExitsGetAFlowEach(t *testing.T) {
	handler, flows := verqisHandler(t, verqisExits(map[net.Destination]string{
		verqisTunneled: "proxy",
		verqisDirect:   "direct",
	}))
	for _, datagram := range []struct {
		target  net.Destination
		payload string
	}{{verqisDirect, "d1"}, {verqisTunneled, "t1"}, {verqisDirect, "d2"}, {verqisTunneled, "t2"}} {
		handler.HandlePacket(verqisSource, datagram.target, buf.FromBytes([]byte(datagram.payload)))
	}
	byFlow := map[net.Conn][]string{}
	for range 4 {
		datagram := flows.next(t)
		byFlow[datagram.flow] = append(byFlow[datagram.flow], datagram.payload)
	}
	if flows.count() != 2 || len(byFlow) != 2 {
		t.Fatalf("two exits made %d flows", flows.count())
	}
	flows.mu.Lock()
	defer flows.mu.Unlock()
	for i, flow := range flows.flows {
		want := map[net.Destination][]string{verqisDirect: {"d1", "d2"}, verqisTunneled: {"t1", "t2"}}[flows.firsts[i]]
		if got := byFlow[flow]; len(got) != 2 || got[0] != want[0] || got[1] != want[1] {
			t.Fatalf("the flow dispatched to %v carried %v, want %v", flows.firsts[i], got, want)
		}
	}
}

func TestVerqisUDPTargetsOnOneExitShareAFlow(t *testing.T) {
	other := net.UDPDestination(net.IPAddress([]byte{203, 0, 113, 8}), 19302)
	handler, flows := verqisHandler(t, verqisExits(map[net.Destination]string{
		verqisTunneled: "proxy",
		other:          "proxy",
	}))
	handler.HandlePacket(verqisSource, verqisTunneled, buf.FromBytes([]byte("1")))
	handler.HandlePacket(verqisSource, other, buf.FromBytes([]byte("2")))
	first, second := flows.next(t), flows.next(t)
	if flows.count() != 1 || first.flow != second.flow {
		t.Fatalf("one exit made %d flows", flows.count())
	}
	if second.target != other || first.flow.RemoteAddr().String() != verqisSource.NetAddr() {
		t.Fatalf("the shared flow lost the target %v or the source %v", second.target, first.flow.RemoteAddr())
	}
}

func TestVerqisUDPRefusedSourceStaysSilentOnEveryExit(t *testing.T) {
	var asked atomic.Int32
	verqisGate(t, func(string, net.Destination, net.Destination, bool) Admission {
		asked.Add(1)
		return Refused
	})
	handler, flows := verqisHandler(t, verqisExits(map[net.Destination]string{
		verqisTunneled: "proxy",
		verqisDirect:   "direct",
	}))
	handler.HandlePacket(verqisSource, verqisTunneled, buf.FromBytes([]byte("t1")))
	handler.HandlePacket(verqisSource, verqisDirect, buf.FromBytes([]byte("d1")))
	handler.HandlePacket(verqisSource, verqisTunneled, buf.FromBytes([]byte("t2")))
	flows.none(t)
	if flows.count() != 0 || asked.Load() != 1 {
		t.Fatalf("a refused source opened %d flows and was asked %d times", flows.count(), asked.Load())
	}
}

func TestVerqisUDPRefusedTargetIsDroppedAlone(t *testing.T) {
	asked := map[net.Destination]int{}
	var mu sync.Mutex
	verqisGate(t, func(_ string, _ net.Destination, target net.Destination, _ bool) Admission {
		mu.Lock()
		defer mu.Unlock()
		asked[target]++
		if target == verqisDirect {
			return Refused
		}
		return Admitted
	})
	handler, flows := verqisHandler(t, verqisExits(map[net.Destination]string{
		verqisTunneled: "proxy",
		verqisDirect:   "direct",
	}))
	for _, payload := range []string{"t1", "d1", "d2", "t2"} {
		target := verqisTunneled
		if payload[0] == 'd' {
			target = verqisDirect
		}
		handler.HandlePacket(verqisSource, target, buf.FromBytes([]byte(payload)))
	}
	if got := flows.next(t).payload + flows.next(t).payload; got != "t1t2" {
		t.Fatalf("the admitted target got %q", got)
	}
	flows.none(t)
	mu.Lock()
	defer mu.Unlock()
	if flows.count() != 1 || asked[verqisTunneled] != 1 || asked[verqisDirect] != 1 {
		t.Fatalf("%d flows, asked %v", flows.count(), asked)
	}
}

func TestVerqisUDPRouterIsAskedOncePerTargetWithinTheBound(t *testing.T) {
	var mu sync.Mutex
	asked := map[net.Destination]int{}
	handler, flows := verqisHandler(t, func(_, target net.Destination) string {
		mu.Lock()
		defer mu.Unlock()
		asked[target]++
		return "proxy"
	})
	send := func(target net.Destination) {
		handler.HandlePacket(verqisSource, target, buf.FromBytes([]byte("x")))
		flows.next(t)
	}
	target := func(i int) net.Destination {
		return net.UDPDestination(net.IPAddress([]byte{10, 1, byte(i >> 8), byte(i)}), 53)
	}
	send(verqisTunneled)
	send(target(0))
	send(target(0))
	mu.Lock()
	once := asked[target(0)]
	mu.Unlock()
	if once != 1 {
		t.Fatalf("a target seen twice was routed %d times", once)
	}
	for i := 1; i < udpTargetLimit; i++ {
		send(target(i))
	}
	send(target(0))
	send(verqisTunneled)
	mu.Lock()
	defer mu.Unlock()
	if asked[target(0)] != 2 || asked[verqisTunneled] != 1 {
		t.Fatalf("past the bound the targets were routed %d and %d times, want 2 and 1", asked[target(0)], asked[verqisTunneled])
	}
	if flows.count() != 1 {
		t.Fatalf("one exit made %d flows", flows.count())
	}
}

func TestVerqisUDPSourceEndsWithItsLastFlow(t *testing.T) {
	handler, flows := verqisHandler(t, verqisExits(map[net.Destination]string{
		verqisTunneled: "proxy",
		verqisDirect:   "direct",
	}))
	handler.HandlePacket(verqisSource, verqisTunneled, buf.FromBytes([]byte("t")))
	handler.HandlePacket(verqisSource, verqisDirect, buf.FromBytes([]byte("d")))
	first, second := flows.next(t), flows.next(t)
	sources := func() int {
		handler.RLock()
		defer handler.RUnlock()
		return len(handler.udpConns)
	}
	first.flow.Close()
	if sources() != 1 {
		t.Fatal("the source ended with a flow still open")
	}
	second.flow.Close()
	if sources() != 0 {
		t.Fatal("the source outlived its flows")
	}
	handler.HandlePacket(verqisSource, verqisDirect, buf.FromBytes([]byte("again")))
	if again := flows.next(t); again.flow == second.flow || flows.count() != 3 {
		t.Fatal("a datagram after the source ended rode a closed flow")
	}
}

func TestVerqisUDPCloseAllEndsEveryExit(t *testing.T) {
	handler, flows := verqisHandler(t, verqisExits(map[net.Destination]string{
		verqisTunneled: "proxy",
		verqisDirect:   "direct",
	}))
	handler.HandlePacket(verqisSource, verqisTunneled, buf.FromBytes([]byte("t")))
	handler.HandlePacket(verqisSource, verqisDirect, buf.FromBytes([]byte("d")))
	first, second := flows.next(t), flows.next(t)
	handler.closeAll()
	for _, flow := range []net.Conn{first.flow, second.flow} {
		read := make(chan error, 1)
		go func() {
			_, err := flow.Read(make([]byte, 16))
			read <- err
		}()
		select {
		case err := <-read:
			if err == nil {
				t.Fatal("a flow still read after closeAll")
			}
		case <-time.After(2 * time.Second):
			t.Fatal("a flow still open after closeAll")
		}
	}
}

type verqisRouter struct {
	seen []routing.Context
	tags map[string]string
	rule string
}

func (r *verqisRouter) PickRoute(ctx routing.Context) (routing.Route, error) {
	r.seen = append(r.seen, ctx)
	key := ctx.GetTargetDomain()
	if key == "" {
		key = ctx.GetTargetIPs()[0].String()
	}
	if tag, ok := r.tags[key]; ok {
		return &verqisRoute{Context: ctx, tag: tag, rule: r.rule}, nil
	}
	return nil, common.ErrNoClue
}

type verqisRoute struct {
	routing.Context
	tag  string
	rule string
}

func (*verqisRoute) GetOutboundGroupTags() []string { return nil }
func (r *verqisRoute) GetOutboundTag() string       { return r.tag }
func (r *verqisRoute) GetRuleTag() string           { return r.rule }

type verqisOutbounds struct{ outbound.Manager }

func (verqisOutbounds) GetDefaultHandler() outbound.Handler { return verqisDefault{} }

type verqisDefault struct{ outbound.Handler }

func (verqisDefault) Tag() string { return "default" }

type verqisFakeDNS struct{ dns.FakeDNSEngineRev0 }

func (verqisFakeDNS) IsIPInIPPool(ip net.Address) bool {
	return ip.Family().IsIP() && ip.IP()[0] == 198 && ip.IP()[1] == 18
}

func (verqisFakeDNS) GetDomainFromFakeDNS(ip net.Address) string {
	if ip.String() == "198.18.0.5" {
		return "ruled.example"
	}
	return ""
}

func TestVerqisUDPRoutingAsksAsTheDispatcherWould(t *testing.T) {
	router := &verqisRouter{tags: map[string]string{"ruled.example": "direct", "203.0.113.7": "proxy"}}
	r := &udpRouting{
		handler: &Handler{
			ctx:    context.Background(),
			tag:    "tun-in",
			config: &Config{},
			sniffingRequest: session.SniffingRequest{
				Enabled:                        true,
				RouteOnly:                      true,
				OverrideDestinationForProtocol: []string{"http", "tls", "quic", "fakedns"},
			},
		},
		router:    router,
		outbounds: verqisOutbounds{},
		fake:      verqisFakeDNS{},
	}
	fake := net.UDPDestination(net.ParseAddress("198.18.0.5"), 443)
	unknownFake := net.UDPDestination(net.ParseAddress("198.18.0.6"), 443)
	for _, c := range []struct {
		target net.Destination
		exit   string
	}{{verqisTunneled, "proxy"}, {fake, "direct"}, {unknownFake, "default"}, {verqisDirect, "default"}} {
		if got := r.exit(verqisSource, c.target); got != c.exit {
			t.Fatalf("%v went to %q, want %q", c.target, got, c.exit)
		}
	}
	ctx := router.seen[0]
	if ctx.GetInboundTag() != "tun-in" || ctx.GetSourcePort() != verqisSource.Port || ctx.GetNetwork() != net.Network_UDP {
		t.Fatalf("the router saw inbound %q, port %v, network %v", ctx.GetInboundTag(), ctx.GetSourcePort(), ctx.GetNetwork())
	}

	r.handler.sniffingRequest.OverrideDestinationForProtocol = []string{"http", "tls", "quic"}
	if got := r.exit(verqisSource, fake); got != "default" {
		t.Fatalf("without the fakedns sniffer a pooled address went to %q", got)
	}
}

// verqisKeptOff is the gate of a session whose every app is kept off the network.
func verqisKeptOff(_ string, _, _ net.Destination, local bool) Admission {
	if local {
		return AdmittedLocally
	}
	return Refused
}

func TestVerqisAnAppKeptOffTheNetworkIsHeldToTheLocalExit(t *testing.T) {
	verqisGate(t, verqisKeptOff)
	beside := net.UDPDestination(net.IPAddress([]byte{192, 168, 1, 1}), 5000)
	resolver := net.UDPDestination(net.IPAddress([]byte{192, 168, 1, 1}), 53)
	handler, flows := verqisHandler(t, verqisExits(map[net.Destination]string{
		verqisTunneled: "proxy",
		beside:         "direct",
		resolver:       "direct",
	}))
	handler.localExitOf = verqisExits(map[net.Destination]string{beside: "direct", resolver: "direct"})

	handler.HandlePacket(verqisSource, beside, buf.FromBytes([]byte("b1")))
	handler.HandlePacket(verqisSource, verqisTunneled, buf.FromBytes([]byte("t1")))
	handler.HandlePacket(verqisSource, resolver, buf.FromBytes([]byte("r1")))
	handler.HandlePacket(verqisSource, beside, buf.FromBytes([]byte("b2")))

	first, second := flows.next(t), flows.next(t)
	if first.payload+second.payload != "b1b2" || first.flow != second.flow {
		t.Fatalf("the device beside got %q and %q", first.payload, second.payload)
	}
	flows.none(t)
	if tag := session.GetForcedOutboundTagFromContext(holdToExit(context.Background(), first.flow)); tag != "direct" {
		t.Fatalf("the flow is held to %q", tag)
	}

	stream := &tcpConn{heldTo: "direct"}
	if tag := session.GetForcedOutboundTagFromContext(holdToExit(context.Background(), stream)); tag != "direct" {
		t.Fatalf("a stream is held to %q", tag)
	}
	if tag := session.GetForcedOutboundTagFromContext(holdToExit(context.Background(), &tcpConn{})); tag != "" {
		t.Fatalf("a stream of any other app is held to %q", tag)
	}
}

func TestVerqisOnlyTheRulesOfTheLANBypassMakeATargetLocal(t *testing.T) {
	beside := net.TCPDestination(net.IPAddress([]byte{192, 168, 1, 1}), 443)
	for rule, want := range map[string]string{
		"amnezia:local":                  "direct",
		"amnezia:local:bypass:connected": "direct",
		"amnezia:ip:bypass":              "",
		"":                               "",
	} {
		r := &udpRouting{
			handler: &Handler{ctx: context.Background(), config: &Config{}},
			router:  &verqisRouter{tags: map[string]string{"192.168.1.1": "direct"}, rule: rule},
		}
		if got := r.localExit(verqisSource, beside); got != want {
			t.Errorf("routed by %q the target is local through %q, want %q", rule, got, want)
		}
	}
}
