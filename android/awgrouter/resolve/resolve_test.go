package resolve

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/netip"
	"slices"
	"sync"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"golang.org/x/net/dns/dnsmessage"

	"verqis.local/netkit/dnsrecord"
	"verqis.local/netkit/dnswire"
	"verqis.local/netkit/exchange"
)

const upstreamAddress = "1.1.1.1:53"

// query is what a stub asks, built through the wire format.
func query(t *testing.T, name string, identifier uint16) []byte {
	t.Helper()

	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{
		ID:               identifier,
		RecursionDesired: true,
	})
	if err := builder.StartQuestions(); err != nil {
		t.Fatal(err)
	}
	err := builder.Question(dnsmessage.Question{
		Name:  dnsmessage.MustNewName(name),
		Type:  dnsmessage.TypeA,
		Class: dnsmessage.ClassINET,
	})
	if err != nil {
		t.Fatal(err)
	}
	message, err := builder.Finish()
	if err != nil {
		t.Fatal(err)
	}
	return message
}

// answer is what a resolver replies, under the identifier it was asked with.
func answer(t *testing.T, name string, identifier uint16, address string) []byte {
	t.Helper()

	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{
		ID:       identifier,
		Response: true,
	})
	if err := builder.StartQuestions(); err != nil {
		t.Fatal(err)
	}
	asked := dnsmessage.MustNewName(name)
	err := builder.Question(dnsmessage.Question{
		Name:  asked,
		Type:  dnsmessage.TypeA,
		Class: dnsmessage.ClassINET,
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := builder.StartAnswers(); err != nil {
		t.Fatal(err)
	}
	err = builder.AResource(
		dnsmessage.ResourceHeader{
			Name:  asked,
			Type:  dnsmessage.TypeA,
			Class: dnsmessage.ClassINET,
			TTL:   600,
		},
		dnsmessage.AResource{A: netip.MustParseAddr(address).As4()},
	)
	if err != nil {
		t.Fatal(err)
	}
	message, err := builder.Finish()
	if err != nil {
		t.Fatal(err)
	}
	return message
}

// stub is one upstream resolver: it hands back what the test decided to answer with.
type stub struct {
	reply  func(query []byte) []byte
	framed bool

	mutex   sync.Mutex
	asked   [][]byte
	pending []byte
	closed  bool
}

func (s *stub) Write(payload []byte) (int, error) {
	s.mutex.Lock()
	defer s.mutex.Unlock()

	message := payload
	if s.framed {
		if len(payload) < 2 {
			return 0, errors.New("stub: a frame without a length")
		}
		message = payload[2:]
	}
	asked := make([]byte, len(message))
	copy(asked, message)
	s.asked = append(s.asked, asked)

	reply := s.reply(asked)
	if reply == nil {
		return len(payload), nil
	}
	if s.framed {
		framed := make([]byte, 2+len(reply))
		binary.BigEndian.PutUint16(framed, uint16(len(reply)))
		copy(framed[2:], reply)
		reply = framed
	}
	s.pending = append(s.pending, reply...)
	return len(payload), nil
}

func (s *stub) Read(buffer []byte) (int, error) {
	s.mutex.Lock()
	defer s.mutex.Unlock()

	if len(s.pending) == 0 {
		return 0, io.EOF
	}
	count := copy(buffer, s.pending)
	s.pending = s.pending[count:]
	return count, nil
}

func (s *stub) Close() error {
	s.mutex.Lock()
	defer s.mutex.Unlock()
	s.closed = true
	return nil
}

func (s *stub) questions() [][]byte {
	s.mutex.Lock()
	defer s.mutex.Unlock()
	return s.asked
}

func (s *stub) wasClosed() bool {
	s.mutex.Lock()
	defer s.mutex.Unlock()
	return s.closed
}

func (*stub) LocalAddr() net.Addr              { return nil }
func (*stub) RemoteAddr() net.Addr             { return nil }
func (*stub) SetDeadline(time.Time) error      { return nil }
func (*stub) SetReadDeadline(time.Time) error  { return nil }
func (*stub) SetWriteDeadline(time.Time) error { return nil }

// forwarder builds a resolver whose one upstream is [answering].
func forwarder(t *testing.T, answering *stub) (*Resolver, *[][]byte) {
	t.Helper()

	var observed [][]byte
	resolver, err := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{netip.MustParseAddrPort(upstreamAddress)},
		Tunnel: func(_ context.Context, network string, _ netip.AddrPort) (net.Conn, error) {
			answering.framed = network == "tcp"
			return answering, nil
		},
		Observe: func() func([]byte) {
			return func(payload []byte) { observed = append(observed, bytes.Clone(payload)) }
		},
	})
	if err != nil {
		t.Fatalf("the resolver was not built: %v", err)
	}
	return resolver, &observed
}

func TestAQueryIsForwardedUnchangedAndTheAnswerComesBackWhole(t *testing.T) {
	asked := query(t, "example.ru.", 0x1234)
	replied := answer(t, "example.ru.", 0x1234, "198.51.100.7")

	upstream := &stub{reply: func([]byte) []byte { return replied }}
	resolver, observed := forwarder(t, upstream)

	got := resolver.Exchange(context.Background(), "udp", asked)
	if string(got) != string(replied) {
		t.Errorf("the answer came back changed: %v", got)
	}
	if questions := upstream.questions(); len(questions) != 1 || string(questions[0]) != string(asked) {
		t.Errorf("the query went up changed: %v", questions)
	}
	if len(*observed) != 1 || string((*observed)[0]) != string(replied) {
		t.Errorf("the answer was not observed: %v", *observed)
	}
	if resolver.Queries() != 1 {
		t.Errorf("queries = %d, want 1", resolver.Queries())
	}
	if !upstream.wasClosed() {
		t.Error("the association to the resolver was left open")
	}
}

// NXDOMAIN for the canary tells a browser to leave its own resolver alone.
func TestTheCanaryIsRefusedAndNeverForwarded(t *testing.T) {
	upstream := &stub{reply: func([]byte) []byte {
		t.Error("the canary was forwarded")
		return nil
	}}
	resolver, _ := forwarder(t, upstream)

	for _, name := range []string{"use-application-dns.net.", "sub.USE-application-dns.net."} {
		got := resolver.Exchange(context.Background(), "udp", query(t, name, 7))
		header, err := headerOf(got)
		if err != nil {
			t.Fatalf("%s: the refusal is not readable: %v", name, err)
		}
		if !header.Response || header.RCode != dnsmessage.RCodeNameError {
			t.Errorf("%s: answered %v, want NXDOMAIN", name, header.RCode)
		}
		if header.ID != 7 {
			t.Errorf("%s: the refusal carries identifier %d", name, header.ID)
		}
	}
	if resolver.Refused() != 2 {
		t.Errorf("refused = %d, want 2", resolver.Refused())
	}
}

func TestNothingUpstreamMeansServerFailure(t *testing.T) {
	upstream := &stub{reply: func([]byte) []byte { return nil }}
	resolver, observed := forwarder(t, upstream)

	got := resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 9))
	header, err := headerOf(got)
	if err != nil {
		t.Fatalf("the failure is not readable: %v", err)
	}
	if header.RCode != dnsmessage.RCodeServerFailure {
		t.Errorf("answered %v, want SERVFAIL", header.RCode)
	}
	if resolver.Failed() != 1 {
		t.Errorf("failed = %d, want 1", resolver.Failed())
	}
	if len(*observed) != 0 {
		t.Errorf("a failure was observed as an answer: %v", *observed)
	}
}

func TestOnlyWhatEveryUpstreamDeclinedIsCountedAndByItsCode(t *testing.T) {
	for _, test := range []struct {
		name                     string
		first, second            dnsmessage.RCode
		serverFailures, refusals int64
	}{
		{"every one failed", dnsmessage.RCodeServerFailure, dnsmessage.RCodeServerFailure, 1, 0},
		{"every one refused", dnsmessage.RCodeRefused, dnsmessage.RCodeRefused, 0, 1},
		{"the second answered", dnsmessage.RCodeServerFailure, dnsmessage.RCodeSuccess, 0, 0},
		{"the name does not exist", dnsmessage.RCodeNameError, dnsmessage.RCodeSuccess, 0, 0},
	} {
		t.Run(test.name, func(t *testing.T) {
			answering := func(code dnsmessage.RCode) func([]byte) []byte {
				return func([]byte) []byte { return coded(t, answer(t, "example.ru.", 9, "198.51.100.7"), code) }
			}
			resolver, _ := twoTunnelUpstreams(t, answering(test.first), answering(test.second))
			resolver.bypass = nil

			resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 9))

			if failures, refusals := resolver.ServerFailures(), resolver.Refusals(); failures != test.serverFailures || refusals != test.refusals {
				t.Errorf("counted %d failures and %d refusals, want %d and %d",
					failures, refusals, test.serverFailures, test.refusals)
			}
			if resolver.Failed() != 0 {
				t.Errorf("failed = %d, want 0: something answered", resolver.Failed())
			}
		})
	}
}

func TestPastTheTunnelIsTheFallbackAndItIsCounted(t *testing.T) {
	replied := answer(t, "example.ru.", 3, "198.51.100.7")
	outside := &stub{reply: func([]byte) []byte { return replied }}

	resolver, _ := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{netip.MustParseAddrPort(upstreamAddress)},
		Tunnel: func(context.Context, string, netip.AddrPort) (net.Conn, error) {
			return nil, errors.New("the tunnel carries nothing")
		},
		Bypass: func(context.Context, string, netip.AddrPort) (net.Conn, error) {
			return outside, nil
		},
	})

	got := resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 3))
	if string(got) != string(replied) {
		t.Errorf("the fallback answer = %v", got)
	}
	if resolver.Bypassed() != 1 {
		t.Errorf("bypassed = %d, want 1", resolver.Bypassed())
	}
}

func TestEveryTunnelUpstreamIsTriedBeforeGoingPast(t *testing.T) {
	first := netip.MustParseAddrPort("198.18.0.53:53")
	second := netip.MustParseAddrPort("198.18.0.54:53")
	replied := answer(t, "example.ru.", 7, "198.51.100.7")
	working := &stub{reply: func([]byte) []byte { return replied }}

	bypassDialed := false
	resolver, _ := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{first, second},
		Tunnel: func(_ context.Context, network string, address netip.AddrPort) (net.Conn, error) {
			if address == first {
				return nil, errors.New("the first tunnel resolver is unreachable")
			}
			working.framed = network == "tcp"
			return working, nil
		},
		Bypass: func(context.Context, string, netip.AddrPort) (net.Conn, error) {
			bypassDialed = true
			return nil, errors.New("the open path should not have been taken")
		},
	})

	got := resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 7))
	if string(got) != string(replied) {
		t.Errorf("the second tunnel resolver did not answer: %v", got)
	}
	if bypassDialed {
		t.Error("a name went past the tunnel while a tunnel resolver still answered")
	}
	if resolver.Bypassed() != 0 {
		t.Errorf("bypassed = %d, want 0", resolver.Bypassed())
	}
}

func TestAnUpstreamOfTheDevicesNetworkIsAskedThereFirst(t *testing.T) {
	home := netip.MustParseAddrPort("192.168.1.2:53")
	public := netip.MustParseAddrPort("1.1.1.1:53")
	replied := answer(t, "example.ru.", 7, "198.51.100.7")
	working := &stub{reply: func([]byte) []byte { return replied }}

	var log dialLog
	resolver, _ := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{home, public},
		Tunnel: func(_ context.Context, network string, address netip.AddrPort) (net.Conn, error) {
			log.note("tunnel", address)
			return nil, errors.New("no tunnel resolver should have been asked")
		},
		Bypass: func(_ context.Context, network string, address netip.AddrPort) (net.Conn, error) {
			log.note("past", address)
			working.framed = network == "tcp"
			return working, nil
		},
		Local: func(address netip.Addr) bool { return address == home.Addr() },
	})

	got := resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 7))
	if string(got) != string(replied) {
		t.Errorf("the resolver of the home network did not answer: %v", got)
	}
	if dialed := log.take(); !slices.Equal(dialed, []string{"past " + home.String()}) {
		t.Errorf("dialed %v, want the home resolver past the tunnel alone", dialed)
	}
	if resolver.Bypassed() != 0 {
		t.Errorf("bypassed = %d, want 0: the home resolver is no fallback", resolver.Bypassed())
	}
}

func TestAnUpstreamOfTheDevicesNetworkIsNotAskedAgainAsAFallback(t *testing.T) {
	home := netip.MustParseAddrPort("192.168.1.2:53")
	public := netip.MustParseAddrPort("1.1.1.1:53")

	var log dialLog
	resolver, _ := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{home, public},
		Tunnel: func(_ context.Context, _ string, address netip.AddrPort) (net.Conn, error) {
			log.note("tunnel", address)
			return nil, errors.New("the tunnel resolver is unreachable")
		},
		Bypass: func(_ context.Context, _ string, address netip.AddrPort) (net.Conn, error) {
			log.note("past", address)
			return nil, errors.New("nothing answers past the tunnel")
		},
		Local: func(address netip.Addr) bool { return address == home.Addr() },
	})

	resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 7))
	dialed := log.take()
	homeDials := 0
	for _, dial := range dialed {
		if dial == "tunnel "+home.String() {
			t.Errorf("the home resolver was asked inside the tunnel: %v", dialed)
		}
		if dial == "past "+home.String() {
			homeDials++
		}
	}
	if homeDials != 1 {
		t.Errorf("the home resolver was asked %d times past the tunnel, want once: %v", homeDials, dialed)
	}
	if !slices.Contains(dialed, "past "+public.String()) {
		t.Errorf("the tunnel resolver was not asked past the tunnel as a fallback: %v", dialed)
	}
}

// dialLog records which upstream each dial went to, inside the tunnel and past it.
type dialLog struct {
	mutex  sync.Mutex
	dialed []string
}

func (d *dialLog) note(way string, address netip.AddrPort) {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	d.dialed = append(d.dialed, way+" "+address.String())
}

func (d *dialLog) take() []string {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	taken := d.dialed
	d.dialed = nil
	return taken
}

// failingFirst builds a resolver whose first upstream fails inside the tunnel
// and whose second answers. Past the tunnel only [bypassAnswers] answers.
func failingFirst(
	t *testing.T, first, second netip.AddrPort, bypassAnswers netip.AddrPort, log *dialLog,
) *Resolver {
	t.Helper()
	answering := func(network string) *stub {
		return &stub{
			framed: network == "tcp",
			reply: func(asked []byte) []byte {
				header, question, err := questionOf(asked)
				if err != nil {
					return nil
				}
				return answer(t, question.Name.String(), header.ID, "198.51.100.7")
			},
		}
	}
	resolver, err := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{first, second},
		Tunnel: func(_ context.Context, network string, address netip.AddrPort) (net.Conn, error) {
			log.note("tunnel", address)
			if address == first {
				return nil, errors.New("the first tunnel resolver is unreachable")
			}
			return answering(network), nil
		},
		Bypass: func(_ context.Context, network string, address netip.AddrPort) (net.Conn, error) {
			log.note("bypass", address)
			if address != bypassAnswers {
				return nil, errors.New("this resolver is unreachable past the tunnel")
			}
			return answering(network), nil
		},
	})
	if err != nil {
		t.Fatalf("the resolver was not built: %v", err)
	}
	return resolver
}

func TestAFailedUpstreamIsAskedLastByTheNextQuery(t *testing.T) {
	first := netip.MustParseAddrPort("198.18.0.53:53")
	second := netip.MustParseAddrPort("198.18.0.54:53")
	log := &dialLog{}
	resolver := failingFirst(t, first, second, second, log)

	resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 1))
	log.take()
	if got := resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 2)); got == nil {
		t.Fatal("the second query was not answered")
	}

	want := []string{"tunnel " + second.String()}
	if got := log.take(); !slices.Equal(got, want) {
		t.Errorf("dialed %v, want only the resolver that answered", got)
	}
}

func TestASilentFirstUpstreamCostsTheFirstQueryOnlyTheStagger(t *testing.T) {
	first := netip.MustParseAddrPort("198.18.0.53:53")
	second := netip.MustParseAddrPort("198.18.0.54:53")
	silent, _ := silentUpstream()
	log := &dialLog{}
	resolver, _ := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{first, second},
		Tunnel: func(_ context.Context, _ string, address netip.AddrPort) (net.Conn, error) {
			log.note("tunnel", address)
			if address == first {
				return silent, nil
			}
			return &stub{reply: func(asked []byte) []byte {
				header, question, err := questionOf(asked)
				if err != nil {
					return nil
				}
				return answer(t, question.Name.String(), header.ID, "198.51.100.7")
			}}, nil
		},
	})
	const stagger = 50 * time.Millisecond
	resolver.stagger = stagger

	started := time.Now()
	if got := resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 1)); got == nil {
		t.Fatal("the first query was not answered")
	}
	if waited := time.Since(started); waited > upstreamTimeout/2 {
		t.Errorf("the first query waited %v on the silent resolver", waited)
	}
	log.take()
	resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 2))

	want := []string{"tunnel " + second.String()}
	if got := log.take(); !slices.Equal(got, want) {
		t.Errorf("dialed %v, want only the resolver that answered", got)
	}
	if spare := resolver.Spare(); spare != 2 {
		t.Errorf("%d answers were counted as the spare's, want 2", spare)
	}
}

// queriesOf hands over its queries one by one out of the one buffer it is read into,
// then ends, and says once the buffer holds the second.
type queriesOf struct {
	net.PacketConn
	queries [][]byte
	second  chan struct{}
	read    int
}

func (q *queriesOf) ReadFrom(buffer []byte) (int, net.Addr, error) {
	if q.read == len(q.queries) {
		return 0, nil, io.EOF
	}
	count := copy(buffer, q.queries[q.read])
	if q.read++; q.read == 2 {
		close(q.second)
	}
	return count, nil, nil
}

func (*queriesOf) WriteTo(payload []byte, _ net.Addr) (int, error) { return len(payload), nil }
func (*queriesOf) SetReadDeadline(time.Time) error                 { return nil }

func TestAnOutrunUpstreamIsStillAskedItsOwnQuestion(t *testing.T) {
	first := netip.MustParseAddrPort("198.18.0.53:53")
	second := netip.MustParseAddrPort("198.18.0.54:53")
	association := &queriesOf{
		queries: [][]byte{query(t, "first.example.", 1), query(t, "other.example.", 2)},
		second:  make(chan struct{}),
	}
	late := make(chan []byte, 1)
	resolver, err := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{first, second},
		Tunnel: func(_ context.Context, _ string, address netip.AddrPort) (net.Conn, error) {
			if address == first {
				<-association.second
				return &stub{reply: func(asked []byte) []byte { late <- asked; return nil }}, nil
			}
			return &stub{reply: func(asked []byte) []byte {
				header, question, err := questionOf(asked)
				if err != nil {
					return nil
				}
				return answer(t, question.Name.String(), header.ID, "198.51.100.7")
			}}, nil
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	defer resolver.Close()
	resolver.stagger = time.Millisecond

	resolver.ServeDatagrams(context.Background(), association, time.Minute)

	if asked := <-late; !bytes.Equal(asked, association.queries[0]) {
		t.Errorf("the outrun upstream was asked %q, want the first question", asked)
	}
}

func TestAnAnswerIsObservedByWhatWasThereWhenItsQuestionCame(t *testing.T) {
	var network atomic.Int64
	var observed []int64
	resolver, err := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{netip.MustParseAddrPort(upstreamAddress)},
		Tunnel: func(context.Context, string, netip.AddrPort) (net.Conn, error) {
			network.Add(1)
			return &stub{reply: func([]byte) []byte { return answer(t, "example.ru.", 1, "198.51.100.7") }}, nil
		},
		Observe: func() func([]byte) {
			asked := network.Load()
			return func([]byte) { observed = append(observed, asked) }
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	defer resolver.Close()

	resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 1))

	if !slices.Equal(observed, []int64{0}) {
		t.Errorf("observed on %v, want once on the network of the question", observed)
	}
}

func TestALostDatagramIsSentAgainToTheSameUpstream(t *testing.T) {
	lossy, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("no local port to listen on: %v", err)
	}
	defer lossy.Close()
	var received atomic.Int64
	go func() {
		buffer := make([]byte, 1500)
		for {
			count, from, err := lossy.ReadFrom(buffer)
			if err != nil {
				return
			}
			if received.Add(1) == 1 {
				continue
			}
			header, question, err := questionOf(buffer[:count])
			if err != nil {
				continue
			}
			_, _ = lossy.WriteTo(answer(t, question.Name.String(), header.ID, "198.51.100.7"), from)
		}
	}()
	upstream := netip.MustParseAddrPort("198.18.0.53:53")
	resolver, _ := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{upstream},
		Tunnel: func(ctx context.Context, network string, _ netip.AddrPort) (net.Conn, error) {
			var dialer net.Dialer
			return dialer.DialContext(ctx, network, lossy.LocalAddr().String())
		},
	})

	started := time.Now()
	if got := resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 1)); got == nil {
		t.Fatal("the question was not answered after its datagram was lost")
	}
	if waited := time.Since(started); waited >= 2*exchange.Resend {
		t.Errorf("the question waited %v, past the first resend", waited)
	}
	if count := received.Load(); count != 2 {
		t.Errorf("the upstream heard the question %d times, want 2", count)
	}
}

func TestANewNetworkGivesAFailedUpstreamItsPlaceBack(t *testing.T) {
	first := netip.MustParseAddrPort("198.18.0.53:53")
	second := netip.MustParseAddrPort("198.18.0.54:53")
	log := &dialLog{}
	resolver := failingFirst(t, first, second, second, log)
	resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 1))
	log.take()

	resolver.NetworkChanged()
	resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 2))

	want := []string{"tunnel " + first.String(), "tunnel " + second.String()}
	if got := log.take(); !slices.Equal(got, want) {
		t.Errorf("dialed %v, want the first asked first again", got)
	}
}

func TestTheTunnelAndThePastKeepTheirFailuresApart(t *testing.T) {
	first := netip.MustParseAddrPort("198.18.0.53:53")
	second := netip.MustParseAddrPort("198.18.0.54:53")
	log := &dialLog{}
	resolver := failingFirst(t, first, second, first, log)
	resolver.tunnel = func(_ context.Context, _ string, address netip.AddrPort) (net.Conn, error) {
		log.note("tunnel", address)
		return nil, errors.New("the tunnel carries nothing")
	}

	resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 1))
	log.take()
	resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 2))

	want := []string{
		"tunnel " + first.String(), "tunnel " + second.String(),
		"bypass " + first.String(),
	}
	if got := log.take(); !slices.Equal(got, want) {
		t.Errorf("dialed %v, want %v", got, want)
	}
}

// silentUpstream is a connection whose far end reads the query and never
// answers, and [heard] is closed once it has the query.
func silentUpstream() (net.Conn, chan struct{}) {
	near, far := net.Pipe()
	heard := make(chan struct{})
	go func() {
		defer far.Close()
		buffer := make([]byte, datagramLimit)
		if _, err := far.Read(buffer); err == nil {
			close(heard)
		}
		_, _ = io.Copy(io.Discard, far)
	}()
	return near, heard
}

func TestClosingTheResolverEndsAQueryAnUpstreamSitsOn(t *testing.T) {
	first := netip.MustParseAddrPort("198.18.0.53:53")
	second := netip.MustParseAddrPort("198.18.0.54:53")
	silent, heard := silentUpstream()
	log := &dialLog{}
	resolver, _ := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{first, second},
		Tunnel: func(_ context.Context, _ string, address netip.AddrPort) (net.Conn, error) {
			log.note("tunnel", address)
			return silent, nil
		},
		Bypass: func(_ context.Context, _ string, address netip.AddrPort) (net.Conn, error) {
			log.note("bypass", address)
			return nil, errors.New("the open path should not have been taken")
		},
	})

	answered := make(chan []byte)
	go func() { answered <- resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 5)) }()
	<-heard
	started := time.Now()
	resolver.Close()

	if got := <-answered; got != nil {
		t.Errorf("answered %v for a session that stopped", got)
	}
	if waited := time.Since(started); waited > upstreamTimeout/2 {
		t.Errorf("waited %v after the close", waited)
	}
	if got, want := log.take(), []string{"tunnel " + first.String()}; !slices.Equal(got, want) {
		t.Errorf("dialed %v, want only the resolver that sat on the query", got)
	}
}

func TestAQueryGivenUpOnIsNotFailedOverEither(t *testing.T) {
	first := netip.MustParseAddrPort("198.18.0.53:53")
	second := netip.MustParseAddrPort("198.18.0.54:53")
	silent, heard := silentUpstream()
	log := &dialLog{}
	resolver, _ := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{first, second},
		Tunnel: func(_ context.Context, _ string, address netip.AddrPort) (net.Conn, error) {
			log.note("tunnel", address)
			return silent, nil
		},
		Bypass: func(_ context.Context, _ string, address netip.AddrPort) (net.Conn, error) {
			log.note("bypass", address)
			return nil, errors.New("the open path should not have been taken")
		},
	})
	ctx, cancel := context.WithCancel(context.Background())

	answered := make(chan []byte)
	go func() { answered <- resolver.Exchange(ctx, "tcp", query(t, "example.ru.", 6)) }()
	<-heard
	cancel()

	if got := <-answered; got != nil {
		t.Errorf("answered %v for a query given up on", got)
	}
	if got, want := log.take(), []string{"tunnel " + first.String()}; !slices.Equal(got, want) {
		t.Errorf("dialed %v, want only the resolver that sat on the query", got)
	}
}

func TestAnAnswerToAnotherQuestionIsNotAccepted(t *testing.T) {
	replied := answer(t, "example.ru.", 0x4321, "198.51.100.7")
	upstream := &stub{reply: func([]byte) []byte { return replied }}
	resolver, _ := forwarder(t, upstream)

	got := resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 0x1234))
	header, err := headerOf(got)
	if err != nil {
		t.Fatalf("the answer is not readable: %v", err)
	}
	if header.RCode != dnsmessage.RCodeServerFailure {
		t.Errorf("answered %v, want SERVFAIL", header.RCode)
	}
}

func TestAnExchangeTakesOnlyTheAnswerToItsQuestion(t *testing.T) {
	asked := query(t, "example.ru.", 0x1234)
	for _, network := range []string{"udp", "tcp"} {
		mine := answer(t, "example.ru.", 0x1234, "198.51.100.7")
		got, err := ExchangeOver(context.Background(), network, &stub{reply: func([]byte) []byte { return mine }, framed: network == "tcp"}, asked, datagramLimit)
		if err != nil || string(got) != string(mine) {
			t.Errorf("over %s: %v, %v; want the answer whole", network, got, err)
		}
		other := answer(t, "example.org.", 0x1234, "198.51.100.7")
		got, err = ExchangeOver(context.Background(), network, &stub{reply: func([]byte) []byte { return other }, framed: network == "tcp"}, asked, datagramLimit)
		if !errors.Is(err, errAnotherQuestion) || got != nil {
			t.Errorf("over %s: %v, %v; want the answer to another name refused", network, got, err)
		}
	}
}

func TestADatagramIsRepeatedOnlyWhileItsExchangeLasts(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		near, far := net.Pipe()
		var heard atomic.Int64
		go func() {
			defer far.Close()
			buffer := make([]byte, datagramLimit)
			for {
				if _, err := far.Read(buffer); err != nil {
					return
				}
				heard.Add(1)
			}
		}()
		ctx, cancel := context.WithTimeout(context.Background(), 2*exchange.Resend+exchange.Resend/2)
		defer cancel()

		answer, err := exchange.Over(ctx, near, func(connection net.Conn) ([]byte, error) {
			return ExchangeOver(ctx, "udp", connection, query(t, "example.ru.", 1), datagramLimit)
		})

		if answer != nil || !errors.Is(err, context.DeadlineExceeded) {
			t.Errorf("answered %v, %v; want the end of the attempt", answer, err)
		}
		time.Sleep(3 * exchange.Resend)
		if count := heard.Load(); count != 3 {
			t.Errorf("the upstream heard the question %d times, want 3", count)
		}
	})
}

// A stub that fell back to a stream is forwarded over a stream, with the length
// in front.
func TestAStreamQueryIsForwardedOverAStream(t *testing.T) {
	asked := query(t, "example.ru.", 0x2222)
	replied := answer(t, "example.ru.", 0x2222, "198.51.100.7")

	upstream := &stub{reply: func([]byte) []byte { return replied }}
	resolver, _ := forwarder(t, upstream)

	got := resolver.Exchange(context.Background(), "tcp", asked)
	if string(got) != string(replied) {
		t.Errorf("the answer came back changed: %v", got)
	}
	if questions := upstream.questions(); len(questions) != 1 || string(questions[0]) != string(asked) {
		t.Errorf("the query was not framed on the way up: %v", questions)
	}
}

// withOption is [query] with an OPT record offering datagrams of [size].
func withOption(t *testing.T, name string, identifier uint16, size uint16) []byte {
	t.Helper()

	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{ID: identifier, RecursionDesired: true})
	if err := builder.StartQuestions(); err != nil {
		t.Fatal(err)
	}
	err := builder.Question(dnsmessage.Question{
		Name:  dnsmessage.MustNewName(name),
		Type:  dnsmessage.TypeA,
		Class: dnsmessage.ClassINET,
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := builder.StartAdditionals(); err != nil {
		t.Fatal(err)
	}
	var option dnsmessage.ResourceHeader
	if err := option.SetEDNS0(int(size), dnsmessage.RCodeSuccess, false); err != nil {
		t.Fatal(err)
	}
	if err := builder.OPTResource(option, dnsmessage.OPTResource{}); err != nil {
		t.Fatal(err)
	}
	message, err := builder.Finish()
	if err != nil {
		t.Fatal(err)
	}
	return message
}

// large answers [asked] with more addresses than a 1232-byte datagram holds,
// as a DoT or DoH resolver does whatever the stub asked over.
func large(t *testing.T, asked []byte) []byte {
	t.Helper()
	return addresses(t, asked, 120)
}

// addresses answers [asked] with [count] addresses and an OPT record.
func addresses(t *testing.T, asked []byte, count int) []byte {
	t.Helper()

	var parser dnsmessage.Parser
	header, err := parser.Start(asked)
	if err != nil {
		t.Fatal(err)
	}
	question, err := parser.Question()
	if err != nil {
		t.Fatal(err)
	}
	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{ID: header.ID, Response: true})
	builder.EnableCompression()
	if err := builder.StartQuestions(); err != nil {
		t.Fatal(err)
	}
	if err := builder.Question(question); err != nil {
		t.Fatal(err)
	}
	if err := builder.StartAnswers(); err != nil {
		t.Fatal(err)
	}
	for index := range count {
		err := builder.AResource(
			dnsmessage.ResourceHeader{Name: question.Name, Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET, TTL: 600},
			dnsmessage.AResource{A: [4]byte{198, 51, 100, byte(index)}},
		)
		if err != nil {
			t.Fatal(err)
		}
	}
	if err := builder.StartAdditionals(); err != nil {
		t.Fatal(err)
	}
	var option dnsmessage.ResourceHeader
	if err := option.SetEDNS0(4096, dnsmessage.RCodeSuccess, false); err != nil {
		t.Fatal(err)
	}
	if err := builder.OPTResource(option, dnsmessage.OPTResource{}); err != nil {
		t.Fatal(err)
	}
	message, err := builder.Finish()
	if err != nil {
		t.Fatal(err)
	}
	return message
}

// padded answers [asked] with one address and an OPT record padded past a
// 512-byte datagram (RFC 7830), as an encrypted resolver may.
func padded(t *testing.T, asked []byte) []byte {
	t.Helper()

	var parser dnsmessage.Parser
	header, err := parser.Start(asked)
	if err != nil {
		t.Fatal(err)
	}
	question, err := parser.Question()
	if err != nil {
		t.Fatal(err)
	}
	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{ID: header.ID, Response: true})
	if err := builder.StartQuestions(); err != nil {
		t.Fatal(err)
	}
	if err := builder.Question(question); err != nil {
		t.Fatal(err)
	}
	if err := builder.StartAnswers(); err != nil {
		t.Fatal(err)
	}
	err = builder.AResource(
		dnsmessage.ResourceHeader{Name: question.Name, Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET, TTL: 600},
		dnsmessage.AResource{A: [4]byte{198, 51, 100, 7}},
	)
	if err != nil {
		t.Fatal(err)
	}
	if err := builder.StartAdditionals(); err != nil {
		t.Fatal(err)
	}
	var option dnsmessage.ResourceHeader
	if err := option.SetEDNS0(4096, dnsmessage.RCodeSuccess, false); err != nil {
		t.Fatal(err)
	}
	padding := dnsmessage.OPTResource{Options: []dnsmessage.Option{{Code: 12, Data: make([]byte, 600)}}}
	if err := builder.OPTResource(option, padding); err != nil {
		t.Fatal(err)
	}
	message, err := builder.Finish()
	if err != nil {
		t.Fatal(err)
	}
	return message
}

// An encrypted transport answers in full whatever the stub asked over, so TC
// sends the stub to a stream for the whole answer.
func TestAnAnswerTooLargeForTheDatagramIsTruncated(t *testing.T) {
	for _, example := range []struct {
		name  string
		asked []byte
		limit int
		reply func(t *testing.T, asked []byte) []byte
	}{
		{"without EDNS", query(t, "example.ru.", 0x3333), 512, large},
		{"with EDNS", withOption(t, "example.ru.", 0x3333, 1232), 1232, large},
		{"padded", withOption(t, "example.ru.", 0x3333, 512), 512, padded},
	} {
		t.Run(example.name, func(t *testing.T) {
			upstream := &stub{reply: func(asked []byte) []byte { return example.reply(t, asked) }}
			resolver, observed := forwarder(t, upstream)

			got := resolver.Exchange(context.Background(), "udp", example.asked)
			if len(got) == 0 || len(got) > example.limit {
				t.Fatalf("the answer took %d bytes of a %d-byte datagram", len(got), example.limit)
			}
			var parser dnsmessage.Parser
			header, err := parser.Start(got)
			if err != nil {
				t.Fatalf("the truncated answer does not decode: %v", err)
			}
			if !header.Truncated || header.ID != 0x3333 {
				t.Errorf("header = %+v, want TC under the query's identifier", header)
			}
			if _, err := parser.AllQuestions(); err != nil {
				t.Errorf("the question did not survive: %v", err)
			}
			if records, err := parser.AllAnswers(); err != nil || len(records) != 0 {
				t.Errorf("answers = %d, %v; want none in a truncated answer", len(records), err)
			}
			// The routes come from the whole answer, not from what fit.
			if len(*observed) != 1 || len((*observed)[0]) <= example.limit {
				t.Error("the whole answer was not observed")
			}

			whole := resolver.Exchange(context.Background(), "tcp", example.asked)
			if header, err := headerOf(whole); err != nil || header.Truncated || len(whole) <= example.limit {
				t.Errorf("the stream answer took %d bytes, truncated %v", len(whole), header.Truncated)
			}
		})
	}
}

// The server catches the name in a datagram only, so a stream query goes up in
// one with more room.
func TestAnOnionNameAskedOverAStreamGoesUpInAWiderDatagram(t *testing.T) {
	asked := query(t, "example.onion.", 0x0c0c)
	upstream := &stub{reply: func(question []byte) []byte {
		return fitDatagram(question, addresses(t, question, 60))
	}}
	resolver, _ := forwarder(t, upstream)

	got := resolver.Exchange(context.Background(), "tcp", asked)
	if header, err := headerOf(got); err != nil || header.Truncated {
		t.Fatalf("the stream answer is truncated or unreadable: %v", err)
	}
	if _, records := Records(got); len(records) != 60 {
		t.Errorf("the stream answer carries %d addresses, want 60", len(records))
	}
	var parser dnsmessage.Parser
	if _, err := parser.Start(got); err != nil {
		t.Fatal(err)
	}
	if err := parser.SkipAllQuestions(); err != nil {
		t.Fatal(err)
	}
	if _, found, err := optionOf(&parser); err != nil || found {
		t.Errorf("the answer carries an OPT record the stub did not send: %v", err)
	}

	datagram := resolver.Exchange(context.Background(), "udp", asked)
	if header, err := headerOf(datagram); err != nil || !header.Truncated {
		t.Errorf("the datagram answer was not left truncated: %v", err)
	}
	var offered []int
	for _, question := range upstream.questions() {
		offered = append(offered, datagramSize(question))
	}
	if !slices.Equal(offered, []int{512, ednsPayloadSize, 512}) {
		t.Errorf("the upstream was offered %v", offered)
	}
}

func TestAResolverWithoutUpstreamIsRefused(t *testing.T) {
	_, err := New(Config{Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")}})
	if !errors.Is(err, ErrNoUpstream) {
		t.Errorf("error = %v, want no upstream", err)
	}
}

func TestOwnsRecognisesEveryFamilyItWasGiven(t *testing.T) {
	owned := Addresses{
		netip.MustParseAddr("198.18.0.53"),
		netip.MustParseAddr("fd00:198:18::53"),
	}

	for _, address := range []string{"198.18.0.53", "fd00:198:18::53", "::ffff:198.18.0.53"} {
		if !owned.Owns(netip.MustParseAddr(address)) {
			t.Errorf("%s was not recognised", address)
		}
	}
	if owned.Owns(netip.MustParseAddr("1.1.1.1")) {
		t.Error("a resolver of the configuration was taken for ours")
	}
}

func headerOf(message []byte) (dnsmessage.Header, error) {
	var parser dnsmessage.Parser
	return parser.Start(message)
}

// The Tor client on the server catches an onion name only in an open datagram.
func TestAnOnionNameGoesUpInTheOpenUnderAnEncryptedTransport(t *testing.T) {
	asked := query(t, "Example.ONION.", 0x0a0a)
	replied := answer(t, "Example.ONION.", 0x0a0a, "100.127.0.9")

	upstream := &stub{reply: func([]byte) []byte { return replied }}
	var networks []string
	resolver, err := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{netip.MustParseAddrPort(upstreamAddress)},
		Transport: TLS,
		Tunnel: func(_ context.Context, network string, _ netip.AddrPort) (net.Conn, error) {
			networks = append(networks, network)
			return upstream, nil
		},
	})
	if err != nil {
		t.Fatalf("the resolver was not built: %v", err)
	}
	defer resolver.Close()

	got := resolver.Exchange(context.Background(), "tcp", asked)
	if string(got) != string(replied) {
		t.Errorf("the answer came back changed: %v", got)
	}
	if questions := upstream.questions(); len(questions) != 1 || string(questions[0]) != string(asked) {
		t.Errorf("the query did not go up in the open: %v", questions)
	}
	if !slices.Equal(networks, []string{"udp"}) {
		t.Errorf("dialled %v, want one datagram", networks)
	}
}

// The server's resolver for the zones the session names also catches a name
// only in an open datagram.
func TestANamedZoneGoesUpInTheOpenAndOnlyThroughTheTunnel(t *testing.T) {
	asked := query(t, "cdn.ChatGPT.com.", 0x0b0b)
	replied := answer(t, "cdn.ChatGPT.com.", 0x0b0b, "104.18.32.47")

	upstream := &stub{reply: func([]byte) []byte { return replied }}
	var networks []string
	var bypassed atomic.Bool
	resolver, err := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{netip.MustParseAddrPort(upstreamAddress)},
		Transport: TLS,
		InTheOpen: dnswire.NewInTheOpen([]string{"chatgpt.com"}),
		Tunnel: func(_ context.Context, network string, _ netip.AddrPort) (net.Conn, error) {
			networks = append(networks, network)
			return upstream, nil
		},
		Bypass: func(context.Context, string, netip.AddrPort) (net.Conn, error) {
			bypassed.Store(true)
			return nil, errors.New("the open path should not have been taken")
		},
	})
	if err != nil {
		t.Fatalf("the resolver was not built: %v", err)
	}
	defer resolver.Close()

	got := resolver.Exchange(context.Background(), "tcp", asked)
	if string(got) != string(replied) {
		t.Errorf("the answer came back changed: %v", got)
	}
	if questions := upstream.questions(); len(questions) != 1 || string(questions[0]) != string(asked) {
		t.Errorf("the query did not go up in the open: %v", questions)
	}
	if !slices.Equal(networks, []string{"udp"}) {
		t.Errorf("dialled %v, want one datagram", networks)
	}
	if bypassed.Load() {
		t.Error("a name the server catches went past the tunnel")
	}
}

// The server catches the name at the plain port of the same resolver.
func TestANameInTheOpenGoesToThePlainPortUnderAnEncryptedTransport(t *testing.T) {
	for _, transport := range []Transport{TLS, HTTPS} {
		asked := query(t, "site.onion.", 0x0c0c)
		replied := answer(t, "site.onion.", 0x0c0c, "100.127.0.9")
		upstream := &stub{reply: func([]byte) []byte { return replied }}
		var dialled []netip.AddrPort
		resolver, err := New(Config{
			Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
			Upstream:  []netip.AddrPort{netip.AddrPortFrom(netip.MustParseAddr("10.8.1.1"), transport.DefaultPort())},
			Transport: transport,
			Tunnel: func(_ context.Context, _ string, destination netip.AddrPort) (net.Conn, error) {
				dialled = append(dialled, destination)
				return upstream, nil
			},
		})
		if err != nil {
			t.Fatalf("the resolver was not built: %v", err)
		}

		if got := resolver.Exchange(context.Background(), "udp", asked); string(got) != string(replied) {
			t.Errorf("%v: the answer came back changed: %v", transport, got)
		}
		resolver.Close()
		if want := []netip.AddrPort{netip.MustParseAddrPort("10.8.1.1:53")}; !slices.Equal(dialled, want) {
			t.Errorf("%v: dialled %v, want %v", transport, dialled, want)
		}
	}
}

func TestAnOnionNameIsNeverAskedPastTheTunnel(t *testing.T) {
	bypassDialed := false
	resolver, _ := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{netip.MustParseAddrPort(upstreamAddress)},
		Tunnel: func(context.Context, string, netip.AddrPort) (net.Conn, error) {
			return nil, errors.New("the tunnel carries nothing")
		},
		Bypass: func(context.Context, string, netip.AddrPort) (net.Conn, error) {
			bypassDialed = true
			return nil, errors.New("the open path should not have been taken")
		},
	})

	got := resolver.Exchange(context.Background(), "udp", query(t, "site.onion.", 5))
	header, err := headerOf(got)
	if err != nil {
		t.Fatalf("the failure is not readable: %v", err)
	}
	if header.RCode != dnsmessage.RCodeServerFailure {
		t.Errorf("answered %v, want SERVFAIL", header.RCode)
	}
	if bypassDialed {
		t.Error("an onion name went past the tunnel")
	}
}

// coded is [message] with its response code replaced.
func coded(t *testing.T, message []byte, code dnsmessage.RCode) []byte {
	t.Helper()
	var parsed dnsmessage.Message
	if err := parsed.Unpack(message); err != nil {
		t.Fatal(err)
	}
	parsed.RCode = code
	packed, err := parsed.Pack()
	if err != nil {
		t.Fatal(err)
	}
	return packed
}

// twoTunnelUpstreams builds a resolver whose two tunnel resolvers answer with
// [first] and [second], and whose way past the tunnel is only recorded.
func twoTunnelUpstreams(t *testing.T, first, second func(asked []byte) []byte) (*Resolver, *atomic.Bool) {
	t.Helper()
	firstAddress := netip.MustParseAddrPort("198.18.0.53:53")
	var bypassed atomic.Bool
	resolver, err := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{firstAddress, netip.MustParseAddrPort("198.18.0.54:53")},
		Tunnel: func(_ context.Context, network string, address netip.AddrPort) (net.Conn, error) {
			reply := second
			if address == firstAddress {
				reply = first
			}
			return &stub{framed: network == "tcp", reply: reply}, nil
		},
		Bypass: func(context.Context, string, netip.AddrPort) (net.Conn, error) {
			bypassed.Store(true)
			return nil, errors.New("the open path should not have been taken")
		},
	})
	if err != nil {
		t.Fatalf("the resolver was not built: %v", err)
	}
	return resolver, &bypassed
}

func TestAFailingOrRefusingFirstUpstreamGivesTheNextItsTurn(t *testing.T) {
	for _, code := range []dnsmessage.RCode{dnsmessage.RCodeServerFailure, dnsmessage.RCodeRefused} {
		t.Run(code.String(), func(t *testing.T) {
			asked := query(t, "example.ru.", 7)
			replied := answer(t, "example.ru.", 7, "198.51.100.7")
			resolver, bypassed := twoTunnelUpstreams(t,
				func([]byte) []byte { return coded(t, replied, code) },
				func([]byte) []byte { return replied })

			if got := resolver.Exchange(context.Background(), "udp", asked); !bytes.Equal(got, replied) {
				t.Errorf("answered %v, want the second resolver's address", got)
			}
			if bypassed.Load() {
				t.Error("a name went past the tunnel while a tunnel resolver answered")
			}
		})
	}
}

func TestEveryUpstreamRefusingIsAnsweredWithTheRefusal(t *testing.T) {
	refused := coded(t, answer(t, "example.ru.", 7, "198.51.100.7"), dnsmessage.RCodeRefused)
	refuse := func([]byte) []byte { return refused }
	resolver, bypassed := twoTunnelUpstreams(t, refuse, refuse)

	got := resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 7))
	header, err := headerOf(got)
	if err != nil {
		t.Fatalf("the answer is not readable: %v", err)
	}
	if header.RCode != dnsmessage.RCodeRefused {
		t.Errorf("answered %v, want REFUSED", header.RCode)
	}
	if bypassed.Load() {
		t.Error("a name every tunnel resolver refused went past the tunnel")
	}
}

func TestARefusalOfTheDevicesNetworkDoesNotKeepTheNameInside(t *testing.T) {
	home := netip.MustParseAddrPort("192.168.1.2:53")
	public := netip.MustParseAddrPort("1.1.1.1:53")
	replied := answer(t, "example.ru.", 7, "198.51.100.7")
	refused := coded(t, replied, dnsmessage.RCodeRefused)
	failed := coded(t, replied, dnsmessage.RCodeServerFailure)

	resolver, err := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{home, public},
		Tunnel: func(_ context.Context, network string, _ netip.AddrPort) (net.Conn, error) {
			return &stub{framed: network == "tcp", reply: func([]byte) []byte { return failed }}, nil
		},
		Bypass: func(_ context.Context, network string, address netip.AddrPort) (net.Conn, error) {
			reply := replied
			if address == home {
				reply = refused
			}
			return &stub{framed: network == "tcp", reply: func([]byte) []byte { return reply }}, nil
		},
		Local: func(address netip.Addr) bool { return address == home.Addr() },
	})
	if err != nil {
		t.Fatalf("the resolver was not built: %v", err)
	}

	if got := resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 7)); !bytes.Equal(got, replied) {
		t.Errorf("answered %v, want the answer from past the tunnel", got)
	}
	if resolver.Bypassed() != 1 {
		t.Errorf("bypassed = %d, want 1", resolver.Bypassed())
	}
}

func TestANameThatDoesNotExistEndsTheQuestion(t *testing.T) {
	missing := coded(t, answer(t, "example.ru.", 7, "198.51.100.7"), dnsmessage.RCodeNameError)
	var secondAsked atomic.Bool
	resolver, bypassed := twoTunnelUpstreams(t,
		func([]byte) []byte { return missing },
		func([]byte) []byte { secondAsked.Store(true); return nil })

	if got := resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 7)); !bytes.Equal(got, missing) {
		t.Errorf("answered %v, want NXDOMAIN as it came", got)
	}
	if secondAsked.Load() {
		t.Error("the next resolver was asked about a name the first said does not exist")
	}
	if bypassed.Load() {
		t.Error("a name the tunnel said does not exist went past the tunnel")
	}
}

// pastFailingTunnel builds a resolver whose two tunnel resolvers both answer
// [failed] and whose way past the tunnel is [past].
func pastFailingTunnel(t *testing.T, failed []byte, past Dial) *Resolver {
	t.Helper()
	resolver, err := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream: []netip.AddrPort{
			netip.MustParseAddrPort("198.18.0.53:53"),
			netip.MustParseAddrPort("198.18.0.54:53"),
		},
		Tunnel: func(_ context.Context, network string, _ netip.AddrPort) (net.Conn, error) {
			return &stub{framed: network == "tcp", reply: func([]byte) []byte { return failed }}, nil
		},
		Bypass: past,
	})
	if err != nil {
		t.Fatalf("the resolver was not built: %v", err)
	}
	return resolver
}

func TestEveryTunnelUpstreamFailingSendsTheNamePast(t *testing.T) {
	replied := answer(t, "example.ru.", 7, "198.51.100.7")
	outside := &stub{reply: func([]byte) []byte { return replied }}
	resolver := pastFailingTunnel(t, coded(t, replied, dnsmessage.RCodeServerFailure),
		func(context.Context, string, netip.AddrPort) (net.Conn, error) { return outside, nil })

	if got := resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 7)); !bytes.Equal(got, replied) {
		t.Errorf("answered %v, want the answer from past the tunnel", got)
	}
	if resolver.Bypassed() != 1 {
		t.Errorf("bypassed = %d, want 1", resolver.Bypassed())
	}
}

func TestATunnelFailureNothingPastAnswersIsPassedOn(t *testing.T) {
	failed := coded(t, answer(t, "example.ru.", 7, "198.51.100.7"), dnsmessage.RCodeServerFailure)
	outside := &stub{reply: func([]byte) []byte { return nil }}
	resolver := pastFailingTunnel(t, failed,
		func(context.Context, string, netip.AddrPort) (net.Conn, error) { return outside, nil })

	if got := resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 7)); !bytes.Equal(got, failed) {
		t.Errorf("answered %v, want the tunnel's SERVFAIL as it came", got)
	}
	if len(outside.questions()) == 0 {
		t.Error("the name was not asked past the tunnel")
	}
	if resolver.Failed() != 0 {
		t.Errorf("failed = %d, want 0", resolver.Failed())
	}
}

func TestATunnelFailureWithoutAWayPastIsPassedOn(t *testing.T) {
	failed := coded(t, answer(t, "example.ru.", 7, "198.51.100.7"), dnsmessage.RCodeServerFailure)
	resolver := pastFailingTunnel(t, failed, nil)

	if got := resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 7)); !bytes.Equal(got, failed) {
		t.Errorf("answered %v, want the tunnel's SERVFAIL as it came", got)
	}
}

func TestAnOnionNameTheTunnelFailsIsNotAskedPastIt(t *testing.T) {
	failed := coded(t, answer(t, "site.onion.", 5, "198.51.100.7"), dnsmessage.RCodeServerFailure)
	var bypassed atomic.Bool
	resolver := pastFailingTunnel(t, failed,
		func(context.Context, string, netip.AddrPort) (net.Conn, error) {
			bypassed.Store(true)
			return nil, errors.New("the open path should not have been taken")
		})

	if got := resolver.Exchange(context.Background(), "udp", query(t, "site.onion.", 5)); !bytes.Equal(got, failed) {
		t.Errorf("answered %v, want the tunnel's SERVFAIL as it came", got)
	}
	if bypassed.Load() {
		t.Error("an onion name went past the tunnel")
	}
}

func TestARecordedNameIsAnsweredWithNobodyAsked(t *testing.T) {
	const name = "api.stand.example."
	asking := func(kind dnsmessage.Type) []byte {
		query, err := Query(name, kind)
		if err != nil {
			t.Fatal(err)
		}
		return query
	}
	for _, check := range []struct {
		title  string
		kind   dnsmessage.Type
		banned bool
		want   []string
		goesUp bool
	}{
		{title: "the recorded family", kind: dnsmessage.TypeA, want: []string{"192.0.2.40"}},
		{title: "the other family", kind: dnsmessage.TypeAAAA},
		{title: "the service record", kind: dnsmessage.TypeHTTPS},
		{title: "a refused name", kind: dnsmessage.TypeA, banned: true, goesUp: true},
	} {
		t.Run(check.title, func(t *testing.T) {
			upstream := &stub{reply: func([]byte) []byte { return nil }}
			var observed [][]byte
			resolver, err := New(Config{
				Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
				Upstream:  []netip.AddrPort{netip.MustParseAddrPort(upstreamAddress)},
				Tunnel:    func(context.Context, string, netip.AddrPort) (net.Conn, error) { return upstream, nil },
				Records:   dnsrecord.New([]dnsrecord.Record{{Name: name, IPv4: "192.0.2.40"}}),
				Refused:   func(asked string) bool { return check.banned && asked == "api.stand.example" },
				Observe: func() func([]byte) {
					return func(payload []byte) { observed = append(observed, payload) }
				},
			})
			if err != nil {
				t.Fatal(err)
			}
			defer resolver.Close()

			query := asking(check.kind)
			answer := resolver.Exchange(context.Background(), "udp", query)
			if goesUp := len(upstream.questions()) > 0; goesUp != check.goesUp {
				t.Errorf("a question went out = %v, want %v", goesUp, check.goesUp)
			}
			if check.goesUp {
				return
			}
			if !dnswire.Answers(query, answer) || dnswire.Unanswered(answer) {
				t.Error("the name went without an answer")
			}
			var got []string
			_, records := Records(answer)
			for _, record := range records {
				got = append(got, record.Address.String())
			}
			if !slices.Equal(got, check.want) {
				t.Errorf("answered %v, want %v", got, check.want)
			}
			if len(observed) != 1 {
				t.Errorf("the classifier saw %d answers, want one", len(observed))
			}
		})
	}
}

func TestNoCacheKeepsAnAddressLongerThanItsNameIsHeld(t *testing.T) {
	replied := answer(t, "example.ru.", 0x1234, "198.51.100.7")
	binary.BigEndian.PutUint32(replied[bytes.Index(replied, []byte{0, 0, 2, 88}):], 3600)
	upstream := &stub{reply: func([]byte) []byte { return replied }}
	resolver, _ := forwarder(t, upstream)

	_, records := Records(resolver.Exchange(context.Background(), "udp", query(t, "example.ru.", 0x1234)))
	if len(records) != 1 || records[0].TTL != dnswire.MaximumLifetime {
		t.Errorf("the answer carries %v, want %v", records, dnswire.MaximumLifetime)
	}
}
