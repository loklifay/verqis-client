// Package awg raises AmneziaWG on a device the demultiplexer feeds.
//
// This is the real amneziawg-go, configured with the UAPI string
// `WireguardConfig.toWgUserspaceString` produces, every obfuscation parameter included.
package awg

import (
	"errors"
	"fmt"
	"net/netip"
	"strconv"
	"strings"
	"sync/atomic"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"

	"verqis-awg-router/direct"
	"verqis-awg-router/logging"
	"verqis-awg-router/router"

	"verqis.local/netkit/wghop"
	"verqis.local/wgextras"
)

// ErrUnprotectedTunnel is a tunnel socket that could not be protected and would
// send the tunnel through itself.
var ErrUnprotectedTunnel = errors.New("the tunnel socket could not be kept out of itself")

// Intervals [Tunnel.setKeepalives] writes: off silences every peer while the
// socket is replaced, own restores the interval each was configured with.
const (
	keepaliveOff = "0"
	keepaliveOwn = ""
)

type Tunnel struct {
	device *device.Device
	inner  *router.Device

	// hops are the servers of a chain the client builds before this one, nil otherwise.
	hops *wghop.Stack

	// fork takes out of the session what leaves from one of [hops].
	fork *wghop.Fork

	// The entrance within the server's band and the loop that moves it, kept here as the app process can go while the tunnel stays.
	hopper  *wgextras.Hopper
	hopStop chan struct{}
	hopWake chan struct{}

	// The entrance the last reading found, as a session that is not hopping still stands on one.
	entrance atomic.Uint32

	// home takes the session back to the keys its server always knows.
	home atomic.Pointer[home]

	// What a restart needs: the links to raise again and the peers whose keepalive is silenced meanwhile.
	bind         *ChannelBind
	peers        []peer
	lifetime     time.Duration
	answerWithin time.Duration
	log          func(string)
}

// home is the UAPI lines of the installation keys, and who hears of the return.
type home struct {
	lines    string
	returned func(at time.Time)
}

// peer is one configured peer as waking the tunnel sees it: the key it answers
// under and the keepalive it was given, which may be a range and may be absent.
type peer struct {
	publicKey string
	keepalive string
}

type Options struct {
	// Device is what the demultiplexer feeds and reads back, built before this call.
	Device *router.Device

	// Configuration is the UAPI string of the session, byte for byte what
	// `WireguardConfig.toWgUserspaceString` wrote for it.
	Configuration string

	Protector direct.Protector

	// Binder ties a socket to one named network of the device. ExtraChannels is
	// how many links beyond the first the session may hold: the engine takes its receive positions at open.
	Binder        ChannelBinder
	ExtraChannels int

	// MeteredSpent is [ChannelOptions.MeteredSpent].
	MeteredSpent func()

	// Entries are the WireGuard-family servers the session runs inside, the first
	// to be reached first. The session's own sockets leave through the last.
	Entries []wghop.Hop

	// EntryDoor, when set, is XRay of this process before all of those: its SOCKS
	// port carries their datagrams in place of the protected sockets.
	EntryDoor *EntryDoor

	Log func(string)
}

// EntryDoor is where another engine of this process lets the session through.
type EntryDoor struct {
	Address  netip.AddrPort
	User     string
	Password string
}

func Start(options Options) (*Tunnel, error) {
	log := options.Log
	if log == nil {
		log = func(string) {}
	}

	inner := options.Device
	bind := NewChannelBind(ChannelOptions{
		Protector:    options.Protector,
		Binder:       options.Binder,
		Extra:        options.ExtraChannels,
		Log:          log,
		MeteredSpent: options.MeteredSpent,
	})
	logger := &device.Logger{
		// Verbose logging names peers and endpoints, which nothing here may write.
		Verbosef: func(string, ...any) {},
		Errorf: func(format string, arguments ...any) {
			log(logging.Redactf(format, arguments...))
		},
	}
	var sessionBind conn.Bind = bind
	var hops *wghop.Stack
	if door := options.EntryDoor; door != nil {
		sessionBind = wghop.NewSocksBind(door.Address, door.User, door.Password)
	}
	if len(options.Entries) > 0 {
		started, err := wghop.StartStack(options.Entries, sessionBind, logger)
		if err != nil {
			return nil, err
		}
		hops = started
		sessionBind = hops.Last().Bind()
	}
	fork := wghop.NewFork(inner)
	if hops != nil {
		fork.Follow(hops.Servers())
	}
	created := device.NewDevice(fork, sessionBind, logger)

	if err := created.IpcSet(options.Configuration); err != nil {
		created.Close()
		closeHops(hops)
		return nil, fmt.Errorf("configure the tunnel: %w", err)
	}
	// Sockets are protected inside the bind as they open, so none exists unprotected.
	if err := created.Up(); err != nil {
		created.Close()
		closeHops(hops)
		return nil, fmt.Errorf("bring the tunnel up: %w", err)
	}
	// The endpoint must not follow a packet that arrived over the wrong network.
	created.DisableSomeRoamingForBrokenMobileSemantics()

	peers, lifetime := sessionOf(options.Configuration)
	tunnel := &Tunnel{
		device:       created,
		hops:         hops,
		fork:         fork,
		inner:        inner,
		bind:         bind,
		peers:        peers,
		lifetime:     lifetime,
		answerWithin: answerWithinOf(options.Configuration),
		log:          log,
		hopper:       wgextras.NewHopper(),
		hopStop:      make(chan struct{}),
		hopWake:      make(chan struct{}, 1),
	}
	go tunnel.hop()
	return tunnel, nil
}

// SetHopPlan states what this session may do with its entrance while it runs.
// The zero plan stops it where it stands.
func (t *Tunnel) SetHopPlan(plan wgextras.HopPlan) {
	t.hopper.SetPlan(plan)
	select {
	case t.hopWake <- struct{}{}:
	default:
	}
}

// HopState is what the screen is told about the entrance. The port falls back
// to the last reading, as the hopper learns one only while it has something to decide.
func (t *Tunnel) HopState() wgextras.HopState {
	state := t.hopper.State()
	if state.Port == 0 {
		state.Port = int(t.entrance.Load())
	}
	return state
}

// UseChannel names the second link this session sends on, or [SystemChannel] for
// none. The link arrives in a receive position the engine already holds open.
func (t *Tunnel) UseChannel(id int64, metered bool, meteredCeiling int64) error {
	return t.bind.Attach(id, metered, meteredCeiling)
}

// SendWhole is [ChannelBind.SendWhole] of the sockets the session leaves through.
func (t *Tunnel) SendWhole() (restore func()) { return t.bind.SendWhole() }

// ChannelState is what the screen is told about the links: how many carry the
// session, which network the second is, and what each moved.
type ChannelState struct {
	Channels int
	Second   int64

	Primary       Delivery
	SecondChannel Delivery
}

func (t *Tunnel) ChannelState() ChannelState { return t.bind.State() }

// hop is the cadence. It sleeps as long as the hopper allows, so a phone with its
// screen off is not woken often, and a session with no band to move in sleeps until a plan wakes it.
func (t *Tunnel) hop() {
	for {
		if t.hopper.Idle() {
			select {
			case <-t.hopStop:
				return
			case <-t.hopWake:
			}
			continue
		}

		timer := time.NewTimer(t.hopper.NextWait(time.Now()))
		select {
		case <-t.hopStop:
			timer.Stop()
			return
		case <-t.hopWake:
			timer.Stop()
		case <-timer.C:
			t.moveEntrance()
		}
	}
}

// moveEntrance reads where the session stands, asks the hopper and writes back its answer.
// The address comes from the engine, the only form both binds parse back: each uses a numeric-only parser.
func (t *Tunnel) moveEntrance() {
	reading, ok := t.read()
	if !ok {
		return
	}
	command, move := t.hopper.Tick(time.Now(), readingOf(reading))
	if !move {
		return
	}
	// Stating only the endpoint keeps the keypair and timers, and update_only stops a stale key becoming a second peer.
	request := fmt.Sprintf(
		"public_key=%s\nupdate_only=true\nendpoint=%s\n",
		command.PeerKey, command.Endpoint,
	)
	if err := t.device.IpcSet(request); err != nil {
		t.log("the entrance of the session did not move")
	}
}

// readingOf takes the values a hop is decided on from a UAPI answer, the endpoint
// with the key it was listed under.
func readingOf(reading engineReading) wgextras.HopReading {
	return wgextras.HopReading{
		PeerKey:  reading.PeerKey,
		Endpoint: reading.Endpoint,
		Received: reading.Received,
		Sent:     reading.Sent,
	}
}

// engineReading is what either reader takes from the dump: counters, the last
// handshake, and the entrance with the key it was listed under.
type engineReading struct {
	PeerKey   string
	Endpoint  netip.AddrPort
	Received  uint64
	Sent      uint64
	Handshake int64
}

// engineReadingOf is the only parser of a UAPI dump, so two readers cannot disagree.
// Counters are summed over the peers and the handshake is the newest, which matters for a chain with two.
func engineReadingOf(configuration string) engineReading {
	read := wgextras.ReadingOf(configuration)
	reading := engineReading{
		PeerKey:  read.PeerKey,
		Endpoint: read.Endpoint,
		Received: read.Received,
		Sent:     read.Sent,
	}
	if !read.Handshake.IsZero() {
		reading.Handshake = read.Handshake.Unix()
	}
	return reading
}

// Set applies a UAPI `set` body to the running engine.
func (t *Tunnel) Set(lines string) error { return t.device.IpcSet(lines) }

// ReturnOnRestart has the next restart apply [lines] first and tell [returned].
// A restart is for a server that fell silent, and one whose container restarted
// has forgotten the keys of an exchange.
func (t *Tunnel) ReturnOnRestart(lines string, returned func(at time.Time)) {
	t.home.Store(&home{lines: lines, returned: returned})
}

// Offered is the plaintext the session's own engine was given: what the
// demultiplexer sent less what left from a server before it.
func (t *Tunnel) Offered() int64 { return int64(t.inner.Sent() - t.fork.Diverted()) }

// Device is what the demultiplexer sends packets to.
func (t *Tunnel) Device() *router.Device { return t.inner }

// AnswerWithin is how long the far end may take to answer data it received.
func (t *Tunnel) AnswerWithin() time.Duration { return t.answerWithin }

// Statistics reads the three counters the screen shows out of the UAPI of the
// device: what arrived, what left, and when a peer last answered.
func (t *Tunnel) Statistics() (received int64, sent int64, handshake int64) {
	reading, ok := t.read()
	if !ok {
		return 0, 0, 0
	}
	return int64(reading.Received), int64(reading.Sent), reading.Handshake
}

// read dumps the engine once and notes the entrance it found. Every reader goes
// through here, as the counters are polled more often than anything else.
func (t *Tunnel) read() (engineReading, bool) {
	configuration, err := t.device.IpcGet()
	if err != nil {
		return engineReading{}, false
	}
	reading := engineReadingOf(configuration)
	t.entrance.Store(uint32(reading.Endpoint.Port()))
	return reading, true
}

// Wake brings the session back after the processor was stopped, as the engine's
// timers run on the monotonic clock, which stops with it.
// A session within its life gets a keepalive, an older one is raised again.
func (t *Tunnel) Wake() error {
	_, _, handshake := t.Statistics()
	if t.holds(handshake, time.Now()) {
		t.device.SendKeepalivesToPeersWithCurrentKeypair()
		return nil
	}
	t.log("the session did not outlive the sleep; opening another one")
	return t.Restart()
}

// holds answers whether the far end can still be keeping the keys of the
// session this handshake opened. A tunnel that never handshook at all is not
// holding one either.
func (t *Tunnel) holds(handshake int64, now time.Time) bool {
	return handshake > 0 && now.Sub(time.Unix(handshake, 0)) < t.lifetime
}

// Restart raises the session again on a new socket and port, as a middlebox keeps its verdict per five-tuple.
// Keepalives go off first, since handing the interval back starts the handshake, which must follow the new sockets.
func (t *Tunnel) Restart() error {
	if home := t.home.Swap(nil); home != nil {
		returned := time.Now()
		if err := t.device.IpcSet(home.lines); err != nil {
			return fmt.Errorf("go back to the installation keys: %w", err)
		}
		t.log("the session went back to its installation keys")
		defer home.returned(returned)
	}
	t.setKeepalives(keepaliveOff)
	defer t.setKeepalives(keepaliveOwn)

	if t.hops != nil {
		for _, hop := range t.hops.Devices() {
			if err := restartOnNewPort(hop); err != nil {
				return fmt.Errorf("a server of the chain: %w", err)
			}
		}
	}
	return restartOnNewPort(t.device)
}

func restartOnNewPort(engine interface {
	Down() error
	Up() error
	IpcSet(string) error
}) error {
	if err := engine.Down(); err != nil {
		return fmt.Errorf("take the tunnel down: %w", err)
	}
	if err := engine.IpcSet("listen_port=0\n"); err != nil {
		return fmt.Errorf("let go of the port: %w", err)
	}
	if err := engine.Up(); err != nil {
		return fmt.Errorf("bring the tunnel up: %w", err)
	}
	return nil
}

// setKeepalives writes one interval for every peer that has one of its own.
func (t *Tunnel) setKeepalives(interval string) {
	var configuration strings.Builder
	for _, configured := range t.peers {
		if configured.keepalive == "" {
			continue
		}
		value := interval
		if value == keepaliveOwn {
			value = configured.keepalive
		}
		fmt.Fprintf(
			&configuration,
			"public_key=%s\npersistent_keepalive_interval=%s\n",
			configured.publicKey,
			value,
		)
	}
	if configuration.Len() == 0 {
		return
	}
	if err := t.device.IpcSet(configuration.String()); err != nil {
		t.log("a peer kept its old keepalive while the tunnel was waking")
	}
}

// Close takes the tunnel down. The device it runs on belongs to the caller.
func (t *Tunnel) Close() {
	close(t.hopStop)
	t.device.Close()
	closeHops(t.hops)
}

func closeHops(hops *wghop.Stack) {
	if hops != nil {
		hops.Close()
	}
}

// sessionOf reads from the UAPI string the tunnel was raised with the peers, the
// keepalive each was given, and how long a session lives.
func sessionOf(configuration string) ([]peer, time.Duration) {
	peers := make([]peer, 0, 1)
	lifetime := device.RejectAfterTime

	for line := range strings.SplitSeq(configuration, "\n") {
		key, value, found := strings.Cut(strings.TrimSpace(line), "=")
		if !found {
			continue
		}
		switch key {
		case "public_key":
			peers = append(peers, peer{publicKey: value})
		case "persistent_keepalive_interval":
			if len(peers) > 0 {
				peers[len(peers)-1].keepalive = value
			}
		case "reject_after_time":
			if seconds, ok := lowerBound(value); ok {
				lifetime = time.Duration(seconds) * time.Second
			}
		}
	}
	return peers, lifetime
}

// answerWithinOf is the longest a live far end may stay silent after data arrived.
// Its own value is unknown, so the one this side was given is used, as the installer writes it to both.
func answerWithinOf(configuration string) time.Duration {
	for line := range strings.SplitSeq(configuration, "\n") {
		key, value, found := strings.Cut(strings.TrimSpace(line), "=")
		if !found || key != "keepalive_timeout" {
			continue
		}
		_, high, ranged := strings.Cut(value, "-")
		if !ranged {
			high = value
		}
		if seconds, err := strconv.Atoi(strings.TrimSpace(high)); err == nil && seconds > 0 {
			return time.Duration(seconds) * time.Second
		}
	}
	return device.KeepaliveTimeout
}

// lowerBound reads a parameter AmneziaWG may write as a range. The short end is
// taken, as a session is certainly gone only once the shortest possible life has passed.
func lowerBound(value string) (int, bool) {
	low, _, _ := strings.Cut(value, "-")
	seconds, err := strconv.Atoi(strings.TrimSpace(low))
	if err != nil || seconds <= 0 {
		return 0, false
	}
	return seconds, true
}
