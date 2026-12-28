package direct

import (
	"bytes"
	"context"
	"errors"
	"net"
	"net/netip"
	"slices"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/amnezia-vpn/amnezia-tun2socks/v2/core/adapter"
	"golang.org/x/net/dns/dnsmessage"
	"gvisor.dev/gvisor/pkg/tcpip/stack"

	"verqis-awg-router/classify"
	"verqis-awg-router/router"
	"verqis.local/dpi"
	"verqis.local/netkit/relay"
)

const (
	dialTimeout    = 10 * time.Second
	sessionTimeout = 60 * time.Second
	relayBuffer    = 16 * 1024

	// The stack hands over a reassembled datagram, so a read needs the largest.
	maxDatagram = 64 * 1024

	// The port a resolver answers on.
	resolverPort = 53

	// A DNS exchange is over within seconds, and a stub asks again from a new port.
	dnsSessionTimeout = 10 * time.Second

	// How long the slow path waits for a name, and how many bytes it reads.
	sniffTimeout = 3 * time.Second
	sniffLimit   = 8 * 1024

	// How many flows may be read for a name at once, enough for fifty previews.
	sniffConcurrency = 256

	// How long a flow waits for a place before taking the default direction.
	sniffWait = 2 * time.Second

	// How long a handshake may go unanswered before the flow counts as silent.
	silenceTimeout = 5 * time.Second

	// How long an open flow may stall mid-body before it counts as frozen.
	freezeStall = 8 * time.Second

	// Received past this the flow is moving: the observed freeze band is 16-24 KB.
	freezeCeiling = 48 * 1024

	// Kernel bound on an unacknowledged handshake past the tunnel, lifted at the first answer byte.
	handshakeUserTimeout = 8 * time.Second

	// How long an acknowledged TLS handshake may go unanswered, which the kernel bound does not see.
	quietHandshake = 10 * time.Second
)

// Decider is the classifier as this package needs it. What a session learned is
// kept per path, the family of the address and the transport.
type Decider interface {
	KnownName(address netip.AddrPort, protocol uint8) (string, bool)
	ForName(name string, target netip.AddrPort) router.Direction
	DirectionFor(name string, target netip.AddrPort, protocol uint8) router.Direction
	Default() router.Direction
	ObserveDNS(payload []byte)

	// Undecided is where a flow goes whose name there was no room to read.
	Undecided(target netip.AddrPort, protocol uint8) router.Direction

	// NameOnTheWire answers which name of a known address a hello of [named] is learned as.
	NameOnTheWire(address netip.Addr, named string) (string, bool)

	// Claimed hands over once the decision made from a datagram flow's own Initial.
	Claimed(flow router.Flow) (classify.Claim, bool)

	// NoteUnreachable reports a flow that sent its handshake openly and got nothing back.
	NoteUnreachable(name string, target netip.AddrPort, epoch uint64)
	// NoteFrozen is [NoteUnreachable] for a flow whose body started and froze.
	NoteFrozen(name string, target netip.AddrPort, epoch uint64)
	Epoch() uint64
	Answered(name string, target netip.Addr, epoch uint64)
	// Heard reports the first byte back, and NoteCut a reset in the middle of an answer.
	Heard(name string)
	NoteCut(name string, target netip.AddrPort, epoch uint64)

	// MarkedStrategyFor answers how the flows of a name are written, and the set's mark.
	MarkedStrategyFor(name string, target netip.AddrPort, protocol uint8) (dpi.Strategy, string)

	// MatchContent answers how a nameless datagram is written, by its shape.
	MatchContent(payload []byte) (dpi.Strategy, bool)

	Doubted(name string, target netip.Addr) bool

	// Alternative answers a second way to write a flow, raced and reported through [Raced].
	Alternative(name string, target netip.AddrPort) (classify.Attempt, bool)

	// Raced reports which of the two ways answered first.
	Raced(attempt classify.Attempt, answer classify.RaceAnswer)
}

// Tunneller opens a connection inside the tunnel, for a TCP flow whose name was
// hidden from DNS and turned out to belong in the tunnel after all.
type Tunneller interface {
	DialTunnel(ctx context.Context, destination netip.AddrPort) (net.Conn, error)
}

// Resolver answers the flows addressed to this device. Nil where none was
// raised.
type Resolver interface {
	Owns(address netip.Addr) bool
	ServeDatagrams(ctx context.Context, connection net.PacketConn, idle time.Duration)
	ServeStream(ctx context.Context, connection net.Conn, idle time.Duration)
}

// Telegram bridges a flow bound for a blocked Telegram datacenter over a
// WebSocket. Nil unless the session asked for it. A flow that is not Telegram is
// handed back open with what was read off it.
type Telegram interface {
	Match(address netip.Addr) (int, bool)
	Serve(
		ctx context.Context,
		dc int,
		destination netip.AddrPort,
		client net.Conn,
	) (received int64, sent int64, unclaimed []byte)
}

// ErrNoAddress is what a destination of a family the tunnel has no address for
// answers with: dialling it would send a packet from an address the far end
// routes back to nobody.
var ErrNoAddress = errors.New("the tunnel has no address of that family")

var errNoTunnel = errors.New("the session has no tunnel to open it in")

// Handler answers the connections the stack terminated.
type Handler struct {
	decider   Decider
	dialer    *Dialer
	tunneller Tunneller
	resolver  Resolver
	telegram  Telegram
	delivery  router.Delivery
	confined  func(source, target netip.AddrPort) bool
	strategy  dpi.Strategy
	log       func(string)

	// lifetime ends with the stack, and the Telegram flows with it.
	lifetime context.Context

	received atomic.Int64
	sent     atomic.Int64
	refused  atomic.Int64
	crowded  atomic.Int64
	read     atomic.Int64
	blocked  atomic.Int64

	unopened atomic.Int64
	reset    atomic.Int64
	silent   atomic.Int64
	frozen   atomic.Int64
	injected atomic.Int64

	stages dpi.Stages

	// One log line per way a connection fails to open, said the first time.
	saidRefusal [refusalKinds]atomic.Bool

	sniffing chan struct{}

	// Fields so that a test does not wait out the constants.
	silence time.Duration

	// Same as [silence], for the freeze stall and the quiet handshake.
	freezeStall time.Duration
	quiet       time.Duration
}

var _ adapter.TransportHandler = (*Handler)(nil)

func NewHandler(
	decider Decider,
	dialer *Dialer,
	tunneller Tunneller,
	resolver Resolver,
	strategy dpi.Strategy,
	log func(string),
) *Handler {
	if log == nil {
		log = func(string) {}
	}
	return &Handler{
		decider:     decider,
		dialer:      dialer,
		tunneller:   tunneller,
		resolver:    resolver,
		strategy:    strategy,
		log:         log,
		lifetime:    context.Background(),
		sniffing:    make(chan struct{}, sniffConcurrency),
		silence:     silenceTimeout,
		freezeStall: freezeStall,
		quiet:       quietHandshake,
	}
}

// ours answers whether a flow is addressed to this device. Only the resolver
// is, and whatever port it names, everything sent to its address stops here.
func (h *Handler) ours(destination netip.AddrPort) bool {
	return h.resolver != nil && h.resolver.Owns(destination.Addr())
}

// Received and Sent are the bytes that went past the tunnel, counted on the
// protected socket: what the AmneziaWG counters do not see.
func (h *Handler) Received() int64 { return h.received.Load() }
func (h *Handler) Sent() int64     { return h.sent.Load() }
func (h *Handler) Refused() int64  { return h.refused.Load() }

// Crowded is how many flows took the default direction because no place to
// read them came free in time.
func (h *Handler) Crowded() int64 { return h.crowded.Load() }

// Read is how many streams were actually read for a name, fewer than the
// terminated ones because a known name needs no read.
func (h *Handler) Read() int64 { return h.read.Load() }

// Blocked is how many terminated flows a rule refused, apart from
// [Handler.Refused], which counts the ones that were meant to leave and could
// not.
func (h *Handler) Blocked() int64 { return h.blocked.Load() }

// Failures is how the flows past the tunnel that came to nothing failed, each
// flow counted once.
type Failures struct {
	Unopened int64
	// Closed before a byte came back — a reset, as a rule.
	Reset  int64
	Silent int64
	// The body started and stopped below [freezeCeiling].
	Frozen   int64
	Injected int64
}

func (h *Handler) Failures() Failures {
	return Failures{
		Unopened: h.unopened.Load(),
		Reset:    h.reset.Load(),
		Silent:   h.silent.Load(),
		Frozen:   h.frozen.Load(),
		Injected: h.injected.Load(),
	}
}

// Treated is what the bypass did to the handshakes it was asked to write.
func (h *Handler) Treated() dpi.Tally { return h.stages.Total() }

// Stages is what became of the flows written with the bypass, by path and set.
func (h *Handler) Stages() []dpi.StageReport { return h.stages.Report() }

// stageOf is the stage a flow to [target] over [protocol] written with the set
// of [mark] is counted on.
func (h *Handler) stageOf(target netip.Addr, protocol uint8, mark string) *dpi.Stage {
	path, _ := classify.PathOf(target, protocol)
	return h.stages.For(path.String(), mark)
}

func (h *Handler) HandleTCP(connection adapter.TCPConn) {
	go h.serveTCP(connection)
}

func (h *Handler) HandleUDP(connection adapter.UDPConn) {
	go h.serveUDP(connection)
}

func (h *Handler) serveTCP(connection adapter.TCPConn) {
	defer connection.Close()

	destination := destinationOf(connection.ID())
	if !destination.IsValid() {
		return
	}
	if h.ours(destination) {
		// Other ports close unread, so the system's probe for an encrypted resolver fails at once.
		if destination.Port() == resolverPort {
			h.resolver.ServeStream(context.Background(), connection, sessionTimeout)
		}
		return
	}

	confined := h.confined != nil && h.confined(sourceOf(connection.ID()), destination)
	// Bridged before any name read: the stream is obfuscated MTProto with no name, and only flows bound past the tunnel qualify.
	var client net.Conn = connection
	if h.telegram != nil && !confined {
		if dc, ok := h.telegram.Match(destination.Addr()); ok &&
			h.decider.DirectionFor("", destination, router.ProtocolTCP).PastTheTunnel() {
			received, sent, unclaimed := h.telegram.Serve(h.lifetime, dc, destination, connection)
			h.received.Add(received)
			h.sent.Add(sent)
			if unclaimed == nil {
				return
			}
			client = &replayed{halfClosing: halfClosing{connection}, pending: unclaimed}
		}
	}

	epoch := h.decider.Epoch()
	direction, name, prefix, learnable := h.directionOfStream(client, destination)
	if confined && !direction.PastTheTunnel() {
		direction = router.DirectionBlock
	}
	if direction == router.DirectionBlock {
		// Closing makes the stack send a reset, so the application hears refused now.
		h.blocked.Add(1)
		return
	}
	// A branch that cannot carry the family is refused with a reset, so the application moves to the other family.
	if direction.PastTheTunnel() &&
		!router.CanCarry(h.delivery, direction, destination.Addr()) {
		h.refused.Add(1)
		if !h.saidRefusal[refusedUnreachable].Swap(true) {
			h.log("a connection past the tunnel was refused: the device cannot reach that family")
		}
		return
	}
	strategy, mark := h.strategyFor(name, destination, router.ProtocolTCP)
	var stage *dpi.Stage
	if direction == router.DirectionDirectDPI {
		stage = h.stageOf(destination.Addr(), router.ProtocolTCP, mark)
		stage.Decide()
	}

	ctx, cancel := context.WithTimeout(context.Background(), dialTimeout)
	defer cancel()

	remote, tunnelled, err := h.dialTCP(ctx, direction, destination, strategy)
	if err != nil {
		h.refused.Add(1)
		if !tunnelled && direction.PastTheTunnel() {
			h.unopened.Add(1)
			stage.End(dpi.OutcomeUnopened)
		}
		if kind, message := refusalOf(tunnelled, err); !h.saidRefusal[kind].Swap(true) {
			h.log(message)
		}
		return
	}
	// The wrapper does not reach the descriptor, so the raw socket is kept.
	raw := remote
	if !tunnelled && direction == router.DirectionDirectDPI {
		remote = dpi.NewConn(remote, strategy, name, h.log, stage.Counts())
	}
	defer func() { _ = remote.Close() }()

	watch := !tunnelled && direction.PastTheTunnel()
	// A flow that carried no name is learned by its address, for this session.
	learnAs := name
	switch {
	case !learnable:
		learnAs = ""
	case learnAs == "":
		learnAs = classify.AddressKey(destination.Addr())
	}
	if len(prefix) > 0 {
		raceAs := name
		if !learnable {
			raceAs = ""
		}
		hello, tail := splitHello(prefix)
		raced, outcome, won, wonStage := h.raceIfDoubted(remote, watch, destination, raceAs, hello)
		switch outcome {
		case raceSkipped:
			tail = prefix
		case raceFirst, raceSecond:
			remote, raw = raced, nil
			if won != 0 {
				direction, stage = won, wonStage
			}
		case raceRefused:
			remote, raw = raced, nil
		default:
			// Noted here so the silence timer does not note it again.
			remote, raw = raced, nil
			watch = false
			h.silent.Add(1)
			stage.End(dpi.OutcomeSilent)
			if learnAs != "" {
				h.decider.NoteUnreachable(learnAs, destination, epoch)
			}
		}
		// The tail goes only down the kept way, so a request does not run twice.
		if len(tail) > 0 {
			if _, err := remote.Write(tail); err != nil {
				return
			}
		}
		if !tunnelled {
			h.sent.Add(int64(len(prefix)))
		}
	}
	// Both branches past the tunnel are watched. Silence means the name needs the bypass on the plain branch and the next set on the written one.
	remote, settled := h.watchForSilence(
		remote,
		raw,
		prefix,
		learnAs,
		destination,
		epoch,
		watch,
		stage,
	)

	application := &ending{halfClosing: halfClosing{client}}
	received, sent := h.relay(application, remote, tunnelled)
	settled(received, sent+int64(len(prefix)), application.at.Load())
}

// halfClosing forwards a half-close by hand, as an embedded [net.Conn] does not
// promote either method.
type halfClosing struct{ net.Conn }

func (h halfClosing) CloseRead() error {
	relay.CloseRead(h.Conn)
	return nil
}

func (h halfClosing) CloseWrite() error {
	relay.CloseWrite(h.Conn)
	return nil
}

// ending is the application's side of a flow, noting when it stopped sending:
// a flow it gave up on before any answer is a closed tab, not a reset.
type ending struct {
	halfClosing
	at atomic.Int64
}

func (e *ending) Read(buffer []byte) (int, error) {
	count, err := e.Conn.Read(buffer)
	if err != nil {
		e.at.CompareAndSwap(0, time.Now().UnixNano())
	}
	return count, err
}

// raceIfDoubted sends the handshake of a name in doubt two ways at once and
// keeps whichever answers first. Only a TLS hello without early data is raced.
// The direction and stage are the alternative's when it won, else zero.
func (h *Handler) raceIfDoubted(
	remote net.Conn,
	watched bool,
	destination netip.AddrPort,
	name string,
	hello []byte,
) (net.Conn, raceOutcome, router.Direction, *dpi.Stage) {
	if !watched || name == "" || h.decider == nil || dpi.Detect(hello) != dpi.PayloadTLS {
		return nil, raceSkipped, 0, nil
	}
	if sniffed, _ := classify.SniffTLS(hello); sniffed.Incomplete || sniffed.EarlyData {
		return nil, raceSkipped, 0, nil
	}
	attempt, doubted := h.decider.Alternative(name, destination)
	if !doubted {
		return nil, raceSkipped, 0, nil
	}

	var stage *dpi.Stage
	if attempt.Direction == router.DirectionDirectDPI {
		stage = h.stageOf(destination.Addr(), router.ProtocolTCP, attempt.Mark)
	}
	alternative := func(ctx context.Context) (net.Conn, error) {
		connection, _, err := h.dialTCP(ctx, attempt.Direction, destination, attempt.Strategy)
		if err != nil {
			return nil, err
		}
		if stage != nil {
			stage.Decide()
			connection = dpi.NewConn(connection, attempt.Strategy, name, h.log, stage.Counts())
		}
		return connection, nil
	}

	winner, outcome := raceFirstAnswer(remote, alternative, hello, h.silence)
	switch outcome {
	case raceSecond:
		h.decider.Raced(attempt, classify.RaceAlternative)
		return winner, outcome, attempt.Direction, stage
	case raceFirst:
		h.decider.Raced(attempt, classify.RaceStated)
	default:
		h.decider.Raced(attempt, classify.RaceUnanswered)
	}
	return winner, outcome, 0, nil
}

// raceOutcome is how a race ended.
type raceOutcome int

const (
	raceSkipped raceOutcome = iota
	// Neither way said anything within the window.
	raceSilent
	raceFirst
	raceSecond
	// The stated way answered with something other than a server hello.
	raceRefused
)

// splitHello cuts a TLS ClientHello from what was read after it. Anything else
// is all hello.
func splitHello(prefix []byte) ([]byte, []byte) {
	if dpi.Detect(prefix) != dpi.PayloadTLS {
		return prefix, nil
	}
	end, whole := dpi.HandshakeEnd(prefix)
	if !whole {
		return prefix, nil
	}
	return prefix[:end], prefix[end:]
}

// answersHello answers whether the first bytes back can be a server's answer
// to a ClientHello: a handshake record whose first message is a ServerHello,
// as far as those bytes go.
func answersHello(data []byte) bool {
	const serverHello = 0x02
	switch {
	case len(data) == 0 || data[0] != 0x16:
		return false
	case len(data) > 1 && data[1] != 0x03:
		return false
	case len(data) > 5 && data[5] != serverHello:
		return false
	}
	return true
}

// raceFirstAnswer writes [hello] down [first] at once and down the connection
// [dialSecond] opens, and answers with the one that sent a server hello first.
// The other is closed, and [first] is kept where neither answered in [window].
func raceFirstAnswer(
	first net.Conn,
	dialSecond func(context.Context) (net.Conn, error),
	hello []byte,
	window time.Duration,
) (net.Conn, raceOutcome) {
	type answer struct {
		index int
		data  []byte
	}
	answers := make(chan answer, 2)
	deadline := time.Now().Add(window)
	ask := func(index int, connection net.Conn) {
		_ = connection.SetWriteDeadline(deadline)
		if _, err := connection.Write(hello); err != nil {
			answers <- answer{index: index}
			return
		}
		_ = connection.SetReadDeadline(deadline)
		buffer := make([]byte, raceBuffer)
		count, _ := connection.Read(buffer)
		answers <- answer{index: index, data: buffer[:count]}
	}

	ctx, cancel := context.WithDeadline(context.Background(), deadline)
	defer cancel()
	var mutex sync.Mutex
	var second net.Conn
	decided := false
	go ask(0, first)
	go func() {
		connection, err := dialSecond(ctx)
		if err != nil {
			answers <- answer{index: 1}
			return
		}
		mutex.Lock()
		if decided {
			mutex.Unlock()
			_ = connection.Close()
			answers <- answer{index: 1}
			return
		}
		second = connection
		mutex.Unlock()
		ask(1, connection)
	}()
	settle := func(secondWon bool) net.Conn {
		mutex.Lock()
		defer mutex.Unlock()
		decided = true
		if !secondWon && second != nil {
			_ = second.Close()
		}
		return second
	}

	release := func(connection net.Conn) {
		_ = connection.SetReadDeadline(time.Time{})
		_ = connection.SetWriteDeadline(time.Time{})
	}
	var said []byte
	for range 2 {
		heard := <-answers
		if !answersHello(heard.data) {
			if heard.index == 0 {
				said = heard.data
			}
			continue
		}
		if heard.index == 1 {
			_ = first.Close()
			winner := settle(true)
			release(winner)
			return &replayed{halfClosing: halfClosing{winner}, pending: heard.data}, raceSecond
		}
		settle(false)
		release(first)
		return &replayed{halfClosing: halfClosing{first}, pending: heard.data}, raceFirst
	}
	settle(false)
	release(first)
	if len(said) > 0 {
		return &replayed{halfClosing: halfClosing{first}, pending: said}, raceRefused
	}
	return first, raceSilent
}

// raceBuffer is enough for the first record of any answer.
const raceBuffer = 16 * 1024

// replayed hands out what a race already read before reading any further.
type replayed struct {
	halfClosing
	pending []byte
}

func (r *replayed) Read(buffer []byte) (int, error) {
	if len(r.pending) > 0 {
		count := copy(buffer, r.pending)
		r.pending = r.pending[count:]
		return count, nil
	}
	return r.Conn.Read(buffer)
}

// watchForSilence answers with the connection to use and what to call when the
// flow is over. [stage] adds the freeze signal for a flow the bypass wrote, and
// [raw] is the socket that gets the handshake bound.
func (h *Handler) watchForSilence(
	remote net.Conn,
	raw net.Conn,
	request []byte,
	name string,
	target netip.AddrPort,
	epoch uint64,
	watch bool,
	stage *dpi.Stage,
) (net.Conn, func(received int64, sent int64, applicationEnded int64)) {
	if !watch || name == "" {
		return remote, func(int64, int64, int64) {}
	}

	heard := newListener(remote)
	heard.request = request
	// One outcome per flow, answered as soon as the body passes [freezeCeiling].
	var noted atomic.Bool
	note := func(kind *atomic.Int64, outcome dpi.Outcome, report func(name string, target netip.AddrPort, epoch uint64)) {
		if noted.CompareAndSwap(false, true) {
			kind.Add(1)
			stage.End(outcome)
			report(name, target, epoch)
		}
	}
	answered := func() {
		if noted.CompareAndSwap(false, true) {
			stage.End(dpi.OutcomeAnswered)
		}
	}
	heard.onMoving = func() {
		answered()
		h.decider.Answered(name, target.Addr(), epoch)
	}
	heard.onAnswer = func(sent []byte, answer []byte) bool {
		bogus, decided := judgeAnswer(sent, name, answer)
		if bogus {
			note(&h.injected, dpi.OutcomeInjected, h.decider.NoteUnreachable)
		}
		return decided
	}
	if raw != nil {
		setUserTimeout(raw, handshakeUserTimeout)
	}
	heard.onHeard = func() {
		if raw != nil {
			setUserTimeout(raw, 0)
		}
		h.decider.Heard(name)
	}
	// Silence is counted from the first byte sent, not from the open.
	var silenceMutex sync.Mutex
	var silence, quiet *time.Timer
	ended := false
	armSilence := func(first []byte) {
		silenceMutex.Lock()
		defer silenceMutex.Unlock()
		if silence != nil || ended {
			return
		}
		silence = time.AfterFunc(h.silence, func() {
			if !heard.answered() {
				note(&h.silent, dpi.OutcomeSilent, h.decider.NoteUnreachable)
			}
		})
		// Only a hello, since a ServerHello is due within a round trip.
		if dpi.Detect(first) == dpi.PayloadTLS {
			quiet = time.AfterFunc(h.quiet, func() {
				if !heard.answered() {
					_ = remote.Close()
				}
			})
		}
	}
	// A start the bypass holds is counted from when it leaves, up to three seconds later.
	if held, ok := remote.(releaser); ok {
		held.OnReleased(armSilence)
	} else if len(request) > 0 {
		armSilence(request)
	} else {
		heard.onSent = armSilence
	}

	frozen := heard.watchForFreeze(h.freezeStall, stage != nil, func() {
		note(&h.frozen, dpi.OutcomeFrozen, h.decider.NoteFrozen)
	})

	return heard, func(received int64, sent int64, applicationEnded int64) {
		// Stop reports whether the timer had not fired, so a flow is not noted twice.
		silenceMutex.Lock()
		ended = true
		pending := silence == nil || silence.Stop()
		if quiet != nil {
			quiet.Stop()
		}
		silenceMutex.Unlock()
		if frozen() {
			return
		}
		ended := heard.endedAt.Load()
		cancelled := applicationEnded != 0 && (ended == 0 || applicationEnded < ended)
		if pending && received == 0 && sent > 0 && !cancelled {
			h.reset.Add(1)
			stage.End(dpi.OutcomeReset)
			h.decider.NoteUnreachable(name, target, epoch)
			return
		}
		if heard.cut.Load() {
			h.decider.NoteCut(name, target, epoch)
		}
		if heard.answered() {
			answered()
		}
	}
}

// releaser is a connection that holds the start of a flow and says when it let
// it go.
type releaser interface{ OnReleased(func(first []byte)) }

var _ releaser = (*dpi.Conn)(nil)

// listener is the far end of a flow with one question asked of it: has it said
// anything at all.
type listener struct {
	halfClosing
	heard atomic.Bool

	total       atomic.Int64
	fired       atomic.Bool
	freezeTimer *time.Timer
	freezeStall time.Duration
	anyShape    bool
	onFreeze    func()
	framing     tlsFraming
	midRecord   atomic.Bool
	framedAsTLS atomic.Bool

	// The far end reset the flow inside a TLS record below [freezeCeiling].
	cut atomic.Bool

	// Called once, at the first byte the far end sends.
	onHeard func()

	// Called once, with the first write towards the far end.
	onSent func(payload []byte)
	wrote  atomic.Bool

	onMoving func()

	// The first payload and a hook fed the answer head to tell a box's from the server's.
	requestMutex sync.Mutex
	request      []byte
	answer       []byte
	judged       bool
	onAnswer     func(request []byte, answer []byte) bool

	// When a read of the far end first failed, in Unix nanoseconds.
	endedAt atomic.Int64
}

// requestKept is the hello up to its session id.
const requestKept = 512

func (l *listener) Write(payload []byte) (int, error) {
	if len(payload) > 0 && l.onSent != nil && !l.wrote.Swap(true) {
		l.onSent(payload)
	}
	l.requestMutex.Lock()
	if l.request == nil && len(payload) > 0 {
		l.request = append([]byte(nil), payload[:min(len(payload), requestKept)]...)
	}
	l.requestMutex.Unlock()
	return l.Conn.Write(payload)
}

// judge hands the head of the answer to [onAnswer] until it has decided or the
// head is all [answerKept] will hold.
func (l *listener) judge(chunk []byte) {
	if l.onAnswer == nil {
		return
	}
	l.requestMutex.Lock()
	if l.judged {
		l.requestMutex.Unlock()
		return
	}
	l.answer = append(l.answer, chunk[:min(len(chunk), answerKept-len(l.answer))]...)
	request, answer := l.request, l.answer
	l.requestMutex.Unlock()

	decided := l.onAnswer(request, answer) || len(answer) >= answerKept
	if decided {
		l.requestMutex.Lock()
		l.judged = true
		l.answer = nil
		l.requestMutex.Unlock()
	}
}

func newListener(connection net.Conn) *listener {
	return &listener{halfClosing: halfClosing{connection}}
}

// watchForFreeze arms a stall timer that reads a body which started and then
// stopped below the ceiling as a freeze. A TLS answer counts only when it
// stopped inside a record, and [anyShape] lifts that for a flow the bypass wrote.
func (l *listener) watchForFreeze(stall time.Duration, anyShape bool, onFreeze func()) func() bool {
	l.freezeStall = stall
	l.anyShape = anyShape
	l.onFreeze = onFreeze
	l.freezeTimer = time.AfterFunc(stall, l.fireFreeze)
	l.freezeTimer.Stop()
	return func() bool {
		l.freezeTimer.Stop()
		return l.fired.Load()
	}
}

// fireFreeze notes the freeze once. A flow that received nothing is left to the
// silence timer.
func (l *listener) fireFreeze() {
	total := l.total.Load()
	if total <= 0 || total >= freezeCeiling {
		return
	}
	if l.framedAsTLS.Load() {
		if !l.midRecord.Load() {
			return
		}
	} else if !l.anyShape {
		return
	}
	if l.fired.CompareAndSwap(false, true) {
		l.onFreeze()
	}
}

func (l *listener) Read(buffer []byte) (int, error) {
	count, err := l.Conn.Read(buffer)
	if count > 0 {
		if !l.heard.Swap(true) && l.onHeard != nil {
			l.onHeard()
		}
		l.judge(buffer[:count])
		if l.freezeTimer != nil {
			l.framing.feed(buffer[:count])
			l.framedAsTLS.Store(l.framing.tls())
			l.midRecord.Store(l.framing.midRecord())
			total := l.total.Add(int64(count))
			switch {
			case total < freezeCeiling:
				l.freezeTimer.Reset(l.freezeStall)
			case total-int64(count) < freezeCeiling:
				l.freezeTimer.Stop()
				if l.onMoving != nil {
					l.onMoving()
				}
			}
		}
	}
	if err != nil {
		l.endedAt.CompareAndSwap(0, time.Now().UnixNano())
		if errors.Is(err, syscall.ECONNRESET) && l.midRecord.Load() && l.total.Load() < freezeCeiling {
			l.cut.Store(true)
		}
		if l.freezeTimer != nil {
			l.freezeTimer.Stop()
		}
	}
	return count, err
}

func (l *listener) answered() bool { return l.heard.Load() }

// tlsFraming follows the record headers of an answer, to say whether it is
// TLS and whether it last stopped inside a record. Bytes whose first header is
// not one TLS writes are left alone from then on.
type tlsFraming struct {
	header  [5]byte
	have    int
	left    int
	records int
	foreign bool
}

func (f *tlsFraming) feed(chunk []byte) {
	for len(chunk) > 0 && !f.foreign {
		if f.left > 0 {
			taken := min(f.left, len(chunk))
			f.left -= taken
			chunk = chunk[taken:]
			continue
		}
		copied := copy(f.header[f.have:], chunk)
		f.have += copied
		chunk = chunk[copied:]
		if f.have < len(f.header) {
			return
		}
		if f.header[0] < 0x14 || f.header[0] > 0x17 || f.header[1] != 0x03 {
			f.foreign = true
			return
		}
		f.left = int(f.header[3])<<8 | int(f.header[4])
		f.have = 0
		f.records++
	}
}

func (f *tlsFraming) tls() bool { return !f.foreign && f.records > 0 }

func (f *tlsFraming) midRecord() bool { return f.tls() && (f.left > 0 || f.have > 0) }

// directionOfStream answers where a terminated connection goes, reading the
// name out of the stream when nothing cheaper knows it. The last result is
// false where the flow cannot be told from other names of its address.
func (h *Handler) directionOfStream(
	connection firstBytes,
	destination netip.AddrPort,
) (router.Direction, string, []byte, bool) {
	if name, known := h.decider.KnownName(destination, router.ProtocolTCP); known {
		direction := h.decider.DirectionFor(name, destination, router.ProtocolTCP)
		if !h.readsKnown(direction, name, destination) {
			return direction, name, nil, true
		}
		// A strategy needs the first payload whole, and a handshake larger than a segment reaches the relay in pieces.
		payload, named := h.firstPayload(connection)
		name, learnable := h.decider.NameOnTheWire(destination.Addr(), named)
		return direction, name, payload, learnable
	}

	// A bounded wait turns a burst that would misroute into one that is slower.
	release, ok := h.waitForAPlaceToRead(
		"too many flows are being read for a name; taking the default direction unless a rule forbids it",
	)
	if !ok {
		return h.decider.Undecided(destination, router.ProtocolTCP), "", nil, true
	}
	defer release()

	h.read.Add(1)
	prefix, name := readName(connection)
	return h.decider.ForName(name, destination), name, prefix, true
}

// readsKnown answers whether a flow whose name is known is read before it is
// dialled: one the bypass writes, and one a race may be run for.
func (h *Handler) readsKnown(direction router.Direction, name string, target netip.AddrPort) bool {
	switch direction {
	case router.DirectionDirectDPI:
		strategy, _ := h.strategyFor(name, target, router.ProtocolTCP)
		return strategy.TouchesPayload() || h.decider.Doubted(name, target.Addr())
	case router.DirectionDirect:
		return h.decider.Doubted(name, target.Addr())
	}
	return false
}

// firstPayload reads the whole of what an application opened a flow with,
// which is what a strategy is written against. Nil when there was no room to
// read it.
func (h *Handler) firstPayload(connection firstBytes) ([]byte, string) {
	release, ok := h.waitForAPlaceToRead(
		"too many flows are being read at once; the bypass is writing what it is given",
	)
	if !ok {
		return nil, ""
	}
	defer release()

	return readName(connection)
}

// waitForAPlaceToRead takes one of the places a flow may be parked on a read
// in, or answers false when none came free in time. [crowded] is logged for the
// first flow of the session that found no place.
func (h *Handler) waitForAPlaceToRead(crowded string) (func(), bool) {
	waiting := time.NewTimer(sniffWait)
	defer waiting.Stop()

	select {
	case h.sniffing <- struct{}{}:
		return func() { <-h.sniffing }, true
	case <-waiting.C:
		if h.crowded.Add(1) == 1 {
			h.log(crowded)
		}
		return nil, false
	}
}

// firstBytes is what reading the head of a flow needs of it, so that the
// reading can be tested without a stack.
type firstBytes interface {
	Read(buffer []byte) (int, error)
	SetReadDeadline(deadline time.Time) error
}

// readName reads until the first bytes say what the flow is talking to, or
// until they say they never will.
func readName(connection firstBytes) ([]byte, string) {
	_ = connection.SetReadDeadline(time.Now().Add(sniffTimeout))
	defer func() { _ = connection.SetReadDeadline(time.Time{}) }()

	buffer := make([]byte, 0, 2048)

	for len(buffer) < sniffLimit {
		if len(buffer) == cap(buffer) {
			buffer = slices.Grow(buffer, 2048)
		}
		count, err := connection.Read(buffer[len(buffer):cap(buffer)])
		if count > 0 {
			buffer = buffer[:len(buffer)+count]

			if result, isTLS := classify.SniffTLS(buffer); isTLS {
				if !result.Incomplete {
					return buffer, result.Name
				}
				continue
			}
			if result, isHTTP := classify.SniffHTTP(buffer); isHTTP {
				if !result.Incomplete {
					return buffer, result.Name
				}
				continue
			}
			return buffer, ""
		}
		if err != nil {
			return buffer, ""
		}
	}
	return buffer, ""
}

// refusalOf names which of the two ways out failed, and how. The destination
// inside the error is redacted at the logging seam.
func refusalOf(tunnelled bool, err error) (refusal, string) {
	switch {
	case !tunnelled:
		return refusedPast, "a connection past the tunnel could not be opened: " + err.Error()
	case errors.Is(err, ErrNoAddress):
		return refusedFamily, "a connection into the tunnel was refused: it carries no address of that family"
	case errors.Is(err, context.DeadlineExceeded):
		return refusedTimeout, "a connection into the tunnel timed out"
	default:
		return refusedInside, "a connection into the tunnel could not be opened: " + err.Error()
	}
}

type refusal int

const (
	refusedPast refusal = iota
	refusedFamily
	refusedTimeout
	refusedInside
	refusedUnreachable
	refusalKinds
)

func (h *Handler) dialTCP(
	ctx context.Context,
	direction router.Direction,
	destination netip.AddrPort,
	strategy dpi.Strategy,
) (net.Conn, bool, error) {
	if direction == router.DirectionTunnel {
		// A flow that reaches here without a tunnel was kept off the open network.
		if h.tunneller == nil {
			return nil, true, errNoTunnel
		}
		connection, err := h.tunneller.DialTunnel(ctx, destination)
		return connection, true, err
	}
	if direction == router.DirectionDirectDPI {
		connection, err := h.dialer.DialSegmented(
			ctx, "tcp", destination.String(), strategy.MaxSegment, h.log,
		)
		return connection, false, err
	}
	connection, err := h.dialer.DialContext(ctx, "tcp", destination.String())
	return connection, false, err
}

func (h *Handler) serveUDP(connection adapter.UDPConn) {
	defer connection.Close()

	destination := destinationOf(connection.ID())
	if !destination.IsValid() {
		return
	}
	if h.ours(destination) {
		if destination.Port() == resolverPort {
			h.resolver.ServeDatagrams(context.Background(), connection, dnsSessionTimeout)
		}
		return
	}

	// A decision the classifier made from the Initial is taken as made, since DNS may not know that name.
	name, _ := h.decider.KnownName(destination, router.ProtocolUDP)
	direction := h.decider.DirectionFor(name, destination, router.ProtocolUDP)
	strategy, mark := h.strategyFor(name, destination, router.ProtocolUDP)
	if claim, claimed := h.decider.Claimed(flowOf(connection.ID(), destination)); claimed {
		name, direction, strategy, mark = claim.Name, claim.Direction, claim.Strategy, claim.Mark
	}
	isResolver := destination.Port() == resolverPort

	// A voice call reaches an address a gateway named, so only its first datagram says the bypass applies.
	first, opened := readFirstDatagram(connection)
	if !opened {
		return
	}
	if !isResolver && name == "" && direction.PastTheTunnel() && direction != router.DirectionDirectDPI {
		if matched, ok := h.decider.MatchContent(first); ok {
			direction = router.DirectionDirectDPI
			strategy, mark = matched, classify.MarkContent
		}
	}

	if direction == router.DirectionBlock {
		h.blocked.Add(1)
		return
	}
	var stage *dpi.Stage
	if direction == router.DirectionDirectDPI {
		stage = h.stageOf(destination.Addr(), router.ProtocolUDP, mark)
		stage.Decide()
	}

	network := "udp4"
	if destination.Addr().Is6() {
		network = "udp6"
	}
	outside, err := h.dialer.ListenPacket(context.Background(), network, "")
	if err != nil {
		h.refused.Add(1)
		stage.End(dpi.OutcomeUnopened)
		h.log("a datagram association past the tunnel could not be opened")
		return
	}
	defer outside.Close()

	if direction == router.DirectionDirectDPI {
		outside = dpi.NewPacketConn(outside, strategy, h.log, stage.Counts())
	}

	remote := net.UDPAddrFromAddrPort(destination)

	// Sent before the relay starts, so the wrapper's fake reaches the wire first.
	if _, err := outside.WriteTo(first, remote); err != nil {
		return
	}
	h.sent.Add(int64(len(first)))

	// An association has no half-close, so it ends when both sides are quiet or either is gone.
	ended := func(err error) {
		if timeout := net.Error(nil); errors.As(err, &timeout) && timeout.Timeout() {
			return
		}
		_ = connection.Close()
		_ = outside.Close()
	}
	// Counted at the first datagram back, as the end comes a minute after the last.
	var heard atomic.Bool
	answered := func() {
		if !heard.Swap(true) {
			stage.End(dpi.OutcomeAnswered)
		}
	}
	quiet := &association{timeout: sessionTimeout}
	if isResolver && isDNSMessage(first) {
		quiet.brief = dnsSessionTimeout
	}
	quiet.carried()
	group := sync.WaitGroup{}
	group.Add(2)
	go func() {
		defer group.Done()
		ended(h.copyDatagrams(outside, connection, remote, netip.AddrPort{}, nil, false, quiet))
	}()
	go func() {
		defer group.Done()
		// The outside socket is unconnected, so reading needs the far end to turn others away.
		ended(h.copyDatagrams(connection, outside, nil, destination, answered, isResolver, quiet))
	}()
	group.Wait()
	if !heard.Load() {
		stage.End(dpi.OutcomeSilent)
	}
}

// readFirstDatagram takes the datagram that opened an association off the
// application side, bounded by [sniffTimeout].
func readFirstDatagram(connection net.PacketConn) ([]byte, bool) {
	owned := datagramBuffers.Get().(*[]byte)
	defer datagramBuffers.Put(owned)
	_ = connection.SetReadDeadline(time.Now().Add(sniffTimeout))
	defer func() { _ = connection.SetReadDeadline(time.Time{}) }()
	count, _, err := connection.ReadFrom(*owned)
	if count <= 0 || err != nil {
		return nil, false
	}
	return bytes.Clone((*owned)[:count]), true
}

// datagramBuffers holds the read buffers of the associations past the tunnel,
// 64 KiB each and two per association, which outlives its last packet by a
// minute.
var datagramBuffers = sync.Pool{
	New: func() any {
		buffer := make([]byte, maxDatagram)
		return &buffer
	},
}

// association is when a datagram association last carried anything either way.
// A direction quiet past [timeout] goes on reading while the other is busy.
type association struct {
	timeout time.Duration
	// brief, where set, ends the association sooner while every datagram it carried read as DNS.
	brief      time.Duration
	lengthened atomic.Bool
	last       atomic.Int64
}

func (a *association) carried() { a.last.Store(time.Now().UnixNano()) }

func (a *association) idle() time.Duration {
	if a.brief > 0 && !a.lengthened.Load() {
		return a.brief
	}
	return a.timeout
}

func (a *association) quiet() bool {
	return time.Since(time.Unix(0, a.last.Load())) >= a.idle()
}

// saw takes the brief timeout away for good at a datagram that is not DNS, as
// another protocol on port 53 may stay quiet for longer between packets.
func (a *association) saw(datagram []byte) {
	if a.brief > 0 && !a.lengthened.Load() && !isDNSMessage(datagram) {
		a.lengthened.Store(true)
	}
}

// isDNSMessage answers whether a datagram reads as a standard query or its
// answer about exactly one question.
func isDNSMessage(datagram []byte) bool {
	var parser dnsmessage.Parser
	header, err := parser.Start(datagram)
	if err != nil || header.OpCode != 0 {
		return false
	}
	if _, err := parser.Question(); err != nil {
		return false
	}
	_, err = parser.Question()
	return errors.Is(err, dnsmessage.ErrSectionDone)
}

// copyDatagrams moves one direction of an association until a side fails or
// the whole association falls quiet. [from], where valid, is the only sender
// accepted, so a stranger cannot put a name into the map.
func (h *Handler) copyDatagrams(
	destination net.PacketConn,
	source net.PacketConn,
	to net.Addr,
	from netip.AddrPort,
	inbound func(),
	resolver bool,
	both *association,
) error {
	owned := datagramBuffers.Get().(*[]byte)
	defer datagramBuffers.Put(owned)
	buffer := *owned

	idle := relay.NewDeadline(source.SetReadDeadline, both.idle())
	for {
		_ = idle.Extend()
		count, sender, err := source.ReadFrom(buffer)
		if !sentBy(sender, from) {
			count = 0
		}
		if count > 0 {
			both.saw(buffer[:count])
			if resolver {
				h.decider.ObserveDNS(buffer[:count])
			}
			if inbound != nil {
				inbound()
				h.received.Add(int64(count))
			} else {
				h.sent.Add(int64(count))
			}
			if _, err := destination.WriteTo(buffer[:count], to); err != nil {
				return err
			}
			both.carried()
		}
		if timeout := net.Error(nil); errors.As(err, &timeout) && timeout.Timeout() && !both.quiet() {
			continue
		}
		if err != nil {
			return err
		}
	}
}

// relay moves the bytes of a terminated connection in both directions and
// answers with what crossed it. Only bytes that left on a protected socket are
// added to the session totals, as the AmneziaWG counters already hold the rest.
func (h *Handler) relay(
	local net.Conn,
	remote net.Conn,
	tunnelled bool,
) (received int64, sent int64) {
	sent, received = relayBuffers.Pipe(local, remote, nil, nil, sessionTimeout)
	if !tunnelled {
		h.sent.Add(sent)
		h.received.Add(received)
	}
	return received, sent
}

// The buffers the streams of terminated flows are copied on.
var relayBuffers = relay.NewBuffers(relayBuffer)

// strategyFor answers how the flows of a name are written, and the mark of the
// set: the classifier's answer, or the session's own set without one.
func (h *Handler) strategyFor(name string, target netip.AddrPort, protocol uint8) (dpi.Strategy, string) {
	if h.decider == nil {
		return h.strategy, classify.MarkPolicy
	}
	return h.decider.MarkedStrategyFor(name, target, protocol)
}

// destinationOf reads the address the application was trying to reach. The
// stack is promiscuous, so the local address of a terminated flow is the remote
// address of the original one.
func destinationOf(id stack.TransportEndpointID) netip.AddrPort {
	address, ok := netip.AddrFromSlice(id.LocalAddress.AsSlice())
	if !ok {
		return netip.AddrPort{}
	}
	return netip.AddrPortFrom(address.Unmap(), id.LocalPort)
}

// flowOf is the datagram flow an association was opened by, as the
// demultiplexer saw it.
func flowOf(id stack.TransportEndpointID, destination netip.AddrPort) router.Flow {
	return router.Flow{
		Protocol: router.ProtocolUDP,
		Source:   sourceOf(id),
		Target:   destination,
	}
}

func sourceOf(id stack.TransportEndpointID) netip.AddrPort {
	source, _ := netip.AddrFromSlice(id.RemoteAddress.AsSlice())
	return netip.AddrPortFrom(source.Unmap(), id.RemotePort)
}

// sentBy answers whether a datagram came from the far end this association
// belongs to. An invalid [expected] is the direction that reads from the
// application, where the stack is the only sender there can be.
func sentBy(sender net.Addr, expected netip.AddrPort) bool {
	if !expected.IsValid() {
		return true
	}
	address, ok := sender.(*net.UDPAddr)
	if !ok {
		return false
	}
	got := address.AddrPort()
	return got.Port() == expected.Port() &&
		got.Addr().Unmap() == expected.Addr().Unmap()
}
