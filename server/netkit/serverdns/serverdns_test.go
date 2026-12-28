package serverdns

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"slices"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"

	"verqis.local/netkit/doh"
)

// answer builds the response a resolver that knows [records] would give.
func answer(t *testing.T, query []byte, records map[string][]netip.Addr, missing bool) []byte {
	t.Helper()
	var parser dnsmessage.Parser
	header, err := parser.Start(query)
	if err != nil {
		t.Fatal(err)
	}
	question, err := parser.Question()
	if err != nil {
		t.Fatal(err)
	}
	header.Response = true
	if missing {
		header.RCode = dnsmessage.RCodeNameError
	}
	builder := dnsmessage.NewBuilder(nil, header)
	_ = builder.StartQuestions()
	_ = builder.Question(question)
	_ = builder.StartAnswers()
	for _, address := range records[question.Name.String()] {
		resource := dnsmessage.ResourceHeader{Name: question.Name, Class: dnsmessage.ClassINET, TTL: 60}
		switch {
		case question.Type == dnsmessage.TypeA && address.Is4():
			_ = builder.AResource(resource, dnsmessage.AResource{A: address.As4()})
		case question.Type == dnsmessage.TypeAAAA && address.Is6():
			_ = builder.AAAAResource(resource, dnsmessage.AAAAResource{AAAA: address.As16()})
		}
	}
	response, err := builder.Finish()
	if err != nil {
		t.Fatal(err)
	}
	return response
}

type stand struct {
	https, tls Upstream
	roots      *x509.CertPool
	asked      atomic.Int32
	// silent is the type of question the stand never answers, zero for none.
	silent atomic.Uint32
	// late is the type of question answered only after [lateness], zero for none.
	late atomic.Uint32
}

// lateness is past the wait the other family gets once one answered.
const lateness = otherFamilyWait + 400*time.Millisecond

func (s *stand) ignores(query []byte) bool {
	return asks(query) == s.silent.Load()
}

func (s *stand) delays(query []byte) bool {
	return asks(query) == s.late.Load()
}

func asks(query []byte) uint32 {
	var parser dnsmessage.Parser
	if _, err := parser.Start(query); err != nil {
		return 0
	}
	question, err := parser.Question()
	if err != nil {
		return 0
	}
	return uint32(question.Type)
}

func serve(t *testing.T, records map[string][]netip.Addr, missing bool) *stand {
	t.Helper()
	s := &stand{}
	server := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, request *http.Request) {
		s.asked.Add(1)
		if request.URL.Path != doh.Path {
			http.NotFound(w, request)
			return
		}
		query, _ := io.ReadAll(request.Body)
		if s.ignores(query) {
			<-request.Context().Done()
			return
		}
		if s.delays(query) {
			select {
			case <-request.Context().Done():
				return
			case <-time.After(lateness):
			}
		}
		w.Header().Set("Content-Type", doh.MediaType)
		_, _ = w.Write(answer(t, query, records, missing))
	}))
	server.StartTLS()
	t.Cleanup(server.Close)
	s.roots = x509.NewCertPool()
	s.roots.AddCert(server.Certificate())
	s.https = Upstream{Kind: HTTPS, Address: netip.MustParseAddrPort(server.Listener.Addr().String())}

	listener, err := tls.Listen("tcp", "127.0.0.1:0", server.TLS)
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
			go func() {
				defer connection.Close()
				s.asked.Add(1)
				var length [2]byte
				if _, err := io.ReadFull(connection, length[:]); err != nil {
					return
				}
				query := make([]byte, binary.BigEndian.Uint16(length[:]))
				if _, err := io.ReadFull(connection, query); err != nil {
					return
				}
				if s.ignores(query) {
					_, _ = io.Copy(io.Discard, connection)
					return
				}
				if s.delays(query) {
					time.Sleep(lateness)
				}
				response := answer(t, query, records, missing)
				_, _ = connection.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(response))), response...))
			}()
		}
	}()
	s.tls = Upstream{Kind: TLS, Address: netip.MustParseAddrPort(listener.Addr().String())}
	return s
}

func dial(ctx context.Context, network string, address netip.AddrPort) (net.Conn, error) {
	var dialer net.Dialer
	return dialer.DialContext(ctx, network, address.String())
}

var dead = Upstream{Kind: TLS, Address: netip.MustParseAddrPort("192.0.2.1:853")}

func refusing(_ context.Context, _ string, address netip.AddrPort) (net.Conn, error) {
	return nil, errors.New("refused " + address.String())
}

var server = map[string][]netip.Addr{"vpn.example.": {netip.MustParseAddr("203.0.113.7")}}

func TestTheNameIsAskedOverHTTPS(t *testing.T) {
	s := serve(t, server, false)
	r := &Resolver{Upstreams: []Upstream{s.https}, Dial: dial, roots: s.roots}

	got, err := r.Lookup(context.Background(), "vpn.example")
	if err != nil {
		t.Fatal(err)
	}
	if len(got.Addresses) != 1 || got.Addresses[0] != server["vpn.example."][0] || got.By != s.https.String() {
		t.Fatalf("got %+v", got)
	}
}

func TestTheNameIsAskedOverTLS(t *testing.T) {
	s := serve(t, server, false)
	r := &Resolver{Upstreams: []Upstream{s.tls}, Dial: dial, roots: s.roots}

	got, err := r.Lookup(context.Background(), "vpn.example")
	if err != nil {
		t.Fatal(err)
	}
	if got.Addresses[0] != server["vpn.example."][0] || got.By != s.tls.String() {
		t.Fatalf("got %+v", got)
	}
}

func TestAnUpstreamThatCannotBeReachedGivesWayToTheNext(t *testing.T) {
	s := serve(t, server, false)
	r := &Resolver{
		Upstreams: []Upstream{dead, s.tls},
		Dial: func(ctx context.Context, network string, address netip.AddrPort) (net.Conn, error) {
			if address == dead.Address {
				return refusing(ctx, network, address)
			}
			return dial(ctx, network, address)
		},
		roots: s.roots,
	}

	got, err := r.Lookup(context.Background(), "vpn.example")
	if err != nil {
		t.Fatal(err)
	}
	if got.By != s.tls.String() {
		t.Fatalf("answered by %s", got.By)
	}
}

// A family the resolver never answers does not hold the other's address for the
// whole wait of the question, whichever of the two it is.
func TestAFamilyNobodyAnswersDoesNotHoldTheOther(t *testing.T) {
	for _, tc := range []struct {
		silent  dnsmessage.Type
		address netip.Addr
	}{
		{dnsmessage.TypeAAAA, netip.MustParseAddr("203.0.113.7")},
		{dnsmessage.TypeA, netip.MustParseAddr("2001:db8::7")},
	} {
		t.Run(tc.silent.String(), func(t *testing.T) {
			s := serve(t, map[string][]netip.Addr{"vpn.example.": {tc.address}}, false)
			s.silent.Store(uint32(tc.silent))
			for _, upstream := range []Upstream{s.https, s.tls} {
				r := &Resolver{Upstreams: []Upstream{upstream}, Dial: dial, roots: s.roots}

				started := time.Now()
				got, err := r.Lookup(context.Background(), "vpn.example")
				if err != nil || len(got.Addresses) != 1 || got.Addresses[0] != tc.address {
					t.Fatalf("%s: got %+v, %v", upstream, got, err)
				}
				if waited := time.Since(started); waited >= askTimeout/2 {
					t.Errorf("%s: the address waited %v for the silent family", upstream, waited)
				}
			}
		})
	}
}

var (
	serverV4 = netip.MustParseAddr("203.0.113.7")
	serverV6 = netip.MustParseAddr("2001:db8::7")
	dual     = map[string][]netip.Addr{"vpn.example.": {serverV4, serverV6}}
)

// An address of a family the network is known not to reach neither ends the
// question nor answers it: the family it has a way for is waited for.
func TestTheFamilyTheNetworkReachesIsWaitedFor(t *testing.T) {
	for _, tc := range []struct {
		name     string
		families Families
		late     dnsmessage.Type
		want     netip.Addr
	}{
		{"IPv4 only", Families{IPv4: true}, dnsmessage.TypeA, serverV4},
		{"IPv6 only", Families{IPv6: true}, dnsmessage.TypeAAAA, serverV6},
	} {
		t.Run(tc.name, func(t *testing.T) {
			s := serve(t, dual, false)
			s.late.Store(uint32(tc.late))
			for _, upstream := range []Upstream{s.https, s.tls} {
				r := &Resolver{
					Upstreams: []Upstream{upstream},
					Dial:      dial,
					Families:  func() Families { return tc.families },
					roots:     s.roots,
				}

				got, err := r.Lookup(context.Background(), "vpn.example")
				if err != nil || got.By != upstream.String() || !slices.Contains(got.Addresses, tc.want) {
					t.Fatalf("%s: got %+v, %v", upstream, got, err)
				}
			}
		})
	}
}

// With nothing known of the network, the second family still gets only the
// short wait, so a silent or slow one does not hold the first.
func TestUnknownFamiliesKeepTheShortWait(t *testing.T) {
	s := serve(t, dual, false)
	s.late.Store(uint32(dnsmessage.TypeA))
	for _, upstream := range []Upstream{s.https, s.tls} {
		r := &Resolver{Upstreams: []Upstream{upstream}, Dial: dial, roots: s.roots}

		started := time.Now()
		got, err := r.Lookup(context.Background(), "vpn.example")
		if err != nil || len(got.Addresses) != 1 || got.Addresses[0] != serverV6 {
			t.Fatalf("%s: got %+v, %v", upstream, got, err)
		}
		if waited := time.Since(started); waited >= lateness {
			t.Errorf("%s: the address waited %v for the late family", upstream, waited)
		}
	}
}

// Once the only family the network reaches answered, the other is not waited for.
func TestTheUnreachableFamilyIsNotWaitedFor(t *testing.T) {
	s := serve(t, dual, false)
	s.late.Store(uint32(dnsmessage.TypeAAAA))
	r := &Resolver{
		Upstreams: []Upstream{s.https},
		Dial:      dial,
		Families:  func() Families { return Families{IPv4: true} },
		roots:     s.roots,
	}

	started := time.Now()
	got, err := r.Lookup(context.Background(), "vpn.example")
	if err != nil || len(got.Addresses) != 1 || got.Addresses[0] != serverV4 {
		t.Fatalf("got %+v, %v", got, err)
	}
	if waited := time.Since(started); waited >= otherFamilyWait {
		t.Errorf("the address waited %v for a family the network does not reach", waited)
	}
}

func TestOnlyAnUnreachableFamilyIsNoAnswer(t *testing.T) {
	s := serve(t, map[string][]netip.Addr{"vpn.example.": {serverV6}}, false)
	fallback := netip.MustParseAddr("198.51.100.1")
	r := &Resolver{
		Upstreams: []Upstream{s.https},
		Dial:      dial,
		System:    func(context.Context, string) ([]netip.Addr, error) { return []netip.Addr{fallback}, nil },
		Families:  func() Families { return Families{IPv4: true} },
		Rounds:    1,
		roots:     s.roots,
	}

	got, err := r.Lookup(context.Background(), "vpn.example")
	if err != nil || got.By != SystemSource || got.Addresses[0] != fallback {
		t.Fatalf("got %+v, %v", got, err)
	}
}

// net/http detaches a dial from the request that started it.
func TestAnUpstreamGivenUpOnIsLetGoOf(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	heard, ended := make(chan struct{}, 1), make(chan struct{}, 1)
	go func() {
		for {
			connection, err := listener.Accept()
			if err != nil {
				return
			}
			_, _ = connection.Read(make([]byte, 1))
			heard <- struct{}{}
			_, _ = io.Copy(io.Discard, connection)
			ended <- struct{}{}
		}
	}()
	hanging := func(ctx context.Context, _ string, _ netip.AddrPort) (net.Conn, error) {
		heard <- struct{}{}
		<-ctx.Done()
		ended <- struct{}{}
		return nil, ctx.Err()
	}
	address := netip.MustParseAddrPort(listener.Addr().String())
	for stage, dial := range map[string]Dial{"a dial": hanging, "a handshake": dial} {
		for _, kind := range []Kind{HTTPS, TLS} {
			r := &Resolver{Upstreams: []Upstream{{Kind: kind, Address: address}}, Dial: dial}
			ctx, cancel := context.WithCancel(context.Background())
			answered := make(chan error, 1)
			go func() {
				_, err := r.askFamily(ctx, r.Upstreams[0], "vpn.example", dnsmessage.TypeA)
				answered <- err
			}()
			<-heard
			cancel()

			if err := <-answered; err == nil {
				t.Errorf("%s over %v gave an answer", stage, kind)
			}
			select {
			case <-ended:
			case <-time.After(5 * time.Second):
				t.Fatalf("%s over %v outlived its question", stage, kind)
			}
		}
	}
}

func TestACertificateWithoutTheAddressIsNotBelieved(t *testing.T) {
	s := serve(t, server, false)
	r := &Resolver{Upstreams: []Upstream{s.tls}, Dial: dial, Rounds: 1}

	if _, err := r.Lookup(context.Background(), "vpn.example"); err == nil {
		t.Fatal("a resolver nobody vouches for answered")
	}
}

func TestANameOnlyTheNetworkKnowsIsLeftToIt(t *testing.T) {
	s := serve(t, server, true)
	home := netip.MustParseAddr("192.168.1.10")
	r := &Resolver{
		Upstreams: []Upstream{s.https},
		Dial:      dial,
		System:    func(context.Context, string) ([]netip.Addr, error) { return []netip.Addr{home}, nil },
		roots:     s.roots,
	}

	got, err := r.Lookup(context.Background(), "vpn.home")
	if err != nil || got.By != SystemSource || got.Addresses[0] != home {
		t.Fatalf("got %+v, %v", got, err)
	}
	// One round only: the resolver's word on the name stands.
	if asked := s.asked.Load(); asked != 2 {
		t.Fatalf("asked %d times", asked)
	}
}

func TestAMissingNameIsReportedWithoutTheNetwork(t *testing.T) {
	s := serve(t, server, true)
	r := &Resolver{Upstreams: []Upstream{s.https}, Dial: dial, roots: s.roots}

	if _, err := r.Lookup(context.Background(), "vpn.example"); !errors.Is(err, ErrNoSuchName) {
		t.Fatalf("got %v", err)
	}
}

func TestTheSystemIsAskedOnlyAfterEveryRound(t *testing.T) {
	var dials atomic.Int32
	poisoned := netip.MustParseAddr("198.51.100.1")
	r := &Resolver{
		Upstreams: []Upstream{dead},
		Dial: func(ctx context.Context, network string, address netip.AddrPort) (net.Conn, error) {
			dials.Add(1)
			return refusing(ctx, network, address)
		},
		System: func(context.Context, string) ([]netip.Addr, error) { return []netip.Addr{poisoned}, nil },
		Rounds: 3,
		Wait:   time.Millisecond,
	}

	got, err := r.Lookup(context.Background(), "vpn.example")
	if err != nil {
		t.Fatal(err)
	}
	if got.By != SystemSource || got.Addresses[0] != poisoned {
		t.Fatalf("got %+v", got)
	}
	// Both families are asked of the one upstream in each round.
	if dials.Load() != 6 {
		t.Fatalf("%d dials", dials.Load())
	}
}

func TestARoundThatFailedIsTriedAgain(t *testing.T) {
	s := serve(t, server, false)
	var dials atomic.Int32
	r := &Resolver{
		Upstreams: []Upstream{s.https},
		Dial: func(ctx context.Context, network string, address netip.AddrPort) (net.Conn, error) {
			if dials.Add(1) <= 2 {
				return refusing(ctx, network, address)
			}
			return dial(ctx, network, address)
		},
		Wait:  time.Millisecond,
		roots: s.roots,
	}

	got, err := r.Lookup(context.Background(), "vpn.example")
	if err != nil {
		t.Fatal(err)
	}
	if got.By != s.https.String() {
		t.Fatalf("answered by %s", got.By)
	}
}

func TestAnAddressNeedsNoResolver(t *testing.T) {
	r := &Resolver{Upstreams: Builtin, Dial: refusing}

	for _, host := range []string{"203.0.113.7", "[2001:db8::7]", "::ffff:203.0.113.7"} {
		got, err := r.Lookup(context.Background(), host)
		if err != nil || len(got.Addresses) != 1 || got.Addresses[0].Is4In6() {
			t.Fatalf("%s: %+v %v", host, got, err)
		}
	}
}

func TestOnlyAnAddressNamesAResolver(t *testing.T) {
	for text, want := range map[string]string{
		"tls://8.8.8.8":                    "tls://8.8.8.8:853",
		"https://1.1.1.1/dns-query":        "https://1.1.1.1:443/dns-query",
		"https://1.1.1.1":                  "https://1.1.1.1:443/dns-query",
		"tls://[2606:4700:4700::1111]:854": "tls://[2606:4700:4700::1111]:854",
	} {
		got, err := ParseUpstream(text)
		if err != nil || got.String() != want {
			t.Fatalf("%s: %v %v", text, got, err)
		}
	}
	for _, text := range []string{
		"tls://dns.google",
		"https://dns.google/dns-query",
		"https://1.1.1.1/resolve",
		"quic://1.1.1.1",
		"udp://1.1.1.1",
		"tls://8.8.8.8:0",
		"https://1.1.1.1/dns-query?dns=x",
	} {
		if _, err := ParseUpstream(text); err == nil {
			t.Fatalf("%s was taken", text)
		}
	}
}

func TestNamedResolversComeBeforeTheBuiltInOnes(t *testing.T) {
	got, err := Upstreams([]string{"tls://9.9.9.9", "", "tls://dns.example", "https://1.1.1.1/dns-query"})
	if err == nil {
		t.Fatal("a resolver named by a name went unreported")
	}
	want := []string{
		"tls://9.9.9.9:853",
		"https://1.1.1.1:443/dns-query",
		"tls://8.8.8.8:853",
		"https://9.9.9.9:443/dns-query",
		"tls://94.140.14.140:853",
	}
	if len(got) != len(want) {
		t.Fatalf("got %v", got)
	}
	for i, upstream := range got {
		if upstream.String() != want[i] {
			t.Fatalf("%d: got %s, want %s", i, upstream, want[i])
		}
	}
}
