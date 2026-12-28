// Package resolve forwards the device's DNS queries upstream and notices the
// addresses in the answers. It refuses Android's port 853 probe so the system stays in
// plain DNS, and changes only the canary, the profile's records and blocked ECH.
package resolve

import (
	"bytes"
	"context"
	"errors"
	"net"
	"net/netip"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"golang.org/x/net/dns/dnsmessage"
	"verqis.local/enginecommon"

	"verqis.local/netkit/dnspad"
	"verqis.local/netkit/dnsrecord"
	"verqis.local/netkit/dnswire"
	"verqis.local/netkit/ech"
	"verqis.local/netkit/exchange"
	"verqis.local/netkit/failover"
	"verqis.local/netkit/onlyipv4"
	"verqis.local/netkit/relay"
)

// Port is the only port an address of this package answers on. Anything else is
// refused at once, so the encrypted probe fails fast.
const Port = 53

const (
	// Bounds a dead upstream so it cannot hold a goroutine forever.
	upstreamTimeout = 4 * time.Second

	// The largest answer a datagram carries with EDNS0.
	datagramLimit = 4096
)

// Dial opens a connection to one upstream resolver. [network] is «udp» or «tcp»,
// and a stub that fell back to a stream must not be forwarded over a datagram.
type Dial func(ctx context.Context, network string, destination netip.AddrPort) (net.Conn, error)

// Config is what a resolver needs to exist. Everything in it is fixed for the
// session.
type Config struct {
	// Addresses this resolver answers on, as named to the system.
	Addresses []netip.Addr

	// Upstream resolvers in the order they are asked.
	Upstream []netip.AddrPort

	// Tunnel is tried first, Bypass only when the tunnel does not answer: a query
	// past the tunnel exposes the name, so it is a fallback.
	Tunnel Dial
	Bypass Dial

	// Local answers whether an upstream sits in the device's own network, which
	// the tunnel cannot reach, so it is asked past the tunnel in its turn. Nil means none.
	Local func(netip.Addr) bool

	// Transport is how [Config.Upstream] is reached, over TLS or HTTPS instead of
	// in the open. It does not change which resolver is asked or in what order.
	Transport Transport

	// InTheOpen are names asked in the open and only inside the tunnel, because
	// no resolver past it knows them. Under an encrypted [Transport] they go to
	// [Port] of each upstream.
	InTheOpen dnswire.InTheOpen

	// Place says where a name is asked, nil asks every one at [Config.Upstream].
	Place func(name string) Place

	// Network is the network under the tunnel, nil before one was named.
	Network func() *Network

	// OnlyIPv4 answers whether a name is told no IPv6 address, as it would lead the name's
	// flows past a tunnel that carries none. Nil means no name.
	OnlyIPv4 func(name string) bool

	// Records are the names answered here with nobody asked, except one [Config.Refused]
	// names: a refused name keeps its real address, which the refusal is about.
	Records dnsrecord.Records
	Refused func(name string) bool

	// Observe is called as a question is asked, anew where it is asked again on another network.
	// What it returns is given the answer to that asking, in the wire form it arrived in.
	Observe func() func(payload []byte)

	// Exposed answers whether the flows of a name leave past the tunnel, where the
	// box that blocks Cloudflare's ECH reads them. Nil means none do.
	Exposed func(name string, hints []netip.Addr) bool

	Log func(string)
}

// Addresses is the set a resolver answers on. It exists apart from the resolver
// because the classifier is built first and must already know these addresses.
type Addresses []netip.Addr

func (a Addresses) Owns(address netip.Addr) bool {
	unmapped := address.Unmap()
	for _, own := range a {
		if own == unmapped {
			return true
		}
	}
	return false
}

// The buffers questions are read into, one per association served. An answer that
// leaves the loop is never a pooled slice.
var queryBuffers = sync.Pool{
	New: func() any {
		buffer := make([]byte, datagramLimit)
		return &buffer
	},
}

// Resolver forwards what it is asked and notices what comes back.
type Resolver struct {
	addresses Addresses
	upstream  []netip.AddrPort
	tunnel    Dial
	bypass    Dial
	local     func(netip.Addr) bool
	transport Transport
	secure    *encrypted
	open      dnswire.InTheOpen
	place     func(name string) Place
	network   func() *Network
	onlyIPv4  func(name string) bool
	records   dnsrecord.Records
	banned    func(name string) bool
	observe   func() func(payload []byte)
	exposed   func(name string, hints []netip.Addr) bool
	log       func(string)

	// Cancelled by [Resolver.Close].
	life context.Context
	end  context.CancelFunc

	// Kept apart, because a resolver unreachable inside the tunnel may answer past it.
	tunnelOrder failover.Order[netip.AddrPort]
	bypassOrder failover.Order[netip.AddrPort]

	// stagger is failover.Stagger at zero.
	stagger time.Duration

	queries  atomic.Int64
	refused  atomic.Int64
	bypassed atomic.Int64
	failed   atomic.Int64
	// Names whose last answer was SERVFAIL or REFUSED.
	serverFailures atomic.Int64
	refusals       atomic.Int64
	unECHed        atomic.Int64
	spare          atomic.Int64
}

// ErrNoUpstream means there is nowhere to forward to, so the resolver must not
// be raised: an address that never answers is worse than the system's own.
var ErrNoUpstream = errors.New("the resolver was given no upstream")

var errNoAnswer = errors.New("the upstream gave no answer")

func New(config Config) (*Resolver, error) {
	if len(config.Addresses) == 0 {
		return nil, errors.New("the resolver was given no address to answer on")
	}
	if len(config.Upstream) == 0 {
		return nil, ErrNoUpstream
	}
	if config.Log == nil {
		config.Log = func(string) {}
	}
	if config.Observe == nil {
		config.Observe = func() func([]byte) { return func([]byte) {} }
	}

	owned := make(Addresses, 0, len(config.Addresses))
	for _, address := range config.Addresses {
		owned = append(owned, address.Unmap())
	}
	life, end := context.WithCancel(context.Background())
	resolver := &Resolver{
		life:      life,
		end:       end,
		addresses: owned,
		upstream:  config.Upstream,
		tunnel:    config.Tunnel,
		bypass:    config.Bypass,
		local:     config.Local,
		transport: config.Transport,
		open:      config.InTheOpen,
		place:     config.Place,
		network:   config.Network,
		onlyIPv4:  config.OnlyIPv4,
		records:   config.Records,
		banned:    config.Refused,
		observe:   config.Observe,
		exposed:   config.Exposed,
		log:       config.Log,
	}
	if config.Transport.Encrypted() {
		resolver.secure = newEncrypted()
	}
	return resolver, nil
}

// Close cancels queries in flight and drops the connections the encrypted
// transports keep between queries.
func (r *Resolver) Close() {
	r.end()
	if r.secure != nil {
		r.secure.close()
	}
}

// NetworkChanged forgets which resolvers failed and the connections kept to
// them: both were learned on the network the device has left.
func (r *Resolver) NetworkChanged() {
	r.tunnelOrder.Reset()
	r.bypassOrder.Reset()
	if r.secure != nil {
		r.secure.reset()
	}
}

func (r *Resolver) Owns(address netip.Addr) bool { return r.addresses.Owns(address) }

// ServeDatagrams answers one association until it falls silent.
func (r *Resolver) ServeDatagrams(
	ctx context.Context,
	connection net.PacketConn,
	idle time.Duration,
) {
	owned := queryBuffers.Get().(*[]byte)
	defer queryBuffers.Put(owned)
	buffer := *owned

	deadline := relay.NewDeadline(connection.SetReadDeadline, idle)
	for {
		if err := deadline.Extend(); err != nil {
			return
		}
		count, _, err := connection.ReadFrom(buffer)
		if count > 0 {
			// An upstream outrun by another may still be reading the query when the next one is read.
			answer := r.Exchange(ctx, "udp", bytes.Clone(buffer[:count]))
			if len(answer) == 0 {
				return
			}
			if _, err := connection.WriteTo(answer, nil); err != nil {
				return
			}
		}
		if err != nil {
			return
		}
	}
}

// ServeStream answers the queries of one connection, with two bytes of length in
// front of every message in both directions.
func (r *Resolver) ServeStream(ctx context.Context, connection net.Conn, idle time.Duration) {
	for {
		if err := connection.SetReadDeadline(time.Now().Add(idle)); err != nil {
			return
		}
		query, err := enginecommon.ReadFramed(connection)
		if err != nil {
			return
		}
		answer := r.Exchange(ctx, "tcp", query)
		if len(answer) == 0 {
			return
		}
		if err := enginecommon.WriteFramed(connection, answer); err != nil {
			return
		}
	}
}

// Exchange answers one query, nil when there is nothing to send back. It never
// logs a name, because the redaction seam does not cover names.
func (r *Resolver) Exchange(ctx context.Context, network string, query []byte) []byte {
	r.queries.Add(1)
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	defer context.AfterFunc(r.life, cancel)()

	header, question, err := questionOf(query)
	if err != nil {
		return nil
	}
	if dnswire.IsCanary(question.Name.String()) {
		r.refused.Add(1)
		return refusal(header, question, dnsmessage.RCodeNameError)
	}

	// Ahead of the records, which are held to the rule too.
	site := dnswire.Site(question.Name.String(), question.Type)
	onlyIPv4 := r.onlyIPv4 != nil && r.onlyIPv4(site)
	if onlyIPv4 {
		if answer := onlyipv4.Answer(query); answer != nil {
			return answer
		}
	}
	if r.Recorded(question.Name.String(), question.Type) {
		if answer := r.records.Answer(query); answer != nil {
			r.observe()(answer)
			return answer
		}
	}

	answer, observe := r.answerTo(ctx, network, query, header, question)
	if answer != nil {
		if ctx.Err() == nil {
			r.countDeclined(answer)
		}
		if onlyIPv4 && question.Type != dnsmessage.TypeA {
			answer = onlyipv4.Strip(answer)
		}
		if question.Type == dnsmessage.TypeHTTPS && r.exposed != nil && !ech.ValidatesItself(query) {
			name := strings.TrimSuffix(site, ".")
			var taken bool
			answer, taken = ech.Unwrap(answer, func(hints []netip.Addr) bool {
				return r.exposed(name, hints)
			})
			if taken && r.unECHed.Add(1) == 1 {
				r.log("an ECH configuration the network blocks was taken out of an answer")
			}
		}
		observe(answer)
		// Past the bound the address is no longer known by its name, so no cache may keep it longer.
		dnswire.CapTTLs(answer, dnswire.MaximumLifetime)
		if network == "udp" {
			// An encrypted transport answers in full, whatever the stub can take.
			answer = fitDatagram(query, answer)
		}
		return answer
	}
	if ctx.Err() != nil {
		return nil
	}

	// Logged once, a line per failed name would flood the log.
	if r.failed.Add(1) == 1 {
		r.log("no resolver answered a query")
	}
	return refusal(header, question, dnsmessage.RCodeServerFailure)
}

// countDeclined counts a name every resolver asked failed or refused, by the code passed on.
func (r *Resolver) countDeclined(answer []byte) {
	switch {
	case !dnswire.Unanswered(answer):
	case refuses(answer):
		r.refusals.Add(1)
	default:
		r.serverFailures.Add(1)
	}
}

// answerTo asks a name where it is to be asked.
func (r *Resolver) answerTo(
	ctx context.Context, network string, query []byte, header dnsmessage.Header, question dnsmessage.Question,
) ([]byte, func(payload []byte)) {
	observe := r.observe()
	site := dnswire.Site(question.Name.String(), question.Type)
	if r.open.Has(site) {
		answer := r.forward(ctx, "udp", query, true)
		if network == "tcp" && truncated(answer) {
			answer = r.forwardWider(ctx, query, answer)
		}
		return answer, observe
	}
	if r.place != nil {
		place := r.place(site)
		if answer, learn, placed := r.askPlaced(ctx, place, network, query, header, question); placed {
			return answer, learn
		}
	}
	return r.forward(ctx, network, query, false), observe
}

// Recorded answers whether a question is answered by a record of the profile.
func (r *Resolver) Recorded(name string, kind dnsmessage.Type) bool {
	recorded, found := r.records.Named(name, kind)
	return found && (r.banned == nil || !r.banned(recorded))
}

// forwardWider asks again with room for [ednsPayloadSize] when the open datagram
// answered [cut], and takes back an OPT record the stub did not send (RFC 6891 §7).
func (r *Resolver) forwardWider(ctx context.Context, query, cut []byte) []byte {
	wider, addedOption := widened(query)
	if wider == nil {
		return cut
	}
	answer := r.forward(ctx, "udp", wider, true)
	if answer == nil {
		return cut
	}
	answer, err := dnspad.Answer(answer, addedOption)
	if err != nil {
		return cut
	}
	return answer
}

func truncated(message []byte) bool {
	var parser dnsmessage.Parser
	header, err := parser.Start(message)
	return err == nil && header.Truncated
}

// forward asks the configured resolvers in order, every one inside the tunnel
// before any past it. The query is not rewritten. A name in [Config.InTheOpen]
// is asked in the open and only inside the tunnel.
func (r *Resolver) forward(ctx context.Context, network string, query []byte, open bool) []byte {
	answer, declined, refusedInside := r.askInOrder(ctx, &r.tunnelOrder, r.upstream, r.tunnel, false, open, network, query)
	if answer != nil {
		return answer
	}
	// REFUSED from inside the tunnel is the resolver's policy, so the name stays inside.
	if ctx.Err() != nil || open || refusedInside {
		return declined
	}
	// Past the tunnel only once every resolver inside it has failed.
	answer, declinedPast, _ := r.askInOrder(ctx, &r.bypassOrder, r.inTheTunnel(), r.bypass, true, false, network, query)
	if answer == nil {
		if declined != nil {
			return declined
		}
		answer = declinedPast
	}
	// Counted only where there is a tunnel it went past, and logged once.
	if answer != nil && r.tunnel != nil && r.bypassed.Add(1) == 1 {
		r.log("a name had to be resolved past the tunnel")
	}
	return answer
}

// askInOrder asks the upstream one way, those that recently failed last. It
// returns an answer or, when all declined, the decline to pass on (REFUSED over
// SERVFAIL) and whether a resolver inside the tunnel refused.
func (r *Resolver) askInOrder(
	ctx context.Context,
	order *failover.Order[netip.AddrPort],
	upstream []netip.AddrPort,
	dial Dial,
	pastTunnel bool,
	open bool,
	network string,
	query []byte,
) (answer, declined []byte, refusedInside bool) {
	if dial == nil || len(upstream) == 0 {
		return nil, nil, false
	}
	stagger := r.stagger
	if stagger == 0 {
		stagger = failover.Stagger
	}
	var kept atomic.Pointer[[]byte]
	var inside atomic.Bool
	answer, from, err := failover.Ask(ctx, order, upstream, stagger,
		func(ctx context.Context, address netip.AddrPort) ([]byte, error) {
			dial, pastTunnel := dial, pastTunnel
			if !pastTunnel && !open && r.leaves(address) {
				dial, pastTunnel = r.bypass, true
			}
			answer := r.ask(ctx, dial, pastTunnel, open, network, address, query)
			switch {
			case answer == nil:
				return nil, errNoAnswer
			case dnswire.Unanswered(answer):
				if refuses(answer) {
					kept.Store(&answer)
					if !pastTunnel {
						inside.Store(true)
					}
				} else {
					kept.CompareAndSwap(nil, &answer)
				}
				return nil, errNoAnswer
			}
			return answer, nil
		})
	if err != nil {
		if declined := kept.Load(); declined != nil {
			return nil, *declined, inside.Load()
		}
		return nil, nil, false
	}
	if from != upstream[0] {
		r.spare.Add(1)
	}
	return answer, nil, false
}

// leaves answers whether [address] is asked past the tunnel on the first way
// up, as the LAN bypass sends it.
func (r *Resolver) leaves(address netip.AddrPort) bool {
	return r.tunnel != nil && r.bypass != nil && r.local != nil && r.local(address.Addr())
}

// inTheTunnel are the upstream asked again past the tunnel, without those already asked there.
func (r *Resolver) inTheTunnel() []netip.AddrPort {
	if r.local == nil || r.tunnel == nil {
		return r.upstream
	}
	kept := make([]netip.AddrPort, 0, len(r.upstream))
	for _, address := range r.upstream {
		if !r.leaves(address) {
			kept = append(kept, address)
		}
	}
	return kept
}

func refuses(response []byte) bool {
	var parser dnsmessage.Parser
	header, err := parser.Start(response)
	return err == nil && header.RCode == dnsmessage.RCodeRefused
}

func (r *Resolver) ask(
	ctx context.Context,
	dial Dial,
	pastTunnel bool,
	open bool,
	network string,
	address netip.AddrPort,
	query []byte,
) []byte {
	if r.secure != nil && !open {
		padded, addedOption, err := dnspad.Query(query)
		if err != nil {
			return nil
		}
		answer := r.secure.exchange(ctx, r.transport, dial, pastTunnel, address, padded)
		if answer == nil || !dnswire.Answers(query, answer) {
			return nil
		}
		if answer, err = dnspad.Answer(answer, addedOption); err != nil {
			return nil
		}
		return answer
	}
	if open && r.transport.Encrypted() {
		address = netip.AddrPortFrom(address.Addr(), Port)
	}
	dialing, cancel := context.WithTimeout(ctx, upstreamTimeout)
	defer cancel()
	connection, err := dial(dialing, network, address)
	if err != nil {
		return nil
	}
	defer connection.Close()
	// The deadline bounds a silent upstream, not a cancelled query.
	defer context.AfterFunc(ctx, func() { _ = connection.Close() })()

	if err := connection.SetDeadline(time.Now().Add(upstreamTimeout)); err != nil {
		return nil
	}

	answer, err := ExchangeOver(ctx, network, connection, query, datagramLimit)
	if err != nil {
		return nil
	}
	return answer
}

// Queries, Refused, Bypassed and Failed count what the resolver did this session,
// without any name.
func (r *Resolver) Queries() int64  { return r.queries.Load() }
func (r *Resolver) Refused() int64  { return r.refused.Load() }
func (r *Resolver) Bypassed() int64 { return r.bypassed.Load() }
func (r *Resolver) Failed() int64   { return r.failed.Load() }

// ServerFailures and Refusals count the names that ended in SERVFAIL or REFUSED from every resolver asked.
func (r *Resolver) ServerFailures() int64 { return r.serverFailures.Load() }
func (r *Resolver) Refusals() int64       { return r.refusals.Load() }

// Spare counts answers from a resolver other than the first configured.
func (r *Resolver) Spare() int64 { return r.spare.Load() }

// Unwrapped is how many answers had a blocked ECH configuration taken out.
func (r *Resolver) Unwrapped() int64 { return r.unECHed.Load() }

var errAnotherQuestion = errors.New("the answer belongs to another question")

// ExchangeOver asks one query on an open connection, framed over "tcp", else repeated until
// a datagram of up to [limit] bytes. The caller sets the deadline and closes when [ctx] ends.
func ExchangeOver(ctx context.Context, network string, connection net.Conn, query []byte, limit int) ([]byte, error) {
	var answer []byte
	var err error
	if network == "tcp" {
		answer, err = enginecommon.ExchangeFramed(connection, query)
	} else {
		resending, stop := context.WithCancel(ctx)
		defer stop()
		// A lost datagram would cost the asker its own timeout and fail the address for the next questions.
		go exchange.Resending(resending, connection, query)
		answer, err = exchangeDatagram(connection, query, limit)
	}
	if err != nil {
		return nil, err
	}
	// Rejects an answer to another question and a fragment with only the identifier.
	if !dnswire.Answers(query, answer) {
		return nil, errAnotherQuestion
	}
	return answer, nil
}

func exchangeDatagram(connection net.Conn, query []byte, limit int) ([]byte, error) {
	if _, err := connection.Write(query); err != nil {
		return nil, err
	}
	answer := make([]byte, limit)
	count, err := connection.Read(answer)
	if err != nil {
		return nil, err
	}
	if count == 0 {
		return nil, errors.New("resolve: an empty answer")
	}
	return answer[:count], nil
}

// questionOf reads the header and the one question a query carries.
func questionOf(query []byte) (dnsmessage.Header, dnsmessage.Question, error) {
	var parser dnsmessage.Parser
	header, err := parser.Start(query)
	if err != nil {
		return dnsmessage.Header{}, dnsmessage.Question{}, err
	}
	if header.Response {
		return dnsmessage.Header{}, dnsmessage.Question{}, errors.New("resolve: not a query")
	}
	question, err := parser.Question()
	if err != nil {
		return dnsmessage.Header{}, dnsmessage.Question{}, err
	}
	return header, question, nil
}

// fitDatagram returns the answer when it fits the offered datagram, otherwise its
// question and OPT alone with TC set. Cutting bytes would leave counts that promise missing records.
func fitDatagram(query, answer []byte) []byte {
	if len(answer) <= datagramSize(query) {
		return answer
	}
	var parser dnsmessage.Parser
	header, err := parser.Start(answer)
	if err != nil {
		return nil
	}
	questions, err := parser.AllQuestions()
	if err != nil {
		return nil
	}
	option, found, err := optionOf(&parser)
	if err != nil {
		return nil
	}

	header.Truncated = true
	builder := dnsmessage.NewBuilder(nil, header)
	if err := builder.StartQuestions(); err != nil {
		return nil
	}
	for _, question := range questions {
		if err := builder.Question(question); err != nil {
			return nil
		}
	}
	if found {
		if err := builder.StartAdditionals(); err != nil {
			return nil
		}
		// Options such as padding may have overflowed, the header keeps size, DO and extended code.
		if err := builder.OPTResource(option.Header, dnsmessage.OPTResource{}); err != nil {
			return nil
		}
	}
	message, err := builder.Finish()
	if err != nil {
		return nil
	}
	return message
}

// datagramSize is the largest answer the stub said its datagram takes: the OPT
// record's class, and 512 without one (RFC 6891 §6.2.5).
func datagramSize(query []byte) int {
	const plain = 512
	var parser dnsmessage.Parser
	if _, err := parser.Start(query); err != nil {
		return plain
	}
	if err := parser.SkipAllQuestions(); err != nil {
		return plain
	}
	option, found, err := optionOf(&parser)
	if err != nil || !found {
		return plain
	}
	return max(plain, int(option.Header.Class))
}

type optionRecord struct {
	Header dnsmessage.ResourceHeader
	Body   dnsmessage.OPTResource
}

// optionOf finds the OPT record of a message whose questions were read.
func optionOf(parser *dnsmessage.Parser) (optionRecord, bool, error) {
	if err := parser.SkipAllAnswers(); err != nil {
		return optionRecord{}, false, err
	}
	if err := parser.SkipAllAuthorities(); err != nil {
		return optionRecord{}, false, err
	}
	for {
		header, err := parser.AdditionalHeader()
		if errors.Is(err, dnsmessage.ErrSectionDone) {
			return optionRecord{}, false, nil
		}
		if err != nil {
			return optionRecord{}, false, err
		}
		if header.Type != dnsmessage.TypeOPT {
			if err := parser.SkipAdditional(); err != nil {
				return optionRecord{}, false, err
			}
			continue
		}
		body, err := parser.OPTResource()
		if err != nil {
			return optionRecord{}, false, err
		}
		return optionRecord{header, body}, true, nil
	}
}

// refusal is an answer with a code and nothing else: the question that was
// asked, and no records under it.
func refusal(
	header dnsmessage.Header,
	question dnsmessage.Question,
	code dnsmessage.RCode,
) []byte {
	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{
		ID:                 header.ID,
		Response:           true,
		OpCode:             header.OpCode,
		RecursionDesired:   header.RecursionDesired,
		RecursionAvailable: true,
		RCode:              code,
	})
	if err := builder.StartQuestions(); err != nil {
		return nil
	}
	if err := builder.Question(question); err != nil {
		return nil
	}
	message, err := builder.Finish()
	if err != nil {
		return nil
	}
	return message
}
