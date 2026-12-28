package classify

import (
	"net/netip"
	"reflect"
	"slices"
	"strconv"
	"sync"
	"sync/atomic"
	"time"

	"verqis-awg-router/router"
	"verqis.local/dpi"
)

const (
	// Addresses the map of names holds.
	defaultNameLimit = 4096

	// Flows held at once for a QUIC ClientHello, enough for fifty connections.
	defaultHoldLimit = 256

	// Where a resolver is asked openly.
	resolverPort = 53

	// Where a resolver is asked over TLS, so a flow to it is names resolved out of our sight.
	encryptedResolverPort = 853

	// Where the system asks a resolver it knows over HTTP/3.
	http3Port = 443

	// Datagram flows carrying a decision to their socket at once, and for how long.
	claimLimit    = 1024
	claimLifetime = 10 * time.Second
)

// Local answers whether an address belongs to something this device serves
// itself. Only the resolver does, and only when one was raised.
type Local interface {
	Owns(address netip.Addr) bool
}

// Classifier turns a destination into a direction.
//
// The fast path is a map lookup of a name learned from DNS. The slow path reads
// the name off the wire at the cost of a terminated connection, so only a name rule enters it.
type Classifier struct {
	rules atomic.Pointer[Rules]
	names *Names
	local Local
	log   func(string)

	// The names learned to be unreachable openly, or nil. Only a tunnel-less session learns.
	auto *AutoList

	// The sites moved into the tunnel, or nil where there is none.
	stalled *StalledList

	recent Recent

	unnamed atomic.Int64
	sniffed atomic.Int64
	crowded atomic.Int64

	// Said once a session and counted always, to keep a page of a hundred flows from flooding the log.
	saidStreamUnnamed atomic.Bool
	saidQUICUnnamed   atomic.Bool

	// When a flow to somebody else's encrypted resolver was last seen, in Unix nanoseconds.
	elsewhere atomic.Int64

	mutex  sync.Mutex
	holds  map[router.Flow]*Handshake
	claims map[router.Flow]claimed
	// The names a race is being run for, one at a time per name.
	racing map[string]struct{}
}

// Claim is the decision made about a datagram flow from its own Initial,
// handed to the socket that carries it, where the name read out of the datagram is gone.
type Claim struct {
	Name      string
	Direction Direction
	Strategy  dpi.Strategy
	Mark      string
}

type claimed struct {
	Claim
	at time.Time
}

// NewClassifier builds the decider of one session. [local] is the resolver
// this artifact answers on, or nil. [auto] is the learned list, or nil.
func NewClassifier(rules Rules, local Local, auto *AutoList, log func(string)) *Classifier {
	if log == nil {
		log = func(string) {}
	}
	classifier := &Classifier{
		local:  local,
		log:    log,
		auto:   auto,
		holds:  make(map[router.Flow]*Handshake),
		claims: make(map[router.Flow]claimed),
		racing: make(map[string]struct{}),
	}
	// Asked without a flow, so the rules held to a protocol or ports take no part.
	classifier.names = NewNames(defaultNameLimit, func(name string, address netip.Addr) Direction {
		return classifier.resolve(name, netip.AddrPortFrom(address, 0), router.ProtocolTCP)
	})
	classifier.sayUnread(rules)
	classifier.rules.Store(&rules)
	return classifier
}

// SetRules gives a running session new rules. Learned names stay, and only
// whether they still agree is judged again.
func (c *Classifier) SetRules(rules Rules) {
	c.sayUnread(rules)
	c.rules.Store(&rules)
	c.auto.Reclimb(rules.ClimbMarks, len(rules.Climb))
	c.names.Reassess()
}

func (c *Classifier) sayUnread(rules Rules) {
	for _, err := range rules.unread {
		c.log(err.Error())
	}
}

var _ router.Decider = (*Classifier)(nil)

func (c *Classifier) Default() Direction { return c.rules.Load().Default }

// Undecided is where a flow goes whose name there was no room to read: the way of its address,
// or a block where a rule about a name could be stricter. A refused flow is retried by the application.
func (c *Classifier) Undecided(target netip.AddrPort, protocol uint8) Direction {
	rules := c.rules.Load()
	direction := c.resolve("", target, protocol)
	_, ruled := rules.MatchAddressFlowRule(target.Addr(), Traffic{Protocol: protocol, Port: target.Port()})
	if !ruled && rules.Confines(direction) {
		return router.DirectionBlock
	}
	return direction
}

// Direction is re-exported so callers need not import the router.
type Direction = router.Direction

func (c *Classifier) Decide(flow router.Flow, payload []byte) (Direction, router.Verdict) {
	direction, verdict := c.decide(flow, payload)
	// A name learned between two datagrams decides a flow whose hello is half read.
	if verdict != router.VerdictHold {
		c.Forget(flow)
	}
	if verdict == router.VerdictForward && c.keepsSTUNInside(flow, direction, payload) {
		return router.DirectionTunnel, verdict
	}
	return direction, verdict
}

// keepsSTUNInside is asked only under a tunnel default, where a binding request
// past the tunnel would answer from an address the page never showed.
func (c *Classifier) keepsSTUNInside(flow router.Flow, direction Direction, payload []byte) bool {
	rules := c.rules.Load()
	if !rules.STUNInTunnel || rules.Default != router.DirectionTunnel {
		return false
	}
	if flow.Protocol != router.ProtocolUDP || direction != router.DirectionDirect || !dpi.IsSTUN(payload) {
		return false
	}
	_, written := rules.MatchContent(payload)
	return !written
}

func (c *Classifier) decide(flow router.Flow, payload []byte) (Direction, router.Verdict) {
	rules := c.rules.Load()
	target := flow.Target.Addr()

	// A rule matching our own resolver would send the device's names elsewhere.
	if c.local != nil && c.local.Owns(target) {
		return router.DirectionLocal, router.VerdictForward
	}
	if rules.refusesEncrypted(flow) {
		return router.DirectionBlock, router.VerdictForward
	}
	// After the own-resolver check, so the system's probe of it is not taken for resolving elsewhere.
	if flow.Protocol == router.ProtocolTCP && flow.Target.Port() == encryptedResolverPort {
		c.elsewhere.Store(time.Now().UnixNano())
	}
	if name, current, known := c.known(flow.Target, flow.Protocol); known && (current || !readsItself(flow, payload)) {
		return c.refuseQUIC(flow, name, c.resolve(name, flow.Target, flow.Protocol), payload), router.VerdictForward
	}
	traffic := Traffic{Protocol: flow.Protocol, Port: flow.Target.Port()}
	if _, matched := rules.MatchAddressFlowRule(target, traffic); matched || rules.Empty() {
		return c.refuseQUIC(flow, "", c.resolve("", flow.Target, flow.Protocol), payload), router.VerdictForward
	}

	switch {
	case flow.Protocol == router.ProtocolUDP:
		return c.decideDatagram(flow, payload)

	case flow.Protocol == router.ProtocolTCP:
		// Reading the name means terminating the stream, which is the cost of the slow path.
		return c.resolve("", flow.Target, flow.Protocol), router.VerdictSniff

	default:
		return c.resolve("", flow.Target, flow.Protocol), router.VerdictForward
	}
}

// readsItself answers whether a flow can be asked its own name: a stream by the
// slow path, a datagram only where it is a QUIC Initial.
func readsItself(flow router.Flow, payload []byte) bool {
	return flow.Protocol == router.ProtocolTCP || flow.Protocol == router.ProtocolUDP && dpi.IsQUICInitial(payload)
}

// decideDatagram reads the QUIC Initial if this is one, and gives up at once if it is not.
func (c *Classifier) decideDatagram(flow router.Flow, payload []byte) (Direction, router.Verdict) {
	rules := c.rules.Load()
	// Checked from the header first, so a burst of non-Initial datagrams cannot fill the holds.
	if !dpi.IsQUICInitial(payload) {
		c.Forget(flow)
		return c.resolve("", flow.Target, flow.Protocol), router.VerdictForward
	}
	c.mutex.Lock()
	handshake, held := c.holds[flow]
	if !held {
		if len(c.holds) >= defaultHoldLimit {
			c.mutex.Unlock()
			// Counted apart from unnamed: nobody looked at this flow.
			if c.crowded.Add(1) == 1 {
				c.log("too many flows are waiting for a name; taking the default direction unless a rule forbids it")
			}
			return c.Undecided(flow.Target, flow.Protocol), router.VerdictForward
		}
		handshake = NewHandshake(defaultHandshakeLimit)
		c.holds[flow] = handshake
	}
	c.mutex.Unlock()

	result, isInitial := handshake.Feed(payload)
	if !isInitial {
		c.Forget(flow)
		return c.resolve("", flow.Target, flow.Protocol), router.VerdictForward
	}
	if result.Incomplete {
		return rules.Default, router.VerdictHold
	}

	c.Forget(flow)
	if result.Name == "" {
		c.unnamed.Add(1)
		if !c.saidQUICUnnamed.Swap(true) {
			c.log("a QUIC handshake carried no name; taking the default direction")
		}
	}
	direction := c.resolve(result.Name, flow.Target, router.ProtocolUDP)
	if c.blocksQUIC(result.Name, flow.Target, direction) {
		return router.DirectionBlock, router.VerdictForward
	}
	strategy, mark := c.MarkedStrategyFor(result.Name, flow.Target, router.ProtocolUDP)
	c.claim(flow, Claim{Name: result.Name, Direction: direction, Strategy: strategy, Mark: mark})
	return direction, router.VerdictForward
}

// claim keeps a decision for the socket of its flow. It is recorded before the held datagrams are released, which opens that socket.
func (c *Classifier) claim(flow router.Flow, decision Claim) {
	c.mutex.Lock()
	defer c.mutex.Unlock()
	if len(c.claims) >= claimLimit {
		return
	}
	c.claims[flow] = claimed{Claim: decision, at: time.Now()}
}

// Claimed hands over, once, the decision made about a datagram flow from its
// Initial. False for a flow decided without reading one.
func (c *Classifier) Claimed(flow router.Flow) (Claim, bool) {
	c.mutex.Lock()
	defer c.mutex.Unlock()
	decision, ok := c.claims[flow]
	if ok {
		delete(c.claims, flow)
	}
	return decision.Claim, ok
}

// refuseQUIC is [Classifier.blocksQUIC] for a flow decided without reading its Initial.
func (c *Classifier) refuseQUIC(flow router.Flow, name string, direction Direction, payload []byte) Direction {
	if flow.Protocol == router.ProtocolUDP && c.blocksQUIC(name, flow.Target, direction) && dpi.IsQUICInitial(payload) {
		return router.DirectionBlock
	}
	return direction
}

// blocksQUIC answers whether a QUIC flow bound for the bypass is dropped so the
// application falls back to TCP, where the handshake can be cut. The block is the policy's alone.
func (c *Classifier) blocksQUIC(name string, target netip.AddrPort, direction Direction) bool {
	return direction == router.DirectionDirectDPI && c.StrategyFor(name, target, router.ProtocolUDP).BlockQUIC
}

// MatchContent answers how a nameless datagram past the tunnel is written,
// chosen by its own shape. A voice call reaches an address no name rule sees.
func (c *Classifier) MatchContent(payload []byte) (dpi.Strategy, bool) {
	rules := c.rules.Load()
	return rules.MatchContent(payload)
}

// resolve is what the policy says of a flow to [target] plus what this session learned
// on its path. The learned half only turns plain direct into written, except [PlainRung]:
// a default-bypassed name silent with it goes plain. A [target] without a port is no flow.
func (c *Classifier) resolve(name string, target netip.AddrPort, protocol uint8) Direction {
	traffic := Traffic{Protocol: protocol, Port: target.Port()}
	direction := c.stated(name, target.Addr(), traffic)
	if direction.PastTheTunnel() && c.movesIntoTunnel(name, target.Addr(), traffic) {
		return router.DirectionTunnel
	}
	path, known := PathOf(target.Addr(), protocol)
	if !known {
		return direction
	}
	key := name
	if key == "" {
		key = AddressKey(target.Addr())
	}
	rung, learned := c.auto.Rung(key, path)
	switch {
	case !learned:
		return direction
	case rung == PlainRung:
		if direction == router.DirectionDirectDPI && c.bypassedByDefault(key, target.Addr(), traffic) {
			return router.DirectionDirect
		}
		return direction
	case direction == router.DirectionDirect:
		return router.DirectionDirectDPI
	}
	return direction
}

// bypassedByDefault answers whether a flow is written with the bypass only because everything is,
// with no rule naming it and none writing its address so. A country only sorts in bulk.
func (c *Classifier) bypassedByDefault(name string, target netip.Addr, traffic Traffic) bool {
	rules := c.rules.Load()
	if rules.Default != router.DirectionDirectDPI {
		return false
	}
	if _, named := rules.MatchFlowRule(name, traffic); named {
		return false
	}
	matched, found := rules.MatchAddressFlowRule(target, traffic)
	return !found || matched.Rule.Kind == KindGeoIP || matched.Direction != router.DirectionDirectDPI
}

// startRung is where an unlearned name goes on the first failure of such a flow: plain
// where the bypass was only a default, the first set otherwise.
func (c *Classifier) startRung(name string, target netip.AddrPort) int {
	if c.bypassedByDefault(name, target.Addr(), streamTo(target)) {
		return PlainRung
	}
	return 0
}

// StrategyFor answers how the flows of a name to [target] over [protocol] are
// written: the policy's set, or the climb's set at the name's rung. A rung past
// the end of a shortened climb is the last set.
func (c *Classifier) StrategyFor(name string, target netip.AddrPort, protocol uint8) dpi.Strategy {
	strategy, _ := c.MarkedStrategyFor(name, target, protocol)
	return strategy
}

// MarkedStrategyFor is [Classifier.StrategyFor] with the mark the flow is counted under.
func (c *Classifier) MarkedStrategyFor(name string, target netip.AddrPort, protocol uint8) (dpi.Strategy, string) {
	traffic := Traffic{Protocol: protocol, Port: target.Port()}
	rung, learned := 0, false
	if path, known := PathOf(target.Addr(), protocol); known {
		rung, learned = c.auto.Rung(name, path)
	}
	// [PlainRung] is learned by name, and a rule may write this flow with the bypass.
	learned = learned && (rung != PlainRung || c.bypassedByDefault(name, target.Addr(), traffic))
	return c.strategyAt(name, traffic, rung, learned)
}

// The marks of the sets that are not a rung of a marked climb. [MarkContent] is chosen past the classifier.
const (
	MarkPolicy  = "policy"
	MarkRule    = "rule"
	MarkContent = "content"
)

func (c *Classifier) strategyAt(name string, traffic Traffic, rung int, learned bool) (dpi.Strategy, string) {
	rules := c.rules.Load()
	// A learned name climbs first: it is evidence about this one name.
	if learned && len(rules.Climb) > 0 {
		place := min(max(rung, 0), len(rules.Climb)-1)
		if len(rules.ClimbMarks) == len(rules.Climb) {
			return rules.Climb[place], rules.ClimbMarks[place]
		}
		return rules.Climb[place], "rung" + strconv.Itoa(place)
	}
	// A set a rule named for this name comes before the policy's own.
	if strategy, named := rules.ProfileFor(name, traffic); named {
		return strategy, MarkRule
	}
	return rules.Strategy, MarkPolicy
}

// Attempt is one race offered for a name: the other way to write it and the
// path, rungs and epoch it was worked out against.
type Attempt struct {
	Name      string
	Direction Direction
	Strategy  dpi.Strategy
	Mark      string
	path      Path
	start     int
	rung      int
	epoch     uint64
}

// RaceAnswer is which way of a race answered first.
type RaceAnswer uint8

const (
	RaceUnanswered RaceAnswer = iota
	RaceStated
	RaceAlternative
)

// Doubted answers whether a stream of [name] to the family of [target] died
// unanswered moments ago.
func (c *Classifier) Doubted(name string, target netip.Addr) bool {
	path, known := PathOf(target, router.ProtocolTCP)
	return name != "" && known && c.auto.Doubted(name, path, time.Now())
}

// Alternative answers the way the name would be written after its next failure,
// to send beside the stated one. Offered only for a name in doubt, with no other
// race running. Every attempt is reported through [Classifier.Raced].
func (c *Classifier) Alternative(name string, target netip.AddrPort) (Attempt, bool) {
	if !c.Doubted(name, target.Addr()) || !c.startRace(name) {
		return Attempt{}, false
	}
	attempt, offered := c.alternative(name, target)
	if !offered {
		c.endRace(name)
	}
	return attempt, offered
}

func (c *Classifier) alternative(name string, target netip.AddrPort) (Attempt, bool) {
	direction := c.resolve(name, target, router.ProtocolTCP)
	if !direction.PastTheTunnel() {
		return Attempt{}, false
	}
	path, _ := PathOf(target.Addr(), router.ProtocolTCP)
	epoch, start := c.auto.Epoch(), c.startRung(name, target)
	next, moves := c.auto.Next(name, path, start)
	if !moves {
		return Attempt{}, false
	}
	attempt := Attempt{Name: name, path: path, start: start, rung: next, epoch: epoch}
	if next == PlainRung {
		attempt.Direction = router.DirectionDirect
		return attempt, true
	}
	attempt.Direction = router.DirectionDirectDPI
	attempt.Strategy, attempt.Mark = c.strategyAt(name, streamTo(target), next, true)
	if direction == router.DirectionDirectDPI && reflect.DeepEqual(attempt.Strategy, c.StrategyFor(name, target, router.ProtocolTCP)) {
		return Attempt{}, false
	}
	return attempt, true
}

func (c *Classifier) startRace(name string) bool {
	c.mutex.Lock()
	defer c.mutex.Unlock()
	if _, running := c.racing[name]; running {
		return false
	}
	c.racing[name] = struct{}{}
	return true
}

func (c *Classifier) endRace(name string) {
	c.mutex.Lock()
	defer c.mutex.Unlock()
	delete(c.racing, name)
}

// Raced is the outcome of a flow sent two ways: the alternative answering first
// moves the name there, the stated way answering clears its failures.
func (c *Classifier) Raced(attempt Attempt, answer RaceAnswer) {
	c.endRace(attempt.Name)
	switch answer {
	case RaceStated:
		c.auto.Settle(attempt.Name, attempt.path, attempt.epoch)
	case RaceAlternative:
		if c.auto.Advance(attempt.Name, attempt.path, attempt.start, attempt.rung, attempt.epoch) {
			c.log("a raced name answered the other way first and is written that way from now on")
		}
	}
}

// Epoch names the state of the learned list a flow starts in. See [AutoList.Epoch].
// A session learns the bypass or moves sites, never both, so one of the lists is nil.
func (c *Classifier) Epoch() uint64 {
	if c.stalled != nil {
		return c.stalled.Epoch()
	}
	return c.auto.Epoch()
}

// Answered is a stream of [name] to [target] that carried more than any freeze
// lets through. It clears the failures counted against the name on that path.
func (c *Classifier) Answered(name string, target netip.Addr, epoch uint64) {
	if path, known := PathOf(target, router.ProtocolTCP); known {
		c.auto.Settle(name, path, epoch)
	}
}

// stated is the policy's answer: the rule about the name, then the address, then
// the default. The desktop resolves in the same order.
func (c *Classifier) stated(name string, target netip.Addr, traffic Traffic) Direction {
	rules := c.rules.Load()
	if name != "" {
		if matched, found := rules.MatchFlowRule(name, traffic); found {
			return matched.Direction
		}
	}
	if matched, found := rules.MatchAddressFlowRule(target, traffic); found {
		return matched.Direction
	}
	return rules.Default
}

// ForName is the answer for a name the slow path read out of a stream. An empty
// name means ECH or a protocol with none, and the address decides.
func (c *Classifier) ForName(name string, target netip.AddrPort) Direction {
	c.sniffed.Add(1)
	if name == "" {
		c.unnamed.Add(1)
		if !c.saidStreamUnnamed.Swap(true) {
			c.log("a stream carried no name; taking the default direction")
		}
	}
	return c.resolve(name, target, router.ProtocolTCP)
}

// DirectionFor is [Classifier.ForName] for a flow nothing was read out of. It
// counts nothing, since the counters are of slow-path reads.
func (c *Classifier) DirectionFor(name string, target netip.AddrPort, protocol uint8) Direction {
	return c.resolve(name, target, protocol)
}

// Refuses answers whether a rule sends every flow of [name] nowhere.
func (c *Classifier) Refuses(name string) bool {
	direction, _ := c.rules.Load().Match(name)
	return direction == router.DirectionBlock
}

// StaysLocal answers whether the LAN bypass is what takes [flow] past the tunnel. A question for
// names is no such flow wherever it goes: a resolver in the local network asks the internet in turn.
func (c *Classifier) StaysLocal(flow router.Flow, payload []byte) bool {
	target := flow.Target
	if c.local != nil && c.local.Owns(target.Addr()) || target.Port() == resolverPort || target.Port() == encryptedResolverPort {
		return false
	}
	traffic := Traffic{Protocol: flow.Protocol, Port: target.Port()}
	matched, found := c.rules.Load().MatchAddressFlowRule(target.Addr(), traffic)
	if !found || matched.Rule.Origin != OriginLocalNetwork {
		return false
	}
	name, _, _ := c.known(target, flow.Protocol)
	direction := c.resolve(name, target, flow.Protocol)
	return direction.PastTheTunnel() && !c.keepsSTUNInside(flow, direction, payload)
}

// InLocalNetwork answers whether the LAN bypass is what decides [address], so
// the device reaches it in its own network and the tunnel does not.
func (c *Classifier) InLocalNetwork(address netip.Addr) bool {
	matched, found := c.rules.Load().MatchAddressRule(address)
	return found && matched.Rule.Origin == OriginLocalNetwork
}

// NoteUnreachable is one flow that sent its handshake and was answered with
// nothing, the only evidence a middlebox's cut leaves. The name never reaches
// the log. Only a stream is noted, and it teaches the family of [target] alone.
func (c *Classifier) NoteUnreachable(name string, target netip.AddrPort, epoch uint64) {
	c.noteStalled(name, target, epoch)
	path, known := PathOf(target.Addr(), router.ProtocolTCP)
	if !known || !c.auto.Note(name, path, c.startRung(name, target), time.Now(), epoch) {
		return
	}
	if rung, _ := c.auto.Rung(name, path); rung == PlainRung {
		c.log("a name the bypass wrote by default answered nothing and will be tried without it")
		return
	}
	c.log("a name answered nothing at all and will be written with the bypass from now on")
}

// NoteFrozen is [Classifier.NoteUnreachable] for a flow whose body started and
// then froze. On the last set of the climb it marks the name instead, for the
// client to offer the tunnel.
func (c *Classifier) NoteFrozen(name string, target netip.AddrPort, epoch uint64) {
	c.noteStalled(name, target, epoch)
	path, known := PathOf(target.Addr(), router.ProtocolTCP)
	if !known {
		return
	}
	if c.auto.NoteFrozen(name, path, c.startRung(name, target), time.Now(), epoch) {
		c.log("a name froze mid-body and moved on the learned list")
	}
}

// AutoNames is the learned list as it travels to the client, one name per line.
func (c *Classifier) AutoNames() string { return c.auto.Names() }

// RecentNames is what this session resolved last, newest first.
func (c *Classifier) RecentNames() []string { return c.recent.Names() }

// ForgetAuto empties the learned list while the session runs.
func (c *Classifier) ForgetAuto() {
	c.auto.Forget()
	c.stalled.Forget()
}

// ForgetAutoName takes one name off the learned list while the session runs.
func (c *Classifier) ForgetAutoName(name string) {
	c.auto.ForgetName(name)
	c.stalled.ForgetName(canonical(name))
}

// NetworkChanged forgets the failures the learned list was counting and marks
// the answered names as from the old network.
func (c *Classifier) NetworkChanged() {
	c.auto.NetworkChanged()
	c.stalled.NetworkChanged()
	c.names.NetworkChanged()
}

// AdoptAuto writes learned names with the rungs of the network moved to.
func (c *Classifier) AdoptAuto(seed []AutoName) { c.auto.Adopt(seed) }

func (c *Classifier) Forget(flow router.Flow) {
	c.mutex.Lock()
	defer c.mutex.Unlock()
	delete(c.holds, flow)
}

// ObserveDNS learns from one answer whose question was not seen, and takes it for
// one of the network the device is on.
func (c *Classifier) ObserveDNS(payload []byte) { c.ObserveQuestion()(payload) }

// ObserveQuestion is called as a question is asked and answers what learns from its
// answer, so one that comes after a change of network is not taken for the new network's.
func (c *Classifier) ObserveQuestion() func(payload []byte) {
	network := c.names.Network()
	return func(payload []byte) { c.observe(network, payload) }
}

func (c *Classifier) observe(network uint64, payload []byte) {
	answers := ParseAnswers(payload)
	if len(answers) == 0 {
		return
	}
	c.recent.Note(answers[0].Name)

	observations := make([]Observation, 0, len(answers))
	for _, answer := range answers {
		address := answer.Address.Unmap()
		observations = append(observations, Observation{
			Name:    answer.Name,
			Address: address,
			TTL:     answer.TTL,
		})
	}
	c.names.Observe(network, observations)
}

// Reset forgets every learned name. A session kept across a network change calls
// [Classifier.NetworkChanged] instead, since an unreadable flow has no other name to go by.
func (c *Classifier) Reset() {
	c.names.Clear()

	c.mutex.Lock()
	defer c.mutex.Unlock()
	c.holds = make(map[router.Flow]*Handshake)
	c.claims = make(map[router.Flow]claimed)
}

// Expire is called on a timer.
func (c *Classifier) Expire() {
	c.names.Expire()

	deadline := time.Now().Add(-claimLifetime)
	c.mutex.Lock()
	defer c.mutex.Unlock()
	for flow, decision := range c.claims {
		if decision.at.Before(deadline) {
			delete(c.claims, flow)
		}
	}
}

// Counters are what the diagnostics show: flows terminated to be named, and
// flows that could not be named. Names never appear.
func (c *Classifier) Sniffed() int64 { return c.sniffed.Load() }
func (c *Classifier) Unnamed() int64 { return c.unnamed.Load() }
func (c *Classifier) Names() int     { return c.names.Len() }
func (c *Classifier) Contested() int { return c.names.Contested() }

// AutoFull answers whether the automatic list has stopped learning names.
func (c *Classifier) AutoFull() bool { return c.auto.Overflowed() }

// Crowded is how many flows took the default direction for lack of room to hold
// them. It is apart from [Classifier.Unnamed], a handshake with no name.
func (c *Classifier) Crowded() int64 { return c.crowded.Load() }

// Silent is a policy with no rule about a name. Such a session decides on the
// first packet and never holds, reads or terminates anything.
func (c *Classifier) Silent() bool { return c.rules.Load().Empty() }

// ResolvedElsewhereAt is when a flow to somebody else's encrypted resolver was
// last seen, in Unix nanoseconds, or zero. It is observed because strict
// Private DNS still asks us for its own resolver's name, so no query count tells.
func (c *Classifier) ResolvedElsewhereAt() int64 { return c.elsewhere.Load() }

// Exposed answers, for the resolver, whether a name's flows leave past the
// tunnel to any hinted address, as [Classifier.stated] answers without a flow.
func (c *Classifier) Exposed(name string, hints []netip.Addr) bool {
	rules := c.rules.Load()
	name = canonical(name)
	if len(hints) == 0 {
		if direction, matched := rules.Match(name); matched {
			return direction.PastTheTunnel()
		}
		return rules.Default.PastTheTunnel()
	}
	for _, hint := range hints {
		if c.stated(name, hint.Unmap(), Traffic{}).PastTheTunnel() {
			return true
		}
	}
	return false
}

// KnownName is what the slow path asks before terminating anything. A stream is
// not told a name answered on a network the device has left, as it can be read for its own.
func (c *Classifier) KnownName(address netip.AddrPort, protocol uint8) (string, bool) {
	name, current, known := c.known(address, protocol)
	if !known || !current && protocol == router.ProtocolTCP {
		return "", false
	}
	return name, true
}

// known is the name the map holds for an address, given only where every name
// of the address sends this flow one way. Two names past the tunnel may differ
// in the set a rule or a climb gave them.
func (c *Classifier) known(address netip.AddrPort, protocol uint8) (name string, current bool, ok bool) {
	names, current, ok := c.names.Candidates(address.Addr())
	if !ok {
		return "", false, false
	}
	newest := names[len(names)-1]
	direction := c.resolve(newest, address, protocol)
	others := names[:len(names)-1]
	for _, name := range others {
		if c.resolve(name, address, protocol) != direction {
			return "", false, false
		}
	}
	if len(others) == 0 || direction != router.DirectionDirectDPI {
		return newest, current, true
	}
	strategy := c.StrategyFor(newest, address, protocol)
	for _, name := range others {
		if !reflect.DeepEqual(c.StrategyFor(name, address, protocol), strategy) {
			return "", false, false
		}
	}
	return newest, current, true
}

// NameOnTheWire answers which name of a known address a flow is learned as once
// its hello was read: the one it named, else the map's (an ECH hello names its
// front). False where several names fit and none was named.
func (c *Classifier) NameOnTheWire(address netip.Addr, named string) (string, bool) {
	names, current, ok := c.names.Candidates(address)
	if !ok || !current {
		return named, named != ""
	}
	if named != "" && slices.Contains(names, named) {
		return named, true
	}
	return names[len(names)-1], len(names) == 1
}
