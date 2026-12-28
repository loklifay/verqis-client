package telegram

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"net/url"
	"slices"
	"strconv"
	"sync"
	"sync/atomic"
	"time"

	"verqis.local/netkit/failover"
)

const (
	// How long the client's handshake is waited for, a flow that never sends one is not Telegram.
	handshakeTimeout = 10 * time.Second

	// How long the WebSocket endpoint is given to connect and upgrade.
	dialTimeout = 15 * time.Second

	// The size a read off either side is done in.
	relayBuffer = 32 * 1024

	// How long an endpoint that upgraded but carried nothing for a datacenter is left out, as it may be up again.
	deadFor = 10 * time.Minute

	// A client leaving sooner says nothing of the endpoint, as it drops its parallel connections.
	patience = 3 * time.Second
)

// Dialer opens a protected connection that leaves past the tunnel, resolving a
// name where one is given. It is the caller's, so the WebSocket travels the way
// the caller's other flows do.
type Dialer interface {
	Dial(ctx context.Context, hostport string) (net.Conn, error)
}

// Relay bridges Telegram flows whose datacenter is blocked to the same content
// over a WebSocket to `kwsN.web.telegram.org`.
type Relay struct {
	dialer Dialer
	log    func(string)

	endpoints Endpoints

	// The hosts of [Endpoints.Workers], which are asked on a path of their own.
	workers map[string]struct{}

	// Whether a flow that reached no endpoint was said, once a session: a line per flow would record Telegram use.
	saidUnreached atomic.Bool

	// Upgraded but silent fronts, skipped for [deadFor] per datacenter, as a Worker failing one may reach the others.
	mu   sync.Mutex
	dead map[deadEndpoint]time.Time
	now  func() time.Time

	// The authorities the endpoints are verified against, nil for the system's.
	roots *x509.CertPool

	// Endpoints that did not connect, asked last for a while, or every flow would wait out a silent front again.
	order failover.Order[string]
}

// Endpoints are what the relay tries before the direct `kwsN.web.telegram.org`,
// in this order. Where a network poisons DNS for telegram.org, a host on
// Cloudflare still resolves to a reachable edge.
type Endpoints struct {
	// Base domains of the person's own zone: `kwsN.<base>`.
	Fronting []string `json:"fronting"`

	// Hosts of the person's own Cloudflare Worker, which opens TCP to the
	// datacenter address it is given.
	Workers []string `json:"workers"`

	// Base domains shared by a community, last of the fronts: whoever runs
	// them sees when Telegram is used, if not what it carries.
	Community []string `json:"community"`
}

func New(dialer Dialer, endpoints Endpoints, log func(string)) *Relay {
	if log == nil {
		log = func(string) {}
	}
	workers := make(map[string]struct{}, len(endpoints.Workers))
	for _, host := range endpoints.Workers {
		workers[host] = struct{}{}
	}
	return &Relay{
		dialer:    dialer,
		endpoints: endpoints,
		workers:   workers,
		log:       log,
		dead:      map[deadEndpoint]time.Time{},
		now:       time.Now,
	}
}

type deadEndpoint struct {
	domain string
	dc     int
}

// markDead sets [domain] aside for [dc], unless it was reached on a network the device has since left.
func (r *Relay) markDead(on failover.Generation, domain string, dc int) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if on != r.order.Generation() {
		return
	}
	key := deadEndpoint{domain, dc}
	if _, seen := r.dead[key]; !seen {
		kind, ordinal := r.endpointOf(domain, dc)
		r.log(fmt.Sprintf(
			"the telegram relay is setting aside %s endpoint %d for datacenter %d, which carried nothing",
			kind, ordinal, dc,
		))
	}
	r.dead[key] = r.now()
}

// endpointOf names [domain] by its kind and its place among the configured
// ones, counted from one. The log is given these instead of the host: a zone or
// a Worker of the person's own names them.
func (r *Relay) endpointOf(domain string, dc int) (kind string, ordinal int) {
	if domain == directEndpoint(dc) {
		return KindDirect, 1
	}
	if index := slices.Index(r.endpoints.Workers, domain); index >= 0 {
		return KindWorker, index + 1
	}
	for index, base := range r.endpoints.Fronting {
		if domain == frontedEndpoint(dc, base) {
			return KindFronting, index + 1
		}
	}
	for index, base := range r.endpoints.Community {
		if domain == frontedEndpoint(dc, base) {
			return KindCommunity, index + 1
		}
	}
	return KindCommunity, 0
}

func (r *Relay) isDead(domain string, dc int) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	key := deadEndpoint{domain, dc}
	at, dead := r.dead[key]
	if dead && r.now().Sub(at) >= deadFor {
		delete(r.dead, key)
		return false
	}
	return dead
}

// NetworkChanged forgets which endpoints failed to connect or carried nothing:
// what failed on the network the device left says nothing about this one.
func (r *Relay) NetworkChanged() {
	r.order.Reset()
	r.mu.Lock()
	defer r.mu.Unlock()
	clear(r.dead)
}

// Match answers the datacenter a destination belongs to, and whether it is one
// this relay can carry.
func (r *Relay) Match(address netip.Addr) (int, bool) {
	return datacenterOf(address)
}

// Serve takes a terminated client connection bound for datacenter [dc] and bridges it, closes the client on return and
// answers with the bytes that crossed each way. A connection that opens with no obfuscated handshake is not Telegram
// whatever address it dialled: it is left open, its bytes answered as [unclaimed] for the caller to carry.
func (r *Relay) Serve(
	ctx context.Context,
	dc int,
	destination netip.AddrPort,
	client net.Conn,
) (received int64, sent int64, unclaimed []byte) {
	opened := r.now()
	header := make([]byte, headerLen)
	_ = client.SetReadDeadline(time.Now().Add(handshakeTimeout))
	count, err := io.ReadFull(client, header)
	_ = client.SetReadDeadline(time.Time{})
	if err != nil {
		if count > 0 {
			return 0, 0, header[:count]
		}
		_ = client.Close()
		return 0, 0, nil
	}
	tag, clientCtx, err := clientContext(header)
	if err != nil {
		return 0, 0, header
	}
	defer client.Close()

	relayHeader, datacenterCtx, err := relayContext(tag, dc)
	if err != nil {
		r.log("the telegram relay could not build a handshake")
		return 0, 0, nil
	}
	split, err := newSplitter(tag, relayHeader)
	if err != nil {
		r.log("the telegram relay could not build a splitter")
		return 0, 0, nil
	}

	ws, err := r.connect(ctx, dc, destination.Addr())
	if err != nil {
		if !r.saidUnreached.Swap(true) {
			r.log(fmt.Sprintf("the telegram relay reached no endpoint for datacenter %d", dc))
		}
		return 0, 0, nil
	}
	defer ws.close()

	carried := r.bridge(ctx, client, ws, relayHeader, clientCtx, datacenterCtx, split)
	if carried.silent(r.now().Sub(opened)) && ws.endpoint != directEndpoint(dc) {
		r.markDead(ws.network, ws.endpoint, dc)
	}
	return carried.received, carried.sent, nil
}

type passage struct {
	received, sent int64
	// asked is a whole packet sent, answered is any message back, delivered or not.
	asked, answered bool
	left            bool
}

// silent answers whether the endpoint had time to answer a request and carried nothing.
func (p passage) silent(lasted time.Duration) bool {
	return p.asked && !p.answered && (!p.left || lasted >= patience)
}

// connect reaches the datacenter's WebSocket, trying the fronted endpoints
// before the direct one and returning the first that answers. [address] is
// the datacenter the client dialled, which a Worker connects to.
func (r *Relay) connect(ctx context.Context, dc int, address netip.Addr) (*webSocket, error) {
	var lastErr error
	domains, generation := r.candidates(dc)
	for _, domain := range domains {
		attempt, cancel := context.WithTimeout(ctx, dialTimeout)
		ws, err := r.connectTo(attempt, domain, r.pathTo(domain, dc, address))
		cancel()
		if err == nil {
			r.order.Answered(generation, domain)
			ws.endpoint, ws.network = domain, generation
			return ws, nil
		}
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		r.order.Failed(generation, domain)
		lastErr = err
	}
	if lastErr == nil {
		lastErr = errors.New("no telegram endpoint to reach")
	}
	return nil, lastErr
}

// candidates are the endpoints for a datacenter, fronted first: where the direct name is poisoned only they answer,
// and where it is not one failed fronted attempt is the whole cost. One that just failed to connect moves behind the rest.
func (r *Relay) candidates(dc int) ([]string, failover.Generation) {
	endpoints := r.endpoints
	domains := make([]string, 0,
		len(endpoints.Fronting)+len(endpoints.Workers)+len(endpoints.Community)+1)
	add := func(domain string) {
		if !r.isDead(domain, dc) && !slices.Contains(domains, domain) {
			domains = append(domains, domain)
		}
	}
	for _, base := range endpoints.Fronting {
		add(frontedEndpoint(dc, base))
	}
	for _, host := range endpoints.Workers {
		add(host)
	}
	for _, base := range endpoints.Community {
		add(frontedEndpoint(dc, base))
	}
	return r.order.Of(append(domains, directEndpoint(dc)))
}

// pathTo is the WebSocket path on [domain]: a Worker is told which datacenter
// to open, a zone fronting `kwsN` already is one.
func (r *Relay) pathTo(domain string, dc int, address netip.Addr) string {
	if _, worker := r.workers[domain]; !worker {
		return "/apiws"
	}
	address = address.Unmap()
	if !address.Is4() {
		address = workerAddresses[dc]
	}
	query := url.Values{}
	query.Set("dst", address.String())
	query.Set("dc", strconv.Itoa(dc))
	return "/apiws?" + query.Encode()
}

// workerAddresses stand in for a datacenter the client reached over IPv6: a
// Worker's TCP socket is not known to take an IPv6 literal. They are the
// addresses upstream's own zones point `kwsN` at.
var workerAddresses = map[int]netip.Addr{
	1: netip.MustParseAddr("149.154.175.50"),
	2: netip.MustParseAddr("149.154.167.51"),
	3: netip.MustParseAddr("149.154.175.100"),
	4: netip.MustParseAddr("149.154.167.91"),
	5: netip.MustParseAddr("149.154.171.5"),
}

// frontedEndpoint is the host of [dc] on a zone that fronts `kwsN` names.
func frontedEndpoint(dc int, base string) string {
	return fmt.Sprintf("kws%d.%s", dc, base)
}

// directEndpoint is Telegram's own WebSocket host for a datacenter, the last
// candidate and the one never retired: it is the floor the fronting falls back to.
func directEndpoint(dc int) string {
	return fmt.Sprintf("kws%d.web.telegram.org", dc)
}

// connectTo opens a protected TLS connection to one endpoint and upgrades it to
// a WebSocket. The SNI is the endpoint's own name — a fronted one is a Cloudflare
// zone the censor has no reason to block, not telegram.org.
func (r *Relay) connectTo(ctx context.Context, domain, path string) (*webSocket, error) {
	raw, err := r.dialer.Dial(ctx, net.JoinHostPort(domain, "443"))
	if err != nil {
		return nil, err
	}
	secured := tls.Client(raw, &tls.Config{ServerName: domain, RootCAs: r.roots})
	if err := secured.HandshakeContext(ctx); err != nil {
		_ = raw.Close()
		return nil, err
	}
	// The upgrade is bounded by the attempt too, or a front that finished TLS and went silent would hold the flow.
	stop := context.AfterFunc(ctx, func() { _ = raw.Close() })
	ws, err := dialWebSocket(secured, domain, path)
	if !stop() {
		_ = secured.Close()
		return nil, ctx.Err()
	}
	if err != nil {
		_ = secured.Close()
		return nil, err
	}
	return ws, nil
}

// bridge re-encrypts the two directions, one MTProto packet to a WebSocket message towards the datacenter. Either
// direction failing or [ctx] ending ends both.
func (r *Relay) bridge(
	ctx context.Context,
	client net.Conn,
	ws *webSocket,
	relayHeader []byte,
	clientCtx, datacenterCtx keystreams,
	split *splitter,
) (carried passage) {
	stop := context.AfterFunc(ctx, func() {
		ws.hurry()
		_ = client.Close()
	})
	defer stop()
	if ws.sendBinary(relayHeader) != nil {
		ws.cut()
		return carried
	}
	carried.sent = headerLen

	// Set by the side that ends first, as its end makes the other's reads fail too.
	var over atomic.Bool
	var group sync.WaitGroup
	group.Add(2)

	go func() {
		defer group.Done()
		buffer := make([]byte, relayBuffer)
		for {
			count, err := client.Read(buffer)
			if count > 0 {
				carried.sent += int64(count)
				chunk := buffer[:count]
				clientCtx.decrypt.XORKeyStream(chunk, chunk)
				datacenterCtx.encrypt.XORKeyStream(chunk, chunk)
				frames, refused := split.split(chunk)
				for _, frame := range frames {
					carried.asked = true
					if ws.sendBinary(frame) != nil {
						carried.left = !over.Swap(true) && ctx.Err() != nil
						ws.cut()
						_ = client.Close()
						return
					}
				}
				if refused != nil {
					carried.left = !over.Swap(true)
					_ = client.Close()
					ws.close()
					return
				}
			}
			if err != nil {
				carried.left = !over.Swap(true)
				if tail := split.flush(); len(tail) > 0 {
					_ = ws.sendBinary(tail)
				}
				ws.close()
				return
			}
		}
	}()

	go func() {
		defer group.Done()
		for {
			message, err := ws.receive()
			if len(message) > 0 {
				carried.answered = true
				datacenterCtx.decrypt.XORKeyStream(message, message)
				clientCtx.encrypt.XORKeyStream(message, message)
				if _, err := client.Write(message); err != nil {
					ws.close()
					return
				}
				carried.received += int64(len(message))
			}
			if err != nil || message == nil {
				over.Store(true)
				_ = client.Close()
				ws.close()
				return
			}
		}
	}()

	group.Wait()
	return carried
}
