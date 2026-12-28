// Package serverdns finds the addresses of a VPN server by name through encrypted resolvers, so a network that
// rewrites the name cannot steer the tunnel to an address of its choosing. A resolver is named by its address alone,
// as its own name would be asked of the very network this avoids.
package serverdns

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"math/rand/v2"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"slices"
	"strings"
	"time"

	"golang.org/x/net/dns/dnsmessage"

	"verqis.local/netkit/dnswire"
	"verqis.local/netkit/doh"
	"verqis.local/netkit/exchange"
	"verqis.local/netkit/failover"
)

type Kind int

const (
	// TLS is RFC 7858.
	TLS Kind = iota
	// HTTPS is RFC 8484.
	HTTPS
)

type Upstream struct {
	Kind    Kind
	Address netip.AddrPort
}

func (u Upstream) String() string {
	if u.Kind == HTTPS {
		return "https://" + u.Address.String() + doh.Path
	}
	return "tls://" + u.Address.String()
}

// ErrNotLiteral is an upstream named by anything but an address.
var ErrNotLiteral = errors.New("serverdns: the resolver is not an address")

// ParseUpstream reads `tls://address[:port]` or `https://address[:port][/dns-query]`.
func ParseUpstream(text string) (Upstream, error) {
	parsed, err := url.Parse(strings.TrimSpace(text))
	if err != nil {
		return Upstream{}, err
	}
	var upstream Upstream
	var port uint16
	switch strings.ToLower(parsed.Scheme) {
	case "tls":
		upstream.Kind, port = TLS, 853
		if parsed.Path != "" {
			return Upstream{}, fmt.Errorf("serverdns: a path on %q", text)
		}
	case "https":
		upstream.Kind, port = HTTPS, 443
		if parsed.Path != "" && parsed.Path != doh.Path {
			return Upstream{}, fmt.Errorf("serverdns: %q is not %s", parsed.Path, doh.Path)
		}
	default:
		return Upstream{}, fmt.Errorf("serverdns: unknown scheme in %q", text)
	}
	if parsed.RawQuery != "" || parsed.User != nil {
		return Upstream{}, fmt.Errorf("serverdns: more than an address in %q", text)
	}
	address, err := netip.ParseAddr(parsed.Hostname())
	if err != nil {
		return Upstream{}, ErrNotLiteral
	}
	if given := parsed.Port(); given != "" {
		var number uint64
		if _, err := fmt.Sscan(given, &number); err != nil || number == 0 || number > 65535 {
			return Upstream{}, fmt.Errorf("serverdns: port %q", given)
		}
		port = uint16(number)
	}
	upstream.Address = netip.AddrPortFrom(address.Unmap(), port)
	return upstream, nil
}

// Builtin is asked when nobody named a resolver: four operators over both
// ports, so one blocked operator or one blocked port leaves the others.
var Builtin = mustParse(
	"https://1.1.1.1/dns-query",
	"tls://8.8.8.8",
	"https://9.9.9.9/dns-query",
	"tls://94.140.14.140",
)

// Upstreams reads [named] in order and puts [Builtin] after them, each once. A
// text that names no resolver is reported and skipped, so one bad entry of a
// subscription does not leave the name to the network.
func Upstreams(named []string) ([]Upstream, error) {
	upstreams := make([]Upstream, 0, len(named)+len(Builtin))
	seen := make(map[Upstream]bool, cap(upstreams))
	var failures []error
	add := func(upstream Upstream) {
		if !seen[upstream] {
			seen[upstream] = true
			upstreams = append(upstreams, upstream)
		}
	}
	for _, text := range named {
		if strings.TrimSpace(text) == "" {
			continue
		}
		upstream, err := ParseUpstream(text)
		if err != nil {
			failures = append(failures, err)
			continue
		}
		add(upstream)
	}
	for _, upstream := range Builtin {
		add(upstream)
	}
	return upstreams, errors.Join(failures...)
}

func mustParse(texts ...string) []Upstream {
	upstreams := make([]Upstream, 0, len(texts))
	for _, text := range texts {
		upstream, err := ParseUpstream(text)
		if err != nil {
			panic(err)
		}
		upstreams = append(upstreams, upstream)
	}
	return upstreams
}

// Dial opens a connection to an upstream by the way the caller chose: on
// Android a socket kept out of the tunnel, on the desktop one bound to the
// physical interface.
type Dial func(ctx context.Context, network string, address netip.AddrPort) (net.Conn, error)

// System is the network's own resolver, asked when no encrypted one answered.
type System func(ctx context.Context, host string) ([]netip.Addr, error)

// Default timing. A server name is asked before a tunnel exists, so a round
// may cost a few seconds, not the minute a broken network would take.
const (
	DefaultRounds = 3
	DefaultWait   = time.Second
	askTimeout    = 5 * time.Second
	payloadSize   = 1232

	// otherFamilyWait is the wait for the other family once one answered. RFC 8305 takes 50 ms, but a lost family here means that network failing.
	otherFamilyWait = 500 * time.Millisecond
)

// ErrNoSuchName is a name an encrypted resolver said does not exist. It ends
// the rounds but not the lookup: a name only the local network knows, such as
// a home server's, is still the network's to answer.
var ErrNoSuchName = errors.New("serverdns: no such name")

// Families is which address families the network a lookup leaves by reaches.
// Neither is no word on either: every address counts.
type Families struct{ IPv4, IPv6 bool }

func (f Families) reaches(address netip.Addr) bool {
	if !f.IPv4 && !f.IPv6 {
		return true
	}
	return address.Is4() && f.IPv4 || address.Is6() && f.IPv6
}

// Resolver is safe for concurrent use once built.
type Resolver struct {
	Upstreams []Upstream
	Dial      Dial
	// System is asked last, nil leaves a failure a failure.
	System System
	// Families is read once a question, nil knows neither family.
	Families func() Families
	Rounds   int
	Wait     time.Duration

	order failover.Order[Upstream]
	roots *x509.CertPool
}

// Answer is what a lookup found and who said so, for the log.
type Answer struct {
	Addresses []netip.Addr
	By        string
}

// SystemSource names the network's resolver in [Answer.By].
const SystemSource = "system"

// Lookup answers [host] itself when it is an address.
func (r *Resolver) Lookup(ctx context.Context, host string) (Answer, error) {
	if literal, err := netip.ParseAddr(strings.Trim(host, "[]")); err == nil {
		return Answer{Addresses: []netip.Addr{literal.Unmap()}, By: "literal"}, nil
	}
	rounds := r.Rounds
	if rounds <= 0 {
		rounds = DefaultRounds
	}
	wait := r.Wait
	if wait <= 0 {
		wait = DefaultWait
	}
	var failures []error
	if len(r.Upstreams) > 0 && r.Dial != nil {
		for round := range rounds {
			if round > 0 {
				select {
				case <-ctx.Done():
					return Answer{}, errors.Join(append(failures, ctx.Err())...)
				case <-time.After(wait << (round - 1)):
				}
			}
			answer, err := r.round(ctx, host)
			if err == nil {
				return answer, nil
			}
			failures = append(failures, err)
			if errors.Is(err, ErrNoSuchName) {
				break
			}
		}
	}
	if r.System == nil {
		return Answer{}, errors.Join(append(failures, errors.New("serverdns: nobody answered"))...)
	}
	addresses, err := r.System(ctx, host)
	if err != nil {
		return Answer{}, errors.Join(append(failures, err)...)
	}
	if len(addresses) == 0 {
		return Answer{}, errors.Join(append(failures, errors.New("serverdns: the system resolver found nothing"))...)
	}
	return Answer{Addresses: addresses, By: SystemSource}, nil
}

type reply struct {
	upstream  Upstream
	addresses []netip.Addr
	err       error
}

// round asks every upstream, each [failover.Stagger] after the one before or at
// once when all earlier ones failed, and keeps the first that answered.
func (r *Resolver) round(ctx context.Context, host string) (Answer, error) {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	upstreams, generation := r.order.Of(r.Upstreams)
	replies := make(chan reply, len(upstreams))
	next := time.NewTimer(0)
	defer next.Stop()
	started, answered := 0, 0
	var failures []error
	for {
		select {
		case <-next.C:
			upstream := upstreams[started]
			started++
			go func() {
				addresses, err := r.ask(ctx, upstream, host)
				replies <- reply{upstream, addresses, err}
			}()
			if started < len(upstreams) {
				next.Reset(failover.Stagger)
			}
		case got := <-replies:
			answered++
			if got.err == nil {
				return Answer{Addresses: got.addresses, By: got.upstream.String()}, nil
			}
			if errors.Is(got.err, ErrNoSuchName) {
				return Answer{}, got.err
			}
			r.order.Failed(generation, got.upstream)
			failures = append(failures, fmt.Errorf("%s: %w", got.upstream, got.err))
			if answered < started {
				continue
			}
			if started == len(upstreams) {
				return Answer{}, errors.Join(failures...)
			}
			next.Reset(0)
		case <-ctx.Done():
			return Answer{}, errors.Join(append(failures, ctx.Err())...)
		}
	}
}

// ask puts both families to one upstream. Either family answering is enough,
// unless the network is known to reach only the other one.
func (r *Resolver) ask(ctx context.Context, upstream Upstream, host string) ([]netip.Addr, error) {
	ctx, cancel := context.WithTimeout(ctx, askTimeout)
	defer cancel()
	var reach Families
	if r.Families != nil {
		reach = r.Families()
	}
	type family struct {
		addresses []netip.Addr
		err       error
	}
	kinds := []dnsmessage.Type{dnsmessage.TypeA, dnsmessage.TypeAAAA}
	results := make(chan family, len(kinds))
	for _, kind := range kinds {
		go func() {
			addresses, err := r.askFamily(ctx, upstream, host, kind)
			results <- family{addresses, err}
		}()
	}
	var addresses []netip.Addr
	var failures []error
	nameless := 0
	var grace <-chan time.Time
collect:
	for range kinds {
		var got family
		select {
		case got = <-results:
		case <-grace:
			break collect
		}
		switch {
		case got.err == nil:
			addresses = append(addresses, got.addresses...)
			if grace == nil && slices.ContainsFunc(addresses, reach.reaches) {
				if reach.IPv4 != reach.IPv6 {
					break collect
				}
				timer := time.NewTimer(otherFamilyWait)
				defer timer.Stop()
				grace = timer.C
			}
		case errors.Is(got.err, ErrNoSuchName):
			nameless++
		default:
			failures = append(failures, got.err)
		}
	}
	if slices.ContainsFunc(addresses, reach.reaches) {
		return addresses, nil
	}
	if len(addresses) > 0 {
		return nil, errors.Join(append(failures, errors.New("only addresses of a family the network does not reach"))...)
	}
	if nameless == len(kinds) {
		return nil, ErrNoSuchName
	}
	if len(failures) == 0 {
		return nil, errors.New("no address records")
	}
	return nil, errors.Join(failures...)
}

func (r *Resolver) askFamily(ctx context.Context, upstream Upstream, host string, kind dnsmessage.Type) ([]netip.Addr, error) {
	query, err := dnswire.Query(uint16(rand.Uint32()), host, kind, payloadSize)
	if err != nil {
		return nil, err
	}
	var response []byte
	if upstream.Kind == HTTPS {
		response, err = r.overHTTPS(ctx, upstream, query)
	} else {
		response, err = r.overTLS(ctx, upstream, query)
	}
	if err != nil {
		return nil, err
	}
	var parser dnsmessage.Parser
	header, err := parser.Start(response)
	if err != nil || !dnswire.Matches(query, header, &parser) {
		return nil, errors.New("not an answer to the question")
	}
	switch header.RCode {
	case dnsmessage.RCodeSuccess:
	case dnsmessage.RCodeNameError:
		return nil, ErrNoSuchName
	default:
		return nil, fmt.Errorf("the resolver answered %v", header.RCode)
	}
	var addresses []netip.Addr
	for _, record := range dnswire.AnswerRecords(&parser) {
		addresses = append(addresses, record.Address.Unmap())
	}
	return addresses, nil
}

func (r *Resolver) tlsConfig(upstream Upstream) *tls.Config {
	// A literal in ServerName sends no SNI and verifies the IP SAN instead.
	return &tls.Config{ServerName: upstream.Address.Addr().String(), RootCAs: r.roots}
}

func (r *Resolver) overTLS(ctx context.Context, upstream Upstream, query []byte) ([]byte, error) {
	plain, err := r.Dial(ctx, "tcp", upstream.Address)
	if err != nil {
		return nil, err
	}
	secure := tls.Client(plain, r.tlsConfig(upstream))
	defer secure.Close()
	if deadline, ok := ctx.Deadline(); ok {
		if err := plain.SetDeadline(deadline); err != nil {
			return nil, err
		}
	}
	if err := secure.HandshakeContext(ctx); err != nil {
		return nil, err
	}
	return exchange.Over(ctx, secure, func(connection *tls.Conn) ([]byte, error) {
		framed := binary.BigEndian.AppendUint16(nil, uint16(len(query)))
		if _, err := connection.Write(append(framed, query...)); err != nil {
			return nil, err
		}
		var length [2]byte
		if _, err := io.ReadFull(connection, length[:]); err != nil {
			return nil, err
		}
		response := make([]byte, binary.BigEndian.Uint16(length[:]))
		_, err := io.ReadFull(connection, response)
		return response, err
	})
}

func (r *Resolver) overHTTPS(ctx context.Context, upstream Upstream, query []byte) ([]byte, error) {
	transport := &http.Transport{
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			return r.Dial(ctx, "tcp", upstream.Address)
		},
		TLSClientConfig:   r.tlsConfig(upstream),
		ForceAttemptHTTP2: true,
	}
	defer transport.CloseIdleConnections()
	client := &http.Client{Transport: transport, CheckRedirect: doh.CheckRedirect}
	return doh.Exchange(ctx, client, upstream.Address.String(), query)
}
