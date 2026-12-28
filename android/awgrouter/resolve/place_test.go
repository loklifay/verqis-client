package resolve

import (
	"bytes"
	"context"
	"errors"
	"net"
	"net/netip"
	"slices"
	"testing"

	"golang.org/x/net/dns/dnsmessage"

	"verqis.local/netkit/dnsrecord"
	"verqis.local/netkit/dnswire"
)

var (
	configured    = netip.MustParseAddrPort("1.1.1.1:53")
	homeResolver  = netip.MustParseAddr("192.168.1.1")
	otherResolver = netip.MustParseAddr("192.168.1.2")
)

// placing builds a resolver whose every upstream answers, asks at [place] and stands on what [network] names.
func placing(t *testing.T, log *dialLog, place Place, network func() *Network) *Resolver {
	t.Helper()
	dialing := func(way string) Dial {
		return func(_ context.Context, network string, address netip.AddrPort) (net.Conn, error) {
			log.note(way, address)
			return &stub{framed: network == "tcp", reply: func(asked []byte) []byte {
				header, question, err := questionOf(asked)
				if err != nil {
					return nil
				}
				return answer(t, question.Name.String(), header.ID, "198.51.100.7")
			}}, nil
		}
	}
	resolver, err := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{configured},
		Tunnel:    dialing("tunnel"),
		Bypass:    dialing("past"),
		Local:     netip.MustParsePrefix("192.168.0.0/16").Contains,
		Place:     func(string) Place { return place },
		Network:   network,
	})
	if err != nil {
		t.Fatal(err)
	}
	return resolver
}

func standing(network *Network) func() *Network { return func() *Network { return network } }

func forecast(resolver *Resolver, name string) string {
	by, address, _ := resolver.Forecast(name)
	if address.IsValid() {
		return string(by) + " " + address.String()
	}
	return string(by)
}

func TestANameIsAskedWhereItIsPlaced(t *testing.T) {
	home := NewNetwork([]netip.Addr{homeResolver})
	public := NewNetwork([]netip.Addr{netip.MustParseAddr("8.8.8.8")})
	far := netip.MustParseAddr("10.0.0.53")

	for _, test := range []struct {
		about   string
		place   Place
		network *Network
		dialed  []string
		code    dnsmessage.RCode
		told    string
	}{
		{"the config's", Place{}, home, []string{"tunnel 1.1.1.1:53"}, dnsmessage.RCodeSuccess, "session"},
		{"the network's", Place{Where: AtNetwork}, home, []string{"past 192.168.1.1:53"}, dnsmessage.RCodeSuccess, "network 192.168.1.1"},
		{"a network without one", Place{Where: AtNetwork}, NewNetwork(nil), []string{"tunnel 1.1.1.1:53"}, dnsmessage.RCodeSuccess, "session"},
		{"no network yet", Place{Where: AtNetwork}, nil, []string{"tunnel 1.1.1.1:53"}, dnsmessage.RCodeSuccess, "session"},
		{"the network's alone", Place{Where: AtNetworkOnly}, public, []string{"past 8.8.8.8:53"}, dnsmessage.RCodeSuccess, "network 8.8.8.8"},
		{"the network's alone without one", Place{Where: AtNetworkOnly}, nil, nil, dnsmessage.RCodeServerFailure, "none"},
		{"a local zone", Place{Where: AtLocalZone}, home, []string{"past 192.168.1.1:53"}, dnsmessage.RCodeSuccess, "network 192.168.1.1"},
		{"a local zone at a public resolver", Place{Where: AtLocalZone}, public, nil, dnsmessage.RCodeNameError, "none"},
		{"a named one", Place{Where: AtNamed, Resolver: far}, home, []string{"tunnel 10.0.0.53:53"}, dnsmessage.RCodeSuccess, "named 10.0.0.53"},
		{"a named one past", Place{Where: AtNamed, Resolver: far, Direct: true}, home, []string{"past 10.0.0.53:53"}, dnsmessage.RCodeSuccess, "named 10.0.0.53"},
		{"a named one at home", Place{Where: AtNamed, Resolver: otherResolver}, home, []string{"past 192.168.1.2:53"}, dnsmessage.RCodeSuccess, "named 192.168.1.2"},
	} {
		var log dialLog
		resolver := placing(t, &log, test.place, standing(test.network))

		if told := forecast(resolver, "nas.example"); told != test.told {
			t.Errorf("%s: forecast %q, want %q", test.about, told, test.told)
		}
		if dialed := log.take(); len(dialed) != 0 {
			t.Errorf("%s: the forecast dialed %v", test.about, dialed)
		}
		header, err := headerOf(resolver.Exchange(context.Background(), "udp", query(t, "nas.example.", 7)))
		if err != nil || header.RCode != test.code {
			t.Errorf("%s: answered %v %v, want %v", test.about, header.RCode, err, test.code)
		}
		if dialed := log.take(); !slices.Equal(dialed, test.dialed) {
			t.Errorf("%s: dialed %v, want %v", test.about, dialed, test.dialed)
		}
	}
}

func TestAForecastKeepsToTheTunnelWhatIsNeverAskedPastIt(t *testing.T) {
	var log dialLog
	home := standing(NewNetwork([]netip.Addr{homeResolver}))
	closed := placing(t, &log, Place{Where: AtNetwork}, home)
	closed.bypass = nil
	open := placing(t, &log, Place{Where: AtNetwork}, home)
	open.open = dnswire.NewInTheOpen([]string{"zone.example"})
	untunnelled := placing(t, &log, Place{}, home)
	untunnelled.tunnel = nil

	for _, test := range []struct {
		about    string
		resolver *Resolver
		name     string
		told     string
	}{
		{"no way past the tunnel", closed, "nas.example", "tunnel"},
		{"a zone only the tunnel knows", open, "nas.zone.example", "tunnel"},
		{"a session with no tunnel", untunnelled, "nas.example", ""},
		{"the canary", open, "use-application-dns.net", ""},
		{"no name", open, "", ""},
	} {
		if told := forecast(test.resolver, test.name); told != test.told {
			t.Errorf("%s: forecast %q, want %q", test.about, told, test.told)
		}
	}
}

func TestANameOfTheNetworkIsAskedNowhereWithoutAWayPastTheTunnel(t *testing.T) {
	var log dialLog
	resolver := placing(t, &log, Place{Where: AtNetworkOnly}, standing(NewNetwork([]netip.Addr{homeResolver})))
	resolver.bypass = nil

	header, _ := headerOf(resolver.Exchange(context.Background(), "udp", query(t, "nas.example.", 7)))
	if dialed := log.take(); len(dialed) != 0 || header.RCode != dnsmessage.RCodeServerFailure {
		t.Errorf("dialed %v and answered %v, want nobody asked and a server failure", dialed, header.RCode)
	}
}

func TestAnAnswerOfANetworkLeftMeanwhileIsAskedForOnTheNewOne(t *testing.T) {
	first, second := NewNetwork([]netip.Addr{homeResolver}), NewNetwork([]netip.Addr{otherResolver})
	reads, generation := 0, 0
	var learned []int
	var log dialLog
	resolver := placing(t, &log, Place{Where: AtNetwork}, func() *Network {
		reads++
		if reads == 1 {
			return first
		}
		generation = 1
		return second
	})
	resolver.observe = func() func([]byte) {
		asked := generation
		return func([]byte) { learned = append(learned, asked) }
	}

	if resolver.Exchange(context.Background(), "udp", query(t, "nas.example.", 7)) == nil {
		t.Fatal("the name was not answered")
	}
	if dialed := log.take(); !slices.Equal(dialed, []string{"past 192.168.1.1:53", "past 192.168.1.2:53"}) {
		t.Errorf("dialed %v, want the new network's resolver after the old one's", dialed)
	}
	if !slices.Equal(learned, []int{1}) {
		t.Errorf("learned from answers of networks %v, want the new one's alone", learned)
	}
}

func TestANamedResolverThatDoesNotAnswerIsNotReplaced(t *testing.T) {
	var log dialLog
	resolver := placing(t, &log, Place{Where: AtNamed, Resolver: netip.MustParseAddr("10.0.0.53")}, nil)
	resolver.tunnel = func(_ context.Context, _ string, address netip.AddrPort) (net.Conn, error) {
		log.note("tunnel", address)
		return nil, errors.New("the named resolver is unreachable")
	}

	header, _ := headerOf(resolver.Exchange(context.Background(), "udp", query(t, "git.example.", 7)))
	if dialed := log.take(); !slices.Equal(dialed, []string{"tunnel 10.0.0.53:53"}) || header.RCode != dnsmessage.RCodeServerFailure {
		t.Errorf("dialed %v and answered %v, want the named one alone and a server failure", dialed, header.RCode)
	}
}

func TestANameKeptToIPv4IsAnsweredWithoutAskingForIPv6(t *testing.T) {
	var log dialLog
	resolver := placing(t, &log, Place{}, nil)
	resolver.onlyIPv4 = func(name string) bool { return name == "inside.example." }

	asked := func(name string) []byte {
		ipv4 := query(t, name, 7)
		return bytes.Replace(ipv4, []byte{0, byte(dnsmessage.TypeA), 0, 1}, []byte{0, byte(dnsmessage.TypeAAAA), 0, 1}, 1)
	}
	header, err := headerOf(resolver.Exchange(context.Background(), "udp", asked("inside.example.")))
	if err != nil || header.RCode != dnsmessage.RCodeSuccess {
		t.Errorf("answered %v %v, want an empty success", header.RCode, err)
	}
	if dialed := log.take(); len(dialed) != 0 {
		t.Errorf("dialed %v for a question answered here", dialed)
	}
	resolver.Exchange(context.Background(), "udp", asked("other.example."))
	if dialed := log.take(); len(dialed) == 0 {
		t.Error("a name no rule keeps was not asked upstream")
	}
}

func TestARecordGivesNoIPv6AddressToANameKeptToIPv4(t *testing.T) {
	for _, test := range []struct {
		kept bool
		kind dnsmessage.Type
		want string
	}{
		{true, dnsmessage.TypeA, "192.0.2.40"},
		{true, dnsmessage.TypeAAAA, ""},
		{false, dnsmessage.TypeAAAA, "2001:db8::40"},
	} {
		var log dialLog
		resolver := placing(t, &log, Place{}, nil)
		resolver.onlyIPv4 = func(string) bool { return test.kept }
		resolver.records = dnsrecord.New([]dnsrecord.Record{{Name: "stand.example", IPv4: "192.0.2.40", IPv6: "2001:db8::40"}})

		asked, err := Query("stand.example", test.kind)
		if err != nil {
			t.Fatal(err)
		}
		answer := resolver.Exchange(context.Background(), "udp", asked)
		header, err := headerOf(answer)
		if err != nil || header.RCode != dnsmessage.RCodeSuccess {
			t.Errorf("%v kept %v: answered %v %v, want a success", test.kind, test.kept, header.RCode, err)
		}
		got := ""
		if _, records := Records(answer); len(records) > 0 {
			got = records[0].Address.String()
		}
		if got != test.want {
			t.Errorf("%v kept %v: answered %q, want %q", test.kind, test.kept, got, test.want)
		}
		if dialed := log.take(); len(dialed) != 0 {
			t.Errorf("%v kept %v: dialed %v for a name answered here", test.kind, test.kept, dialed)
		}
	}
}

func TestAnHTTPSQuestionAboutAPortFollowsTheRulesOfItsSite(t *testing.T) {
	const asked = "_8443._https.api.example."
	replied := httpsAnswer(t, asked, 5, []dnsmessage.SVCParam{
		{Key: dnsmessage.SVCParamIPv4Hint, Value: []byte{198, 51, 100, 7}},
		{Key: dnsmessage.SVCParamECH, Value: echConfigs("cloudflare-ech.com")},
		{Key: dnsmessage.SVCParamIPv6Hint, Value: bytes.Repeat([]byte{0x20}, 16)},
	})
	upstream := &stub{reply: func([]byte) []byte { return replied }}
	resolver, _ := forwarder(t, upstream)
	var placed []string
	resolver.place = func(name string) Place {
		placed = append(placed, name)
		return Place{}
	}
	resolver.onlyIPv4 = func(name string) bool { return name == "api.example." }
	resolver.exposed = func(name string, _ []netip.Addr) bool { return name == "api.example" }

	query := httpsQuery(t, asked, 5)
	params := paramsOf(t, resolver.Exchange(context.Background(), "udp", query))

	if len(params) != 1 || params[0].Key != dnsmessage.SVCParamIPv4Hint {
		t.Errorf("params = %v, want the IPv4 hint alone", params)
	}
	if !slices.Equal(placed, []string{"api.example."}) {
		t.Errorf("placed by %v, want the site", placed)
	}
	if questions := upstream.questions(); len(questions) != 1 || !bytes.Equal(questions[0], query) {
		t.Errorf("the query went up changed: %v", questions)
	}
}
