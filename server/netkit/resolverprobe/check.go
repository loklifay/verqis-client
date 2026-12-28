package resolverprobe

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/binary"
	"errors"
	"fmt"
	"math/rand/v2"
	"net"
	"net/http"
	"net/http/httptrace"
	"net/netip"
	"sync/atomic"
	"time"

	"golang.org/x/net/dns/dnsmessage"

	"verqis.local/netkit/dnspad"
	"verqis.local/netkit/dnswire"
	"verqis.local/netkit/doh"
	"verqis.local/netkit/exchange"
)

// Transport is how [Check] carries its questions, in the words of the config.
type Transport string

const (
	TransportPlain Transport = "plain"
	TransportTLS   Transport = "tls"
	TransportHTTPS Transport = "https"

	// TransportQUIC is checked only over a [Carrier] of the caller's own: a
	// client here would put the QUIC stack into Android's router.
	TransportQUIC Transport = "quic"
)

// ErrTransport is a transport [Check] has no client for. It is never taken for
// plain: the question would leave in the open.
var ErrTransport = errors.New("the transport cannot be checked")

// Port is where a resolver serves this transport.
func (t Transport) Port() (uint16, error) {
	switch t {
	case TransportPlain:
		return Port, nil
	case TransportTLS, TransportQUIC:
		return 853, nil
	case TransportHTTPS:
		return 443, nil
	}
	return 0, fmt.Errorf("%w: %q", ErrTransport, string(t))
}

// The stages of a check in their order. Plain DNS has only the last.
const (
	StageConnection  = "connection"
	StageTLS         = "tls"
	StageCertificate = "certificate"
	StageAnswer      = "answer"
)

// Why a stage failed. The certificate stage alone uses the first three.
const (
	ReasonName      = "name"
	ReasonUntrusted = "untrusted"
	ReasonExpired   = "expired"

	// Nothing came back before the time ran out.
	ReasonSilent = "silent"

	// SERVFAIL or REFUSED, after which a session asks the other resolver.
	ReasonDeclined = "declined"

	// Something answered, and it was not a response to the question.
	ReasonForeign = "foreign"
	ReasonFailed  = "failed"
)

// Verdict is how far the first question got, in the shape every engine reports
// it in. An empty Stage is a question answered.
type Verdict struct {
	Stage  string `json:"stage,omitempty"`
	Reason string `json:"reason,omitempty"`

	// IssuedTo is a name the certificate does carry, with [ReasonName] only.
	IssuedTo string `json:"issuedTo,omitempty"`

	// FirstMillis spans the dial and the handshake too. RepeatMillis is the
	// same question over what the first left open, absent when it got no answer.
	FirstMillis  *int64 `json:"firstMillis,omitempty"`
	RepeatMillis *int64 `json:"repeatMillis,omitempty"`
}

// Carrier asks over one transport as a session does, keeping its connection
// between questions, and never falls back to another.
type Carrier interface {
	Ask(ctx context.Context, query []byte) ([]byte, error)
	Close()
}

// Check asks the resolver at [resolver] twice over [transport], each question
// under [timeout], and says at which stage the first one failed. Nil [roots]
// are the machine's. An error is a transport with no client here.
func Check(
	ctx context.Context, resolver netip.AddrPort, transport Transport, dial Dial, roots *x509.CertPool, timeout time.Duration,
) (Verdict, error) {
	resolver = netip.AddrPortFrom(resolver.Addr().Unmap(), resolver.Port())
	way := &Progress{}
	var asking Carrier
	switch transport {
	case TransportPlain:
		way.Reach(StageAnswer)
		asking = &plainCarrier{resolver: resolver, dial: dial}
	case TransportTLS:
		asking = &tlsCarrier{resolver: resolver, dial: dial, roots: roots, way: way}
	case TransportHTTPS:
		asking = newHTTPSCarrier(resolver, dial, roots, way)
	default:
		return Verdict{}, fmt.Errorf("%w: %q", ErrTransport, string(transport))
	}
	return CheckOver(ctx, asking, way, transport, timeout), nil
}

// CheckOver is [Check] over a carrier that reports its stages to [way]. It
// closes the carrier.
func CheckOver(
	ctx context.Context, asking Carrier, way *Progress, transport Transport, timeout time.Duration,
) Verdict {
	defer asking.Close()

	first, err := timed(ctx, asking, transport, timeout)
	if err != nil {
		return way.failed(err)
	}
	verdict := Verdict{FirstMillis: &first}
	if repeat, err := timed(ctx, asking, transport, timeout); err == nil {
		verdict.RepeatMillis = &repeat
	}
	return verdict
}

var (
	errDeclined = errors.New("the resolver declined the question")
	errForeign  = errors.New("the answer is no response to the question")
)

func timed(ctx context.Context, asking Carrier, transport Transport, timeout time.Duration) (int64, error) {
	query, err := questionFor(transport)
	if err != nil {
		return 0, err
	}
	ctx, cancel := context.WithTimeoutCause(ctx, timeout, ErrSilent)
	defer cancel()
	began := time.Now()
	answer, err := asking.Ask(ctx, query)
	took := time.Since(began).Milliseconds()
	switch {
	case err != nil:
		return 0, err
	case !dnswire.Answers(query, answer):
		return 0, errForeign
	case dnswire.Unanswered(answer):
		return 0, errDeclined
	}
	return took, nil
}

// questionFor is padded under an encrypted transport and has no identifier over
// HTTPS (RFC 8484) and QUIC (RFC 9250), as the questions of a session.
func questionFor(transport Transport) ([]byte, error) {
	id := uint16(rand.Uint32())
	if transport == TransportHTTPS || transport == TransportQUIC {
		id = 0
	}
	query, err := dnswire.Query(id, probeName, dnsmessage.TypeA, 0)
	if err != nil || transport == TransportPlain {
		return query, err
	}
	padded, _, err := dnspad.Query(query)
	return padded, err
}

// Progress is the stage under way. An abandoned dial of the HTTP client may
// still report to it.
type Progress struct {
	stage atomic.Value
	heard atomic.Bool
}

func (p *Progress) Reach(stage string) { p.stage.Store(stage) }

func (p *Progress) failed(err error) Verdict {
	var refused *tls.CertificateVerificationError
	if errors.As(err, &refused) {
		return certificateVerdict(refused)
	}
	stage, ok := p.stage.Load().(string)
	if !ok {
		stage = StageConnection
	}
	return Verdict{Stage: stage, Reason: p.reasonOf(err)}
}

func (p *Progress) reasonOf(err error) string {
	var network net.Error
	switch {
	case errors.Is(err, errDeclined):
		return ReasonDeclined
	case errors.Is(err, errForeign):
		return ReasonForeign
	case errors.Is(err, ErrSilent), errors.Is(err, context.DeadlineExceeded),
		errors.As(err, &network) && network.Timeout():
		return ReasonSilent
	case p.heard.Load():
		return ReasonForeign
	}
	return ReasonFailed
}

func certificateVerdict(refused *tls.CertificateVerificationError) Verdict {
	verdict := Verdict{Stage: StageCertificate, Reason: ReasonFailed}
	var (
		name      x509.HostnameError
		authority x509.UnknownAuthorityError
		invalid   x509.CertificateInvalidError
	)
	switch {
	case errors.As(refused.Err, &name):
		verdict.Reason = ReasonName
		if len(refused.UnverifiedCertificates) > 0 {
			verdict.IssuedTo = issuedTo(refused.UnverifiedCertificates[0])
		}
	case errors.As(refused.Err, &authority):
		verdict.Reason = ReasonUntrusted
	case errors.As(refused.Err, &invalid) && invalid.Reason == x509.Expired:
		verdict.Reason = ReasonExpired
	}
	return verdict
}

// longestName bounds what a stranger's certificate puts on the screen.
const longestName = 253

func issuedTo(certificate *x509.Certificate) string {
	for _, name := range certificate.DNSNames {
		if len(name) <= longestName {
			return name
		}
	}
	if len(certificate.IPAddresses) > 0 {
		return certificate.IPAddresses[0].String()
	}
	return ""
}

type plainCarrier struct {
	resolver   netip.AddrPort
	dial       Dial
	connection net.Conn
}

func (c *plainCarrier) Ask(ctx context.Context, query []byte) ([]byte, error) {
	if c.connection == nil {
		connection, err := c.dial(ctx, networkOf(false), c.resolver)
		if err != nil {
			return nil, err
		}
		c.connection = connection
	}
	return exchange.Over(ctx, c.connection, func(connection net.Conn) ([]byte, error) {
		if _, err := connection.Write(query); err != nil {
			return nil, err
		}
		resending, answered := context.WithCancel(ctx)
		defer answered()
		go exchange.Resending(resending, connection, query)
		buffer := make([]byte, 1<<16)
		for {
			size, err := readOne(connection, buffer, false)
			if err != nil {
				return nil, err
			}
			if dnswire.Answers(query, buffer[:size]) {
				return buffer[:size], nil
			}
		}
	})
}

func (c *plainCarrier) Close() {
	if c.connection != nil {
		_ = c.connection.Close()
	}
}

// clientTLS checks the certificate against the address: crypto/tls matches an
// IP literal with the IP names and sends no SNI for it.
func clientTLS(roots *x509.CertPool) *tls.Config {
	return &tls.Config{RootCAs: roots, MinVersion: tls.VersionTLS12}
}

type tlsCarrier struct {
	resolver   netip.AddrPort
	dial       Dial
	roots      *x509.CertPool
	way        *Progress
	connection net.Conn
}

// ask retries once on a fresh connection where the kept one has been closed,
// as RFC 7858 lets a resolver do at any time.
func (c *tlsCarrier) Ask(ctx context.Context, query []byte) ([]byte, error) {
	if c.connection != nil {
		answer, err := framed(ctx, c.connection, query)
		if err == nil || ctx.Err() != nil {
			return answer, err
		}
		c.Close()
	}
	connection, err := c.open(ctx)
	if err != nil {
		return nil, err
	}
	c.connection = connection
	return framed(ctx, connection, query)
}

func (c *tlsCarrier) open(ctx context.Context) (net.Conn, error) {
	bare, err := c.dial(ctx, networkOf(true), c.resolver)
	if err != nil {
		return nil, err
	}
	c.way.Reach(StageTLS)
	settings := clientTLS(c.roots)
	settings.ServerName = c.resolver.Addr().String()
	secure := tls.Client(bare, settings)
	if err := secure.HandshakeContext(ctx); err != nil {
		_ = bare.Close()
		return nil, err
	}
	c.way.Reach(StageAnswer)
	return secure, nil
}

func (c *tlsCarrier) Close() {
	if c.connection != nil {
		_ = c.connection.Close()
		c.connection = nil
	}
}

func framed(ctx context.Context, connection net.Conn, query []byte) ([]byte, error) {
	return exchange.Over(ctx, connection, func(connection net.Conn) ([]byte, error) {
		packet := append(binary.BigEndian.AppendUint16(nil, uint16(len(query))), query...)
		if _, err := connection.Write(packet); err != nil {
			return nil, err
		}
		buffer := make([]byte, 1<<16)
		size, err := readOne(connection, buffer, true)
		return buffer[:size], err
	})
}

type httpsCarrier struct {
	resolver netip.AddrPort
	client   *http.Client
	way      *Progress
}

func newHTTPSCarrier(resolver netip.AddrPort, dial Dial, roots *x509.CertPool, way *Progress) *httpsCarrier {
	return &httpsCarrier{
		resolver: resolver,
		way:      way,
		client: &http.Client{
			CheckRedirect: doh.CheckRedirect,
			Transport: &http.Transport{
				TLSClientConfig:   clientTLS(roots),
				ForceAttemptHTTP2: true,
				DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
					connection, err := dial(ctx, networkOf(true), resolver)
					if err == nil {
						way.Reach(StageTLS)
					}
					return connection, err
				},
			},
		},
	}
}

func (c *httpsCarrier) Ask(ctx context.Context, query []byte) ([]byte, error) {
	ctx = httptrace.WithClientTrace(ctx, &httptrace.ClientTrace{
		TLSHandshakeDone: func(_ tls.ConnectionState, err error) {
			if err == nil {
				c.way.Reach(StageAnswer)
			}
		},
		GotFirstResponseByte: func() { c.way.heard.Store(true) },
	})
	return doh.Exchange(ctx, c.client, c.resolver.String(), query)
}

func (c *httpsCarrier) Close() { c.client.CloseIdleConnections() }
