package resolve

import (
	"context"
	"crypto/tls"
	"fmt"
	"net"
	"net/http"
	"net/netip"
	"strings"
	"sync"
	"time"

	"verqis.local/enginecommon"
	"verqis.local/netkit/doh"
	"verqis.local/netkit/exchange"
	"verqis.local/netkit/idlepool"
)

// Transport is how the resolver upstream is reached. The names are the ones the
// client writes into the config and the desktop service reads.
type Transport int

const (
	// Plain is UDP or TCP on 53, and whatever the network makes of it.
	Plain Transport = iota

	// TLS is RFC 7858 — the ordinary DNS message inside a TLS connection.
	TLS

	// HTTPS is RFC 8484 — the same message as the body of a POST.
	HTTPS
)

// ErrUnknownTransport is a word this build does not carry. It is never taken for
// [Plain], so a query never leaves in the open under an «encrypted» setting.
type ErrUnknownTransport string

func (e ErrUnknownTransport) Error() string {
	return fmt.Sprintf("resolve: unknown transport %q", string(e))
}

// ParseTransport reads the word the client sent, an empty one is [Plain].
// `quic` is refused because this build has no QUIC stack.
func ParseTransport(name string) (Transport, error) {
	switch strings.TrimSpace(strings.ToLower(name)) {
	case "", "plain":
		return Plain, nil
	case "tls":
		return TLS, nil
	case "https":
		return HTTPS, nil
	default:
		return Plain, ErrUnknownTransport(name)
	}
}

// Encrypted answers whether the query is carried over TLS or HTTPS.
func (t Transport) Encrypted() bool { return t != Plain }

// DefaultPort is where this transport is served, for an upstream that came
// as an address alone.
func (t Transport) DefaultPort() uint16 {
	switch t {
	case TLS:
		return 853
	case HTTPS:
		return 443
	default:
		return Port
	}
}

func (t Transport) String() string {
	switch t {
	case TLS:
		return "tls"
	case HTTPS:
		return "https"
	default:
		return "plain"
	}
}

const (
	// How long a connection is kept for the next query (RFC 7858).
	idleUpstream = 30 * time.Second

	// How many connections wait per upstream.
	idleConnections = 4
)

// encrypted carries the queries of one resolver over TLS or HTTPS. The pools are
// keyed by upstream and by which side of the tunnel the dial leaves by.
type encrypted struct {
	mutex sync.Mutex

	// Connections that answered and were given back.
	idle idlepool.Pool[connectionKey, net.Conn]

	// One HTTP client per key, `http.Transport` keeps its own connections.
	clients map[connectionKey]*http.Client
}

type connectionKey struct {
	address netip.AddrPort

	// Stands for the dial, which cannot be a key, so the two never mix.
	pastTunnel bool
}

func newEncrypted() *encrypted {
	return &encrypted{
		idle:    idlepool.Pool[connectionKey, net.Conn]{Idle: idleUpstream, Most: idleConnections},
		clients: map[connectionKey]*http.Client{},
	}
}

// exchange asks one upstream over the encrypted transport, nil when it did not
// answer, as on the plain path.
func (e *encrypted) exchange(
	ctx context.Context,
	transport Transport,
	dial Dial,
	pastTunnel bool,
	address netip.AddrPort,
	query []byte,
) []byte {
	key := connectionKey{address: address, pastTunnel: pastTunnel}
	if transport == HTTPS {
		return e.overHTTPS(ctx, key, dial, query)
	}
	return e.overTLS(ctx, key, dial, query)
}

func (e *encrypted) overTLS(
	ctx context.Context,
	key connectionKey,
	dial Dial,
	query []byte,
) []byte {
	answer, _ := idlepool.Exchange(ctx, &e.idle, key,
		func(ctx context.Context) (net.Conn, error) { return e.dial(ctx, key, dial) },
		func(connection net.Conn) ([]byte, error) {
			return framedExchange(ctx, connection, query)
		},
	)
	return answer
}

func (e *encrypted) dial(ctx context.Context, key connectionKey, dial Dial) (net.Conn, error) {
	// The deadline below holds only once connected, this bounds a dial into a dead tunnel.
	ctx, cancel := context.WithTimeout(ctx, upstreamTimeout)
	defer cancel()
	plain, err := dial(ctx, "tcp", key.address)
	if err != nil {
		return nil, err
	}
	if err := plain.SetDeadline(time.Now().Add(upstreamTimeout)); err != nil {
		plain.Close()
		return nil, err
	}
	// crypto/tls sends no SNI for an IP literal and verifies the certificate against its IP SAN.
	secure := tls.Client(plain, &tls.Config{ServerName: key.address.Addr().String()})
	if err := secure.HandshakeContext(ctx); err != nil {
		plain.Close()
		return nil, err
	}
	return secure, nil
}

// reset drops the connections held for later and the clients with them, so no
// HTTP/2 connection carries new queries over the old network.
func (e *encrypted) reset() {
	e.idle.Reset()
	e.dropClients()
}

// close drops every connection held for later.
func (e *encrypted) close() {
	e.idle.Close()
	e.dropClients()
}

func (e *encrypted) dropClients() {
	e.mutex.Lock()
	defer e.mutex.Unlock()
	for key, client := range e.clients {
		if transport, ok := client.Transport.(*http.Transport); ok {
			transport.CloseIdleConnections()
		}
		delete(e.clients, key)
	}
}

func (e *encrypted) overHTTPS(
	ctx context.Context,
	key connectionKey,
	dial Dial,
	query []byte,
) []byte {
	client := e.clientFor(key, dial)
	// The address, not a name: there is nothing to resolve a name with.
	answer, err := doh.Exchange(ctx, client, key.address.String(), query)
	if err != nil || len(answer) == 0 {
		return nil
	}
	return answer
}

func (e *encrypted) clientFor(key connectionKey, dial Dial) *http.Client {
	e.mutex.Lock()
	defer e.mutex.Unlock()
	if client, ok := e.clients[key]; ok {
		return client
	}
	client := &http.Client{
		Timeout:       upstreamTimeout,
		CheckRedirect: doh.CheckRedirect,
		Transport: &http.Transport{
			// Always the upstream and way out the client was made for, never the core's routing.
			DialContext: func(ctx context.Context, _ string, _ string) (net.Conn, error) {
				// The transport dials on a context no request ends, so a dead tunnel would hold the dial.
				ctx, cancel := context.WithTimeout(ctx, upstreamTimeout)
				defer cancel()
				return dial(ctx, "tcp", key.address)
			},
			ForceAttemptHTTP2:   true,
			MaxIdleConnsPerHost: 2,
			IdleConnTimeout:     idleUpstream,
			TLSHandshakeTimeout: upstreamTimeout,
		},
	}
	e.clients[key] = client
	return client
}

// framedExchange writes one query and reads one answer, both with a two-byte
// length prefix. A cancellation closes the connection, so a failure must not be pooled.
func framedExchange(ctx context.Context, connection net.Conn, query []byte) ([]byte, error) {
	if err := connection.SetDeadline(time.Now().Add(upstreamTimeout)); err != nil {
		return nil, err
	}
	return exchange.Over(ctx, connection, func(connection net.Conn) ([]byte, error) {
		return enginecommon.ExchangeFramed(connection, query)
	})
}
