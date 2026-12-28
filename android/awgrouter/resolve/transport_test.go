package resolve

import (
	"bytes"
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"net/netip"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"golang.org/x/net/dns/dnsmessage"
	"verqis.local/netkit/dnspad"
)

const secureUpstream = "1.1.1.1:853"

// An unsupported word such as `quic` is refused and never taken for the open
// transport.
func TestATransportWordIsEitherReadOrRefused(t *testing.T) {
	for word, expected := range map[string]Transport{
		"":      Plain,
		"plain": Plain,
		"tls":   TLS,
		"TLS":   TLS,
		"https": HTTPS,
	} {
		transport, err := ParseTransport(word)
		if err != nil {
			t.Fatalf("%q was not read: %v", word, err)
		}
		if transport != expected {
			t.Fatalf("%q was read as %v, wanted %v", word, transport, expected)
		}
	}

	for _, word := range []string{"quic", "h3", "nonsense"} {
		transport, err := ParseTransport(word)
		var unknown ErrUnknownTransport
		if !errors.As(err, &unknown) {
			t.Fatalf("%q was not refused: %v", word, err)
		}
		if transport != Plain {
			t.Fatalf("a refused word came back as %v", transport)
		}
	}
}

func TestEachTransportIsServedOnItsOwnPort(t *testing.T) {
	if Plain.DefaultPort() != 53 || TLS.DefaultPort() != 853 || HTTPS.DefaultPort() != 443 {
		t.Fatalf(
			"the ports are %d, %d and %d",
			Plain.DefaultPort(), TLS.DefaultPort(), HTTPS.DefaultPort(),
		)
	}
	if Plain.Encrypted() || !TLS.Encrypted() || !HTTPS.Encrypted() {
		t.Fatal("the transports disagree about which of them hide a name")
	}
}

func secureKey(pastTunnel bool) connectionKey {
	return connectionKey{
		address:    netip.MustParseAddrPort(secureUpstream),
		pastTunnel: pastTunnel,
	}
}

func TestTheTwoWaysOutNeverShareAConnection(t *testing.T) {
	pool := newEncrypted()
	inside := &stub{}

	pool.idle.Give(secureKey(false), inside, 0)

	if taken(pool, secureKey(true)) != nil {
		t.Fatal("a connection made inside the tunnel was offered past it")
	}
	if taken(pool, secureKey(false)) != inside {
		t.Fatal("the connection made inside the tunnel went missing")
	}
}

func TestClosingGivesBackEveryHeldConnection(t *testing.T) {
	pool := newEncrypted()
	first, second := &stub{}, &stub{}
	pool.idle.Give(secureKey(false), first, 0)
	pool.idle.Give(secureKey(true), second, 0)

	pool.close()

	if !first.wasClosed() || !second.wasClosed() {
		t.Fatal("a held connection outlived the resolver")
	}
	if taken(pool, secureKey(false)) != nil || taken(pool, secureKey(true)) != nil {
		t.Fatal("a closed pool still hands out connections")
	}
}

func TestANetworkChangeAsksOverHTTPSThroughAFreshClient(t *testing.T) {
	pool := newEncrypted()
	before := pool.clientFor(secureKey(false), nil)

	pool.reset()

	if pool.clientFor(secureKey(false), nil) == before {
		t.Fatal("a query after the network changed went to the old client")
	}
}

// DNS over a stream is framed by two bytes of length in both directions.
func TestAFramedExchangeCarriesOneQueryAndOneAnswer(t *testing.T) {
	asked := query(t, "example.ru.", 0x2244)
	replied := answer(t, "example.ru.", 0x2244, "198.51.100.9")
	upstream := &stub{framed: true, reply: func([]byte) []byte { return replied }}

	got, err := framedExchange(context.Background(), upstream, asked)
	if err != nil {
		t.Fatalf("the exchange failed: %v", err)
	}
	if string(got) != string(replied) {
		t.Fatal("the answer came back changed")
	}
	if len(upstream.questions()) != 1 {
		t.Fatalf("the upstream was asked %d times", len(upstream.questions()))
	}
}

func TestADialThatNeverConnectsGivesUpInTime(t *testing.T) {
	pool := newEncrypted()
	hanging := func(ctx context.Context, _ string, _ netip.AddrPort) (net.Conn, error) {
		<-ctx.Done()
		return nil, ctx.Err()
	}

	started := time.Now()
	if connection, err := pool.dial(context.Background(), secureKey(false), hanging); err == nil || connection != nil {
		t.Fatal("a dial that never connected produced a connection")
	}
	if waited := time.Since(started); waited > upstreamTimeout+time.Second {
		t.Errorf("waited %v for a dial that never connected", waited)
	}
}

func TestADialOverHTTPSEndsWithItsQuery(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		pool := newEncrypted()
		var ended atomic.Bool
		release := make(chan struct{})
		defer close(release)
		hanging := func(ctx context.Context, _ string, _ netip.AddrPort) (net.Conn, error) {
			select {
			case <-ctx.Done():
				ended.Store(true)
				return nil, ctx.Err()
			case <-release:
				return nil, errors.New("the dial outlived its query")
			}
		}

		if answer := pool.overHTTPS(context.Background(), secureKey(false), hanging, []byte("query")); answer != nil {
			t.Errorf("answered %q by a resolver never reached", answer)
		}

		synctest.Wait()
		if !ended.Load() {
			t.Error("the dial went on after the query had failed")
		}
	})
}

func TestTheRetryAfterAPooledFailureDialsAfresh(t *testing.T) {
	pool := newEncrypted()
	key := secureKey(false)
	silent := func([]byte) []byte { return nil }
	pool.idle.Give(key, &stub{reply: silent}, 0)
	pool.idle.Give(key, &stub{reply: silent}, 0)
	dialled := 0
	refusing := func(context.Context, string, netip.AddrPort) (net.Conn, error) {
		dialled++
		return nil, errors.New("refused")
	}

	if answer := pool.overTLS(context.Background(), key, refusing, []byte("query")); answer != nil {
		t.Fatalf("answered %q with nothing answering", answer)
	}
	if dialled != 1 {
		t.Errorf("dialled %d times, want the retry to dial once", dialled)
	}
	if taken(pool, key) == nil || taken(pool, key) != nil {
		t.Error("the pool does not hold exactly the one connection the retry passed over")
	}
}

func TestACancelledQueryOnAPooledConnectionEndsAndIsNotKept(t *testing.T) {
	pool := newEncrypted()
	key := secureKey(false)
	silent, heard := silentUpstream()
	pool.idle.Give(key, silent, 0)
	dialled := 0
	counting := func(context.Context, string, netip.AddrPort) (net.Conn, error) {
		dialled++
		return nil, errors.New("refused")
	}
	ctx, cancel := context.WithCancel(context.Background())

	answered := make(chan []byte)
	go func() { answered <- pool.overTLS(ctx, key, counting, []byte("query")) }()
	<-heard
	started := time.Now()
	cancel()

	if got := <-answered; got != nil {
		t.Errorf("answered %q for a query given up on", got)
	}
	if waited := time.Since(started); waited > upstreamTimeout/2 {
		t.Errorf("waited %v after the cancellation", waited)
	}
	if dialled != 0 {
		t.Errorf("dialled %d times for a query given up on", dialled)
	}
	if taken(pool, key) != nil {
		t.Error("the connection the cancellation closed went back to the pool")
	}
}

func taken(pool *encrypted, key connectionKey) net.Conn {
	connection, _, _ := pool.idle.Take(key)
	return connection
}

type recordingDoH struct {
	reply func(query []byte) []byte
	asked [][]byte
}

func (r *recordingDoH) RoundTrip(request *http.Request) (*http.Response, error) {
	payload, err := io.ReadAll(request.Body)
	if err != nil {
		return nil, err
	}
	r.asked = append(r.asked, payload)
	return &http.Response{
		StatusCode: http.StatusOK,
		Header:     make(http.Header),
		Body:       io.NopCloser(bytes.NewReader(r.reply(payload))),
		Request:    request,
	}, nil
}

func TestAnEncryptedQueryIsPaddedAndTheStubGetsItsAnswerBare(t *testing.T) {
	asked := query(t, "example.ru.", 0x1234)
	replied := answer(t, "example.ru.", 0x1234, "198.51.100.7")
	upstream := netip.MustParseAddrPort("1.1.1.1:443")
	resolver, err := New(Config{
		Addresses: []netip.Addr{netip.MustParseAddr("198.18.0.53")},
		Upstream:  []netip.AddrPort{upstream},
		Transport: HTTPS,
		Tunnel: func(context.Context, string, netip.AddrPort) (net.Conn, error) {
			return nil, errors.New("the fake transport dials nothing")
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	defer resolver.Close()
	doh := &recordingDoH{reply: func([]byte) []byte {
		padded, _, err := dnspad.Query(replied)
		if err != nil {
			t.Fatal(err)
		}
		return padded
	}}
	resolver.secure.clients[connectionKey{address: upstream}] = &http.Client{Transport: doh}

	got := resolver.Exchange(context.Background(), "udp", asked)

	if len(doh.asked) != 1 || len(doh.asked[0])%dnspad.Block != 0 {
		t.Fatalf("asked %d queries, the first %d bytes long; want one padded to %d",
			len(doh.asked), len(doh.asked[0]), dnspad.Block)
	}
	var message dnsmessage.Message
	if err := message.Unpack(got); err != nil {
		t.Fatal(err)
	}
	if message.ID != 0x1234 || len(message.Answers) != 1 || len(message.Additionals) != 0 {
		t.Fatalf("the stub got %+v, want its one record without the OPT record it never sent", message)
	}
}
