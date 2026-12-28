// Package awgrouter is the whole artifact as Kotlin sees it.
//
// One session is: the descriptor the system handed over, a demultiplexer on it,
// AmneziaWG on one branch and a terminating stack on the other.
package awgrouter

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net"
	"net/netip"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"verqis-awg-router/awg"
	"verqis-awg-router/classify"
	"verqis-awg-router/direct"
	"verqis-awg-router/logging"
	"verqis-awg-router/mtu"
	"verqis-awg-router/resolve"
	"verqis-awg-router/router"
	"verqis-awg-router/socks"
	"verqis.local/dpi"
	"verqis.local/enginecommon"

	"verqis.local/netkit/crashes"
	"verqis.local/netkit/dnswire"
	"verqis.local/netkit/telegram"
	"verqis.local/netkit/wghop"
	"verqis.local/wgextras"
)

// Version is stamped by the build script from the amneziawg-go version in
// go.mod, so the log cannot claim an engine the artifact does not contain.
var Version = "unknown"

// SetLogAliasKey hands over the key the phone's log aliases are made with.
// An empty key writes `<redacted>` again.
func SetLogAliasKey(key []byte) {
	logging.SetAliasKey(key)
}

const (
	// TCP has no close handling: idleness covers a clean close and a vanished peer.
	conntrackLimit = 8192
	conntrackIdle  = 5 * time.Minute

	// What the table remembers about a destination after its flow went quiet.
	conntrackMemory = 30 * time.Minute

	// Sweep period of held handshakes, the flow table and the map of names.
	sweepInterval = 30 * time.Second

	shutdownLimit = 2 * time.Second

	interfaceName = "awg0"

	// Repeats absorb packet loss unrelated to size.
	probeTimeout  = 2 * time.Second
	probePatience = 500 * time.Millisecond
	probeAttempts = 3

	// Content is padded to a multiple of sixteen before encryption.
	probeStep = 16

	// Floors as in `PacketSize.kt`: IPv6 may not go below 1280.
	minimumMtuV4 = 576
	minimumMtuV6 = 1280
)

var errAlreadyRunning = errors.New("the router is already running")

// Protector is `VpnService.protect`. Every socket that leaves the device goes
// through it, or it would leave through the tunnel it is reading from.
type Protector interface {
	Protect(descriptor int32) bool
}

// Binder is `Network.bindSocket`: it ties a socket to one network, so a second
// channel is a second link. A socket left on the default route leaves where the
// first one does.
type Binder interface {
	Bind(descriptor int32, channel int64) bool
}

// Logger receives messages already redacted.
type Logger interface {
	Log(message string)
}

// What an [Owner] answers of a flow. OwnerAdmittedLocally is an app kept off the
// network with [local] true: the flow leaves past the tunnel or nowhere.
const (
	OwnerRefused         = 0
	OwnerAdmitted        = 1
	OwnerAdmittedLocally = 2
)

// Owner judges an outbound flow by the app owning it (strict split, amnezia-client#2457).
// [network] is "tcp" or "udp", [local] whether the LAN bypass takes the flow past the tunnel.
// [Owner.Strict] is false where it only blocks apps.
type Owner interface {
	Admit(network, sourceIP string, sourcePort int, targetIP string, targetPort int, local bool) int
	Strict() bool
}

func admissionOf(answer int) router.Admission {
	switch answer {
	case OwnerAdmitted:
		return router.Admitted
	case OwnerAdmittedLocally:
		return router.AdmittedLocally
	default:
		return router.Refused
	}
}

// MeteredBudget hears that the metered bytes reached the ceiling of
// [Router.UseChannel]. Called once per ceiling, on its own goroutine.
type MeteredBudget interface {
	Spent()
}

type Router struct {
	protector Protector
	binder    Binder
	logger    Logger
	owner     Owner
	budget    MeteredBudget

	// Servers the next start goes through, and XRay of this process before them.
	entries   []wghop.Hop
	entryDoor *awg.EntryDoor

	mutex      sync.Mutex
	running    bool
	descriptor tunDevice
	tunnel     *awg.Tunnel
	inner      *router.Device
	netstack   *awg.Netstack
	stack      *direct.Stack
	dialer     *direct.Dialer
	reach      *router.Reach
	demux      *router.Demux
	classifier *classify.Classifier

	// The policy the classifier was last given.
	policy    string
	tunnelled bool

	resolver *resolve.Resolver
	network  atomic.Pointer[resolve.Network]
	sweeper  chan struct{}
	telegram *telegram.Relay

	// The flow registry cannot take the mutex, which tearDown holds.
	slowDemux atomic.Pointer[router.Demux]

	// Read without the mutex: a stop holds it through the whole teardown.
	readTunnel     atomic.Pointer[awg.Tunnel]
	readPort       atomic.Pointer[socks.Server]
	readClassifier atomic.Pointer[classify.Classifier]

	saidAutoFull atomic.Bool

	// The listener of a proxy session, nil for a descriptor session.
	proxy      *socks.Server
	proxyRoute *proxyRoute

	// The last StartProxy failed on its listener alone: gomobile passes errors as text.
	portRefused bool

	// Fixed for the session and measured against by the MTU probe.
	mtu   int
	local []netip.Addr

	// Read on the delivery path of every decrypted packet, so not behind the mutex.
	probe atomic.Pointer[echoProbe]

	// Ends the measurement in flight, which can take the best part of a minute.
	measuring atomic.Pointer[context.CancelFunc]

	// Read on the same path and for the same reason as probe.
	cover      atomic.Pointer[coverRunner]
	coverSpent wgextras.CoverTally

	// The UAPI configuration and the post-quantum exchange of this session.
	configuration     string
	postQuantum       atomic.Int32
	postQuantumCancel context.CancelFunc

	// Bytes delivered to the applications, cover and measurements excluded.
	carried atomic.Uint64
}

func NewRouter(protector Protector, binder Binder, logger Logger) *Router {
	return &Router{protector: protector, binder: binder, logger: logger}
}

// SetOwner installs the owner gate for the next session, before [Router.Start].
// A nil owner leaves every flow ungated.
func (r *Router) SetOwner(owner Owner) {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	r.owner = owner
}

// SetMeteredBudget installs the metered-ceiling listener for the next session,
// before [Router.Start].
func (r *Router) SetMeteredBudget(budget MeteredBudget) {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	r.budget = budget
}

// Start raises the tunnel on [descriptor], which this package owns from the
// moment of the call: Stop or a failed start closes it. [extraChannels] is fixed
// at start, the engine takes a receive position per link.
func (r *Router) Start(
	descriptor int32,
	mtu int32,
	addresses string,
	configuration string,
	policy string,
	resolverAddresses string,
	resolverUpstream string,
	extraChannels int32,
) (failure error) {
	defer crashes.Caught(&failure)
	return r.start(session{
		descriptor:        descriptor,
		mtu:               mtu,
		addresses:         addresses,
		configuration:     configuration,
		policy:            policy,
		resolverAddresses: resolverAddresses,
		resolverUpstream:  resolverUpstream,
		extraChannels:     extraChannels,
		tunnelled:         true,
	})
}

// AddEntry names one more server the next [Router.Start] goes through, the
// first to be reached first. [stay] is what leaves from it instead of going on,
// as [wghop.ParseStay] reads it.
func (r *Router) AddEntry(configuration string, addresses string, mtu int32, stay string) (failure error) {
	defer crashes.Caught(&failure)
	r.mutex.Lock()
	defer r.mutex.Unlock()
	hop, err := hopOf(configuration, addresses, mtu)
	if err != nil {
		return err
	}
	hop.Stay, err = wghop.ParseStay(stay)
	if err != nil {
		return err
	}
	r.entries = append(r.entries, hop)
	return nil
}

// ClearEntries has the next [Router.Start] go straight to its server.
func (r *Router) ClearEntries() {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	r.entries = nil
}

func hopOf(configuration, addresses string, mtu int32) (wghop.Hop, error) {
	local, err := parseAddresses(addresses)
	if err != nil {
		return wghop.Hop{}, err
	}
	return wghop.Hop{Configuration: configuration, Addresses: local, MTU: int(mtu)}, nil
}

// SetEntryDoor names the loopback SOCKS5 port of an XRay entry this process
// runs, which the next [Router.Start] sends its datagrams through. An empty
// address clears it.
func (r *Router) SetEntryDoor(address string, user string, password string) (failure error) {
	defer crashes.Caught(&failure)
	r.mutex.Lock()
	defer r.mutex.Unlock()
	if address == "" {
		r.entryDoor = nil
		return nil
	}
	parsed, err := netip.ParseAddrPort(address)
	if err != nil {
		return fmt.Errorf("the entry door is not an address: %w", err)
	}
	r.entryDoor = &awg.EntryDoor{Address: parsed, User: user, Password: password}
	return nil
}

// StartDirect raises a session with no AmneziaWG behind the demultiplexer, so
// every flow leaves on a protected socket. A policy that points anything into
// the tunnel fails the start: that traffic must not leave openly.
func (r *Router) StartDirect(
	descriptor int32,
	mtu int32,
	policy string,
	resolverAddresses string,
	resolverUpstream string,
) (failure error) {
	defer crashes.Caught(&failure)
	return r.start(session{
		descriptor:        descriptor,
		mtu:               mtu,
		policy:            policy,
		resolverAddresses: resolverAddresses,
		resolverUpstream:  resolverUpstream,
	})
}

// session is what one start was given.
type session struct {
	descriptor        int32
	mtu               int32
	addresses         string
	configuration     string
	policy            string
	resolverAddresses string
	resolverUpstream  string
	extraChannels     int32

	tunnelled bool
}

// readPolicy reads the rules of a session and, for one with a tunnel, its
// addresses inside. A policy that points into a tunnel the session lacks is an error.
func readPolicy(policy, addresses string, tunnelled bool) (classify.Rules, []netip.Addr, error) {
	rules, err := classify.ParseRules(policy)
	if err != nil {
		return classify.Rules{}, nil, err
	}
	if !tunnelled {
		if rules.NeedsTunnel() {
			return classify.Rules{}, nil, errors.New(
				"the policy points traffic into a tunnel this session does not have",
			)
		}
		return rules, nil, nil
	}
	local, err := parseAddresses(addresses)
	return rules, local, err
}

// classifyBy sets what the session decides by: [rules], read from [policy], which a
// later [Router.SetPolicy] is compared with. Only a session with no tunnel learns
// bypass names, as with a tunnel a silent name is more likely a failing tunnel.
func (r *Router) classifyBy(policy string, rules classify.Rules, served classify.Local, tunnelled bool) {
	var auto *classify.AutoList
	if !tunnelled && rules.Auto != nil {
		auto = classify.NewAutoList(rules.Auto.Names, rules.ClimbMarks, len(rules.Climb))
	}
	r.classifier = classify.NewClassifier(rules, served, auto, r.log)
	if tunnelled {
		r.classifier.MoveStalled()
	}
	r.readClassifier.Store(r.classifier)
	r.policy = policy
	r.tunnelled = tunnelled
}

func (r *Router) start(options session) error {
	descriptor, mtu := options.descriptor, options.mtu

	r.mutex.Lock()
	defer r.mutex.Unlock()

	if r.running {
		enginecommon.CloseDescriptor(descriptor)
		return errAlreadyRunning
	}
	rules, local, err := readPolicy(options.policy, options.addresses, options.tunnelled)
	if err != nil {
		enginecommon.CloseDescriptor(descriptor)
		return err
	}
	owned, err := readAddresses(options.resolverAddresses)
	if err != nil {
		enginecommon.CloseDescriptor(descriptor)
		return fmt.Errorf("the resolver address list is not readable: %w", err)
	}
	// An unknown transport word must not fall back to plain UDP.
	transport, err := resolve.ParseTransport(rules.DNSTransport)
	if err != nil {
		enginecommon.CloseDescriptor(descriptor)
		return err
	}
	upstream, err := readUpstream(options.resolverUpstream, transport)
	if err != nil {
		enginecommon.CloseDescriptor(descriptor)
		return err
	}
	if mtu <= 0 {
		enginecommon.CloseDescriptor(descriptor)
		return fmt.Errorf("the tunnel was given no MTU")
	}

	device, err := openDescriptor(int(descriptor))
	if err != nil {
		enginecommon.CloseDescriptor(descriptor)
		return fmt.Errorf("take over the tunnel descriptor: %w", err)
	}

	// The classifier gets the address set, not the resolver, so the two do not
	// depend on each other.
	var served classify.Local
	if len(owned) > 0 {
		served = resolve.Addresses(owned)
	}
	r.classifyBy(options.policy, rules, served, options.tunnelled)
	r.descriptor = device
	r.configuration = options.configuration
	r.mtu = int(mtu)
	r.local = local

	protector := protectorAdapter{r.protector}
	r.dialer = direct.NewDialer(protector)
	r.reach = router.NewReach(local, bypassProbe(r.dialer.Reaches))
	r.reach.Measure()
	if options.tunnelled {
		r.inner = router.NewDevice(interfaceName, int(mtu))
		r.netstack, err = awg.NewNetstack(local, int(mtu), r, r.inner)
		if err != nil {
			r.tearDown()
			return err
		}
	}
	// A typed nil pointer in the interface would pass the stack's has-resolver check.
	var answering direct.Resolver
	if len(owned) > 0 {
		var intoTunnel resolve.Dial
		pastTunnel := r.dialUpstreamPastTunnel
		// A session without a tunnel asks the resolvers chosen for it, whichever way its names go.
		var place func(string) resolve.Place
		var onlyIPv4 func(string) bool
		if options.tunnelled {
			intoTunnel = r.dialUpstreamInTunnel
			place = placeOf(r.classifier)
			if !carriesIPv6(local) {
				onlyIPv4 = r.classifier.KeptFromIPv6
			}
			if rules.TunnelOnlyDNS {
				pastTunnel = nil
			}
		}
		r.resolver, err = resolve.New(resolve.Config{
			Addresses: owned,
			Upstream:  upstream,
			Tunnel:    intoTunnel,
			Bypass:    pastTunnel,
			Local:     r.classifier.InLocalNetwork,
			Transport: transport,
			InTheOpen: dnswire.NewInTheOpen(rules.PlainDNSNames),
			Place:     place,
			Network:   r.network.Load,
			OnlyIPv4:  onlyIPv4,
			Records:   rules.DNSRecords,
			Refused:   r.classifier.Refuses,
			Observe:   r.classifier.ObserveQuestion,
			Exposed:   r.classifier.Exposed,
			Log:       r.log,
		})
		if err != nil {
			r.tearDown()
			return err
		}
		answering = r.resolver
	}

	// Same typed-nil trap: a nil *Netstack would read as a tunnel to dial inside.
	var tunneller direct.Tunneller
	var slow router.Sink
	if r.netstack != nil {
		tunneller, slow = r.netstack, r.netstack
	}

	// The relay bridges only flows whose address goes past the tunnel.
	var telegramRelay direct.Telegram
	var asking exchanger
	if r.resolver != nil {
		asking = r.resolver
	}
	if r.telegram = r.raiseTelegram(rules, asking); r.telegram != nil {
		telegramRelay = r.telegram
	}

	// Shared: the stack learns of a refused flow only through the table.
	table := router.NewConntrack(conntrackLimit, conntrackIdle, conntrackMemory)
	r.stack, err = direct.New(direct.Config{
		MTU:       int(mtu),
		Outbound:  toDescriptor(device),
		Headroom:  router.Offset,
		Decider:   r.classifier,
		Dialer:    r.dialer,
		Tunneller: tunneller,
		Delivery:  r.reach,
		Strategy:  rules.Strategy,
		Resolver:  answering,
		Telegram:  telegramRelay,
		Refused: func(source, target netip.AddrPort) bool {
			direction, known := table.Lookup(router.Flow{Protocol: router.ProtocolTCP, Source: source, Target: target})
			return known && direction == router.DirectionBlock
		},
		Confined: func(source, target netip.AddrPort) bool {
			return table.Confined(router.Flow{Protocol: router.ProtocolTCP, Source: source, Target: target})
		},
		Log: r.log,
	})
	if err != nil {
		r.tearDown()
		return err
	}

	// Nil for a session with neither a strict split nor blocked apps.
	var gate router.Gate
	if owner := r.owner; owner != nil {
		admits := func(protocol uint8, source, target netip.AddrPort, local bool) router.Admission {
			return admissionOf(owner.Admit(
				networkName(protocol),
				source.Addr().String(), int(source.Port()),
				target.Addr().String(), int(target.Port()),
				local,
			))
		}
		if owner.Strict() {
			gate = router.NewOwnerGate(admits)
		} else {
			gate = router.NewAppBlockGate(admits)
		}
	}

	// The device must know the demultiplexer before the first packet is decrypted.
	demux := router.NewDemux(
		device,
		r.inner,
		r.stack,
		slow,
		table,
		r.classifier,
		r.reach,
		gate,
		r.log,
	)
	r.demux = demux
	r.slowDemux.Store(demux)
	if options.tunnelled {
		r.inner.SetDeliver(r.deliverPastOurOwn(demux.Deliver))

		r.tunnel, err = awg.Start(awg.Options{
			Device:        r.inner,
			Configuration: options.configuration,
			Protector:     protector,
			Binder:        binderAdapter{r.binder},
			ExtraChannels: int(options.extraChannels),
			MeteredSpent:  r.meteredSpent(),
			Entries:       r.entries,
			EntryDoor:     r.entryDoor,
			Log:           r.log,
		})
		if err != nil {
			r.tearDown()
			return err
		}
		r.readTunnel.Store(r.tunnel)
	}

	r.sweeper = make(chan struct{})
	go demux.Run()
	go r.sweep(r.sweeper)

	r.running = true
	if options.tunnelled {
		r.log("the router is up on " + Version)
	} else {
		r.log("the router is up on " + Version + " with no tunnel behind it")
	}
	// Names nothing: tells a session with the bypass on from one with it off.
	r.log(fmt.Sprintf(
		"flows nobody named go %s, with a bypass strategy: %t, over %d country ranges",
		rules.Default, !rules.Strategy.Empty(), rules.GeoCount(),
	))
	if r.resolver != nil {
		r.log(fmt.Sprintf(
			"names are answered here for %s, forwarded to %d resolvers",
			familiesOf(owned), len(upstream),
		))
	}
	return nil
}

func (r *Router) Stop() {
	// Before the lock, so the caller does not wait out the whole search.
	r.StopMeasuring()

	r.mutex.Lock()
	defer r.mutex.Unlock()

	if !r.running {
		return
	}
	r.running = false
	r.tearDown()
}

// StopMeasuring ends a running measurement, which then answers with the error
// of a cut-short search. It does nothing when none is running.
func (r *Router) StopMeasuring() {
	if cancel := r.measuring.Load(); cancel != nil {
		(*cancel)()
	}
}

// Wake is called when the device comes out of sleep. The engine's clock stops
// with the processor, so a woken session may be one the server already dropped,
// and without this it is found out only after the engine's own silence timer.
func (r *Router) Wake() (failure error) {
	defer crashes.Caught(&failure)
	r.mutex.Lock()
	tunnel := r.tunnel
	running := r.running
	r.mutex.Unlock()

	if !running || tunnel == nil {
		return nil
	}
	return tunnel.Wake()
}

// RaiseAgain opens the session again on a new socket and keeps the interface.
// For a caller that already knows the tunnel carries nothing, where a keepalive
// would go out on keys the far end has forgotten.
func (r *Router) RaiseAgain() (failure error) {
	defer crashes.Caught(&failure)
	r.mutex.Lock()
	tunnel := r.tunnel
	running := r.running
	r.mutex.Unlock()

	if !running || tunnel == nil {
		return nil
	}
	return tunnel.Restart()
}

// RefreshReach re-measures what a protected socket can reach once a new network
// has validated, and clears the per-link failure state of the resolver, proxy
// port, learned bypass and Telegram relay.
func (r *Router) RefreshReach() {
	r.mutex.Lock()
	reach := r.reach
	resolver := r.resolver
	route := r.proxyRoute
	classifier := r.classifier
	relay := r.telegram
	r.mutex.Unlock()

	if reach != nil {
		reach.Measure()
	}
	if resolver != nil {
		resolver.NetworkChanged()
	}
	if route != nil {
		route.networkChanged()
	}
	if classifier != nil {
		classifier.NetworkChanged()
	}
	if relay != nil {
		relay.NetworkChanged()
	}
}

// tearDown releases whatever has been built so far. A failed start calls it too,
// so every step is guarded.
func (r *Router) tearDown() {
	r.stopCover()
	r.coverSpent.Reset()
	r.stopPostQuantum()
	// Read before anything closes: both counters live on objects released below.
	if r.demux != nil || r.stack != nil {
		var packets, flows int64
		if r.demux != nil {
			packets = r.demux.Blocked()
		}
		if r.stack != nil {
			flows = r.stack.Handler().Blocked()
		}
		if packets > 0 || flows > 0 {
			r.log(fmt.Sprintf(
				"rules refused %d packets and %d terminated flows",
				packets, flows,
			))
		}
	}
	if r.sweeper != nil {
		close(r.sweeper)
		r.sweeper = nil
	}
	// The port first: nothing new may arrive for a stack that is going away.
	r.readPort.Store(nil)
	r.readTunnel.Store(nil)
	r.readClassifier.Store(nil)
	if r.proxy != nil {
		r.proxy.Close()
		r.proxy = nil
	}
	r.proxyRoute = nil
	// Close the descriptor and wait for the read loop, which writes into all below.
	if r.descriptor != nil {
		_ = r.descriptor.Close()
		r.descriptor = nil
	}
	if r.demux != nil {
		r.slowDemux.Store(nil)
		r.demux.Close()
		r.demux.Wait(shutdownLimit)
		r.demux = nil
	}
	if r.tunnel != nil {
		r.tunnel.Close()
		r.tunnel = nil
	}
	if r.inner != nil {
		r.inner.Close()
		r.inner = nil
	}
	if r.stack != nil {
		r.stack.Close()
		r.stack = nil
	}
	if r.resolver != nil {
		r.log(fmt.Sprintf(
			"the resolver answered %d queries, refused %d canaries, "+
				"sent %d past the tunnel, failed %d, took a blocked ECH out of %d "+
				"and had %d answered by a spare",
			r.resolver.Queries(), r.resolver.Refused(),
			r.resolver.Bypassed(), r.resolver.Failed(), r.resolver.Unwrapped(),
			r.resolver.Spare(),
		))
		r.resolver.Close()
	}
	if r.netstack != nil {
		r.log(r.netstack.Report())
		r.netstack.Close()
		r.netstack = nil
	}
	r.classifier = nil
	r.policy = ""
	r.resolver = nil
	r.telegram = nil
	r.reach = nil
	r.dialer = nil
}

// bypassProbe asks the device whether a protected socket can still leave over
// IPv4. IPv6 is reported unreachable without asking: it is routed in only to be
// carried or dropped, and a connected udp6 socket succeeds on a dead route.
func bypassProbe(reaches func(network string) bool) router.Probe {
	return func() (bool, bool) {
		return reaches("udp4"), false
	}
}

// Sample is one reading of everything the screen shows about a session, taken
// in a single pass: it is asked for once a second.
type Sample struct {
	// The tunnel pair went to the peer, the direct pair left on a protected socket,
	// so they must not be added. Cover is subtracted from the tunnel pair.
	TunnelReceivedBytes int64
	TunnelSentBytes     int64
	DirectReceivedBytes int64
	DirectSentBytes     int64

	// The plaintext handed to the engine, cover included. Unlike
	// [TunnelSentBytes] it grows while the engine sends nothing.
	TunnelOfferedBytes int64

	// The longest a live far end stays silent after data arrives, in seconds.
	AnswerWithinSeconds int32

	// `last_handshake_time_sec` of the UAPI, in wall-clock seconds.
	LastHandshakeSeconds int64

	// Where the names of this session come from, and what reading them cost.
	// NameSource "ignored" means our resolver is up, the system is not asking
	// it, and every connection is read instead.
	NameSource   string
	SlowFlows    int64
	UnnamedFlows int64

	// Flows that took the default direction for lack of room to name them.
	CrowdedFlows int64

	// Conversations that arrived through the tunnel and that nothing on this
	// device had opened, as with forwarded ports.
	UnsolicitedFlows int64

	// How the flows past the tunnel that came to nothing failed, as
	// [direct.Failures].
	UnopenedFlows int64
	ResetFlows    int64
	SilentFlows   int64
	FrozenFlows   int64
	InjectedFlows int64

	// The current entrance, moves made, moves taken back after going quiet, and
	// entrances struck off for going quiet twice.
	HopPort     int32
	Hops        int64
	HopReverts  int64
	HopRejected int64

	// What cover has sent, and whether anything answers it: zero for unknown,
	// one for a target that answered, two for none did.
	CoverBytes     int64
	CoverAnswering int32

	// Where the post-quantum exchange of this session stands, as [pqpsk.State].
	PostQuantum int32

	// The names this session learned it cannot reach without the bypass, one
	// per line. A list and not a count, so the screen can show and clear it.
	AutoBypassNames string

	// The sites this session moved into the tunnel, one name per line.
	StalledNames string

	// The datagrams that left and arrived on each link: their sum is the session
	// traffic plus every duplicate, the number a metered plan charges.
	PrimaryChannelSentBytes     int64
	PrimaryChannelReceivedBytes int64
	SecondChannelSentBytes      int64
	SecondChannelReceivedBytes  int64

	// Sends the second link refused, and when it last brought anything back
	// in Unix milliseconds.
	SecondChannelFailures               int64
	SecondChannelLastReceivedUnixMillis int64

	// The family, 4 or 6, the second link's network has no route to the
	// server over, and 0 while its sends go out.
	SecondChannelNoPathTo int32

	// How many links carry the session, and the device's name of the second,
	// 0 for none. Read together with the rest of the second position.
	Channels      int32
	SecondChannel int64

	// Bytes of the second position moved while its network was said to be
	// metered, which is what the metered budget is spent from.
	SecondChannelMeteredBytes int64

	// Links raised again after refusing read after read, and positions holding
	// one given up on, both positions together.
	ChannelRebuilds int64
	BrokenChannels  int32

	// Names answered, sent past the tunnel, left unanswered, and answered by a
	// resolver other than the first configured.
	ResolverQueries  int64
	ResolverBypassed int64
	ResolverFailed   int64
	ResolverSpare    int64

	// Names every resolver asked answered SERVFAIL or REFUSED, apart from ResolverFailed.
	ResolverServerFailures int64
	ResolverRefusals       int64

	// Handshakes the bypass wrote under a strategy, those that got less than
	// asked, and why the last did, as [dpi.Shortfall].
	DpiTreated   int64
	DpiShort     int64
	DpiLastShort string

	// A JSON list of [dpi.StageReport], each named by its engine, empty while
	// there are none.
	DpiStages string
}

// Sample reads the session once. A router that is not running answers with
// zeroes and no name source.
func (r *Router) Sample() *Sample {
	r.mutex.Lock()
	tunnel, stack, demux := r.tunnel, r.stack, r.demux
	classifier, resolver, route := r.classifier, r.resolver, r.proxyRoute
	r.mutex.Unlock()

	sample := &Sample{
		NameSource:     sourceNone,
		CoverAnswering: int32(wgextras.CoverReachUnknown),
		PostQuantum:    r.postQuantum.Load(),
	}

	var running *wgextras.CoverGenerator
	if cover := r.cover.Load(); cover != nil {
		running = cover.CoverGenerator
		sample.CoverAnswering = int32(cover.Answering())
	}
	coverSent, coverReceived := r.coverSpent.Spent(running)
	sample.CoverBytes = int64(coverSent + coverReceived)
	if tunnel != nil {
		received, sent, handshake := tunnel.Statistics()
		sample.TunnelReceivedBytes = withoutCover(received, coverReceived)
		sample.TunnelSentBytes = withoutCover(sent, coverSent)
		sample.TunnelOfferedBytes = tunnel.Offered()
		sample.AnswerWithinSeconds = int32(tunnel.AnswerWithin() / time.Second)
		sample.LastHandshakeSeconds = handshake

		hop := tunnel.HopState()
		sample.HopPort = int32(hop.Port)
		sample.Hops = int64(hop.Hops)
		sample.HopReverts = int64(hop.Reverts)
		sample.HopRejected = int64(hop.Rejected)

		channels := tunnel.ChannelState()
		sample.PrimaryChannelSentBytes = int64(channels.Primary.Sent)
		sample.PrimaryChannelReceivedBytes = int64(channels.Primary.Received)
		sample.SecondChannelSentBytes = int64(channels.SecondChannel.Sent)
		sample.SecondChannelReceivedBytes = int64(channels.SecondChannel.Received)
		sample.SecondChannelFailures = int64(channels.SecondChannel.Failures)
		sample.SecondChannelLastReceivedUnixMillis = channels.SecondChannel.LastReceived
		sample.SecondChannelMeteredBytes = int64(channels.SecondChannel.Metered)
		sample.SecondChannelNoPathTo = int32(channels.SecondChannel.NoPathTo)
		sample.Channels = int32(channels.Channels)
		sample.SecondChannel = channels.Second
		for _, position := range []awg.Delivery{channels.Primary, channels.SecondChannel} {
			sample.ChannelRebuilds += int64(position.Rebuilds)
			if position.Broken {
				sample.BrokenChannels++
			}
		}
	}
	var stages [][]dpi.StageReport
	if stack != nil {
		handler := stack.Handler()
		sample.DirectReceivedBytes = handler.Received()
		sample.DirectSentBytes = handler.Sent()
		sample.CrowdedFlows += handler.Crowded()
		failures := handler.Failures()
		sample.UnopenedFlows = failures.Unopened
		sample.ResetFlows = failures.Reset
		sample.SilentFlows = failures.Silent
		sample.FrozenFlows = failures.Frozen
		sample.InjectedFlows = failures.Injected
		sample.withTreated(handler.Treated())
		stages = append(stages, handler.Stages())
	}
	if route != nil {
		sample.withTreated(route.stages.Total())
		stages = append(stages, route.stages.Report())
	}
	sample.DpiStages = stagesOnTheWire(dpi.MergeStageReports(stages...))
	if classifier != nil {
		// Once per session: past the bound a name is not learned and nothing else says so.
		if classifier.AutoFull() && !r.saidAutoFull.Swap(true) {
			r.log("the automatic bypass list is full; no further name is learned")
		}
		sample.AutoBypassNames = classifier.AutoNames()
		sample.StalledNames = classifier.StalledNames()
		sample.SlowFlows = classifier.Sniffed()
		sample.UnnamedFlows = classifier.Unnamed()
		sample.CrowdedFlows += classifier.Crowded()
		if !classifier.Silent() {
			sample.NameSource = nameSourceOf(
				resolver != nil,
				since(classifier.ResolvedElsewhereAt()),
				classifier.Names(),
			)
		}
	}
	if demux != nil {
		sample.CrowdedFlows += demux.GivenUp()
		sample.UnsolicitedFlows = demux.Unsolicited()
	}
	if resolver != nil {
		sample.ResolverQueries = resolver.Queries()
		sample.ResolverBypassed = resolver.Bypassed()
		sample.ResolverFailed = resolver.Failed()
		sample.ResolverSpare = resolver.Spare()
		sample.ResolverServerFailures = resolver.ServerFailures()
		sample.ResolverRefusals = resolver.Refusals()
	}
	return sample
}

func (s *Sample) withTreated(tally dpi.Tally) {
	s.DpiTreated += tally.Treated
	s.DpiShort += tally.Short
	if tally.LastShort != dpi.ShortNone {
		s.DpiLastShort = string(tally.LastShort)
	}
}

// stageOnTheWire is a [dpi.StageReport] as the client reads it, with the engine
// that counted it: a snapshot reads the stages of several.
type stageOnTheWire struct {
	Engine string `json:"engine"`
	dpi.StageReport
}

const stagesEngine = "router"

func stagesOnTheWire(report []dpi.StageReport) string {
	if len(report) == 0 {
		return ""
	}
	wire := make([]stageOnTheWire, len(report))
	for index, stage := range report {
		wire[index] = stageOnTheWire{Engine: stagesEngine, StageReport: stage}
	}
	encoded, err := json.Marshal(wire)
	if err != nil {
		return ""
	}
	return string(encoded)
}

// withoutCover never goes below zero: the two counters are read a moment apart.
func withoutCover(counted int64, cover uint64) int64 {
	if counted <= int64(cover) {
		return 0
	}
	return counted - int64(cover)
}

// ForgetAutoBypass empties the names this session learned to write with the
// bypass, taking effect while the session runs.
func (r *Router) ForgetAutoBypass() {
	r.mutex.Lock()
	classifier := r.classifier
	r.mutex.Unlock()

	if classifier != nil {
		classifier.ForgetAuto()
	}
}

// ForgetAutoBypassName is [Router.ForgetAutoBypass] for one name.
func (r *Router) ForgetAutoBypassName(name string) {
	r.mutex.Lock()
	classifier := r.classifier
	r.mutex.Unlock()

	if classifier != nil {
		classifier.ForgetAutoName(name)
	}
}

// AdoptAutoBypass writes the learned names in [document], the policy's
// `auto.names` JSON array, with the rungs they reached on the current network.
// The client keeps those per network.
func (r *Router) AdoptAutoBypass(document string) (failure error) {
	defer crashes.Caught(&failure)
	var seed []classify.AutoName
	if err := json.Unmarshal([]byte(document), &seed); err != nil {
		return err
	}
	r.mutex.Lock()
	classifier := r.classifier
	r.mutex.Unlock()

	if classifier != nil {
		classifier.AdoptAuto(seed)
	}
	return nil
}

// LastHandshakeSeconds is `last_handshake_time_sec` of the UAPI, in wall-clock
// seconds.
func (r *Router) LastHandshakeSeconds() int64 {
	_, _, handshake := r.statistics()
	return handshake
}

// SetPortHopping states the band of published ports the entrance may move
// inside, the spacing of the moves and how long a move has to prove itself, in
// seconds. An empty band stops hopping. Applied to the running session.
func (r *Router) SetPortHopping(from, to, minPeriod, maxPeriod, settleFor int32) {
	r.mutex.Lock()
	tunnel := r.tunnel
	r.mutex.Unlock()
	if tunnel == nil {
		return
	}
	tunnel.SetHopPlan(wgextras.HopPlanOf(
		int(from), int(to), int(minPeriod), int(maxPeriod), int(settleFor),
	))
}

// UseChannel states which second link this session sends on, [awg.SystemChannel]
// for none. [metered] is repeated with the same channel whenever it changes.
// [meteredCeiling] bounds the metered bytes as [Sample] counts them, -1 for none.
func (r *Router) UseChannel(channel int64, metered bool, meteredCeiling int64) (failure error) {
	defer crashes.Caught(&failure)
	r.mutex.Lock()
	tunnel := r.tunnel
	r.mutex.Unlock()
	if tunnel == nil {
		return errors.New("the router is not running")
	}
	return tunnel.UseChannel(channel, metered, meteredCeiling)
}

// meteredSpent is read under the mutex Start holds.
func (r *Router) meteredSpent() func() {
	budget := r.budget
	if budget == nil {
		return nil
	}
	return budget.Spent
}

// Channels is how many links are carrying the session, without the mutex.
func (r *Router) Channels() int32 {
	tunnel := r.readTunnel.Load()
	if tunnel == nil {
		return 0
	}
	return int32(tunnel.ChannelState().Channels)
}

// SetTrafficCover states what this session sends when idle. [mode] is "quiet",
// "steady" or anything else for none. It returns at once: see
// [Sample.CoverAnswering].
func (r *Router) SetTrafficCover(
	mode string,
	minSize, maxSize, minPeriod, maxPeriod, quietFor int32,
	targets string,
) {
	r.mutex.Lock()
	inner, tunnel, local, given, running := r.inner, r.tunnel, r.local, r.mtu, r.running
	r.mutex.Unlock()

	plan := wgextras.CoverPlanOf(
		mode, int(minSize), int(maxSize), int(minPeriod), int(maxPeriod), int(quietFor),
	)
	// A cover packet larger than the interface would be lost silently.
	plan = plan.Capped(given)

	current := r.cover.Load()
	if !plan.Valid() {
		if current != nil {
			r.stopCover()
		}
		return
	}
	candidates := coverTargets(targets, r.log)
	if current != nil {
		if slices.Equal(current.targets, candidates) {
			current.SetPlan(plan)
			return
		}
		// A search that settled on the old list never looks at the new one.
		r.stopCover()
	}
	if !running || inner == nil || len(candidates) == 0 {
		return
	}
	source, addressed := addressOf(local, candidates[0].Is6())
	if !addressed {
		// The first candidate's family has no tunnel address: try the others.
		for _, candidate := range candidates {
			if source, addressed = addressOf(local, candidate.Is6()); addressed {
				break
			}
		}
	}
	if !addressed {
		r.log("cover has no address of its own to send from")
		return
	}

	// No mutex: [Router.stopCover] waits for the caller's goroutine while holding it.
	carried := &r.carried
	crossed := func() uint64 { return inner.Sent() + carried.Load() }

	cover := newCoverRunner(plan, source, candidates, inner.Send, crossed, r.log)
	if tunnel != nil {
		cover.handshaken = func() bool {
			_, _, handshake := tunnel.Statistics()
			return handshake > 0
		}
	}
	if !r.cover.CompareAndSwap(nil, cover) {
		if current := r.cover.Load(); current != nil {
			current.SetPlan(plan)
		}
		return
	}
	cover.start()
	// A stop that ran since running was read found no generator to take down.
	r.mutex.Lock()
	running = r.running
	r.mutex.Unlock()
	if !running {
		r.stopCover()
	}
}

// stopCover takes the generator down and waits briefly for it. What it spent
// stays taken out of the tunnel's counters.
func (r *Router) stopCover() {
	if cover := r.cover.Swap(nil); cover != nil {
		r.coverSpent.Retire(cover.CoverGenerator, shutdownLimit)
	}
}

// MeasureMtuAmong answers the largest packet this tunnel delivers, which can be
// less than the interface size. [targets] are comma-separated tunnel addresses
// asked at once. [mtu.ErrNoSize] means none answered at the smallest size.
func (r *Router) MeasureMtuAmong(targets string) (_ int32, failure error) {
	defer crashes.Caught(&failure)
	r.mutex.Lock()
	inner, tunnel, given, local, running := r.inner, r.tunnel, r.mtu, r.local, r.running
	r.mutex.Unlock()

	if !running || inner == nil || tunnel == nil {
		return 0, errors.New("the router is not running")
	}
	var addresses []netip.Addr
	for _, target := range strings.Split(targets, ",") {
		address, err := netip.ParseAddr(strings.TrimSpace(target))
		if err != nil {
			return 0, fmt.Errorf("a probe target is not readable: %w", err)
		}
		addresses = append(addresses, address.Unmap())
	}
	sources := func(target netip.Addr) (netip.Addr, bool) { return addressOf(local, target.Is6()) }
	defer tunnel.SendWhole()()

	probe := &echoProbe{send: inner.Send, wait: probeTimeout}
	r.probe.Store(probe)
	defer r.probe.Store(nil)

	measurement, cancel := context.WithCancel(context.Background())
	r.measuring.Store(&cancel)
	defer func() {
		r.measuring.CompareAndSwap(&cancel, nil)
		cancel()
	}()

	floor := floorFor(local)
	asked := time.Now()
	answering, answered, err := probe.pick(measurement, sources, addresses, floor)
	if err != nil {
		return 0, err
	}
	if !answered {
		return 0, mtu.ErrNoSize
	}
	probe.target = answering
	probe.source, _ = sources(answering)
	probe.wait = patienceFor(time.Since(asked))

	measured, err := mtu.Search{
		Low:      floor,
		High:     given,
		Step:     probeStep,
		Attempts: probeAttempts,
		Probe:    probe.probe,
	}.Run(measurement)
	if err != nil {
		return 0, err
	}

	r.log(fmt.Sprintf("the path carries %d of the %d bytes the interface was given", measured, given))
	return int32(measured), nil
}

// patienceFor is how long a size is given to come back, by how long the smallest took.
// Bulk traffic stands still while the search goes through the sizes that do not fit.
func patienceFor(roundTrip time.Duration) time.Duration {
	return min(max(4*roundTrip, probePatience), probeTimeout)
}

// familiesOf names the address families a list covers.
func familiesOf(addresses []netip.Addr) string {
	var four, six bool
	for _, address := range addresses {
		if address.Is6() {
			six = true
		} else {
			four = true
		}
	}
	switch {
	case four && six:
		return "IPv4 and IPv6"
	case six:
		return "IPv6"
	default:
		return "IPv4"
	}
}

// floorFor is the smallest interface worth raising.
func floorFor(local []netip.Addr) int {
	for _, address := range local {
		if address.Is6() {
			return minimumMtuV6
		}
	}
	return minimumMtuV4
}

// deliverPastOurOwn takes the replies to a measurement and to cover off the
// delivery path and counts what is left, which is the traffic quiet cover reads.
// Outside a measurement and without cover it costs two atomic loads per packet.
func (r *Router) deliverPastOurOwn(
	next func(buffer []byte, offset int) error,
) func(buffer []byte, offset int) error {
	return func(buffer []byte, offset int) error {
		packet := buffer[offset:]
		if probe := r.probe.Load(); probe != nil && probe.consume(packet) {
			return nil
		}
		if cover := r.cover.Load(); cover != nil && cover.consume(packet) {
			return nil
		}
		r.carried.Add(uint64(len(packet)))
		return next(buffer, offset)
	}
}

// addressOf is the tunnel's own address of one family, which a probe must come
// from.
func addressOf(local []netip.Addr, wantsIPv6 bool) (netip.Addr, bool) {
	for _, address := range local {
		if address.Is6() == wantsIPv6 {
			return address, true
		}
	}
	return netip.Addr{}, false
}

// never is how long ago something that has not happened yet happened.
const never = time.Duration(math.MaxInt64)

// since turns a moment into an age, and a moment that never came into [never].
func since(stamp int64) time.Duration {
	if stamp == 0 {
		return never
	}
	return time.Since(time.Unix(0, stamp))
}

// The words [Sample.NameSource] carries. They cross the channel as they are.
const (
	sourceNone     = "none"
	sourceResolver = "resolver"
	sourceIgnored  = "ignored"
	sourceObserved = "observed"
	sourceSniffed  = "sniffed"
)

// How recently the device must have used an encrypted resolver of its own for
// that to still count. The system reconnects to one every few seconds in use.
const elsewhereWindow = 2 * time.Minute

// nameSourceOf categorises the name source. [sinceElsewhere] is how long ago the
// device last connected to another encrypted resolver: a strict "Private DNS"
// still asks us for its resolver's name, so query counts cannot tell.
func nameSourceOf(resolving bool, sinceElsewhere time.Duration, names int) string {
	if resolving {
		if sinceElsewhere < elsewhereWindow {
			return sourceIgnored
		}
		return sourceResolver
	}
	if names > 0 {
		return sourceObserved
	}
	return sourceSniffed
}

func (r *Router) statistics() (int64, int64, int64) {
	r.mutex.Lock()
	tunnel := r.tunnel
	r.mutex.Unlock()

	if tunnel == nil {
		return 0, 0, 0
	}
	return tunnel.Statistics()
}

// RegisterSlow and ForgetSlow let the netstack tell the demultiplexer which
// flows it opened inside the tunnel. Everything else goes straight to the
// descriptor.
func (r *Router) RegisterSlow(flow router.Flow) {
	if demux := r.slowDemux.Load(); demux != nil {
		demux.RegisterSlow(flow)
	}
}

func (r *Router) ForgetSlow(flow router.Flow) {
	if demux := r.slowDemux.Load(); demux != nil {
		demux.ForgetSlow(flow)
	}
}

// toDescriptor is how the terminating stack answers the application. A write
// error is dropped: the descriptor closing surfaces as the read loop ending.
// One batch serves every call because the stack drains on a single goroutine.
func toDescriptor(device tunDevice) direct.Outbound {
	batch := make([][]byte, 1)
	return func(carried []byte, offset int) {
		batch[0] = carried
		_, _ = device.Write(batch, offset)
	}
}

func (r *Router) sweep(done chan struct{}) {
	ticker := time.NewTicker(sweepInterval)
	defer ticker.Stop()

	for {
		select {
		case <-done:
			return
		case <-ticker.C:
			r.mutex.Lock()
			demux, classifier := r.demux, r.classifier
			r.mutex.Unlock()

			if demux != nil {
				demux.Expire()
			}
			if classifier != nil {
				classifier.Expire()
			}
		}
	}
}

func (r *Router) log(message string) {
	if r.logger == nil {
		return
	}
	r.logger.Log(logging.Redact(message))
}

// parseAddresses reads the addresses of the tunnel interface, with or without a
// prefix length.
func parseAddresses(list string) ([]netip.Addr, error) {
	addresses, err := readAddresses(list)
	if err != nil {
		return nil, fmt.Errorf("the tunnel address list is not readable: %w", err)
	}
	if len(addresses) == 0 {
		return nil, errors.New("the tunnel was given no address")
	}
	return addresses, nil
}

// readAddresses reads a comma-separated list, with or without prefix lengths.
// An empty list is not an error: the callers differ on whether it is allowed.
func readAddresses(list string) ([]netip.Addr, error) {
	var addresses []netip.Addr
	for entry := range strings.SplitSeq(list, ",") {
		entry = strings.TrimSpace(entry)
		if entry == "" {
			continue
		}
		if prefix, err := netip.ParsePrefix(entry); err == nil {
			addresses = append(addresses, prefix.Addr().Unmap())
			continue
		}
		address, err := netip.ParseAddr(entry)
		if err != nil {
			return nil, err
		}
		addresses = append(addresses, address.Unmap())
	}
	return addresses, nil
}

// readUpstream reads the resolvers a query is forwarded to. The transport's
// default port is assumed where none was written.
func readUpstream(list string, transport resolve.Transport) ([]netip.AddrPort, error) {
	var upstream []netip.AddrPort
	for entry := range strings.SplitSeq(list, ",") {
		entry = strings.TrimSpace(entry)
		if entry == "" {
			continue
		}
		if pair, err := netip.ParseAddrPort(entry); err == nil {
			upstream = append(upstream, pair)
			continue
		}
		address, err := netip.ParseAddr(entry)
		if err != nil {
			return nil, fmt.Errorf("the upstream resolver list is not readable: %w", err)
		}
		upstream = append(upstream, netip.AddrPortFrom(address.Unmap(), transport.DefaultPort()))
	}
	return upstream, nil
}

// dialUpstreamInTunnel and dialUpstreamPastTunnel are the two ways a query
// reaches a resolver. Past the tunnel puts a name in front of the network, so
// the resolver counts it.
func (r *Router) dialUpstreamInTunnel(
	ctx context.Context,
	network string,
	destination netip.AddrPort,
) (net.Conn, error) {
	r.mutex.Lock()
	netstack := r.netstack
	r.mutex.Unlock()

	if netstack == nil {
		return nil, errors.New("the tunnel is not up")
	}
	if network == "tcp" {
		return netstack.DialTunnel(ctx, destination)
	}
	return netstack.DialDatagram(ctx, destination)
}

func (r *Router) dialUpstreamPastTunnel(
	ctx context.Context,
	network string,
	destination netip.AddrPort,
) (net.Conn, error) {
	r.mutex.Lock()
	dialer := r.dialer
	r.mutex.Unlock()

	if dialer == nil {
		return nil, errors.New("the router is not running")
	}
	return dialer.DialContext(ctx, network, destination.String())
}

// networkName is the word the Owner callback expects for a protocol number.
func networkName(protocol uint8) string {
	if protocol == router.ProtocolUDP {
		return "udp"
	}
	return "tcp"
}

// protectorAdapter bridges the descriptor width Kotlin speaks in to the one the
// socket packages use.
type protectorAdapter struct {
	protector Protector
}

func (a protectorAdapter) Protect(descriptor int) bool {
	if a.protector == nil {
		return true
	}
	return a.protector.Protect(int32(descriptor))
}

// binderAdapter is the same bridge for binding a socket to a network. Without a
// binder it reports failure, so the socket is not taken for bound.
type binderAdapter struct {
	binder Binder
}

func (a binderAdapter) BindToChannel(descriptor int, channel int64) bool {
	if a.binder == nil {
		return false
	}
	return a.binder.Bind(int32(descriptor), channel)
}
