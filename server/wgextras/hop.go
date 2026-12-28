// Package wgextras is what the service and the Android router both decide for a
// WireGuard-family session beside the engine: port hopping and traffic cover.
// Each side only reads the engine and applies the answers.
package wgextras

import (
	"math/rand/v2"
	"net/netip"
	"sync"
	"time"
)

const (
	// How long counters still describe the old entrance: a datagram in flight read as an answer would confirm a closed port.
	hopGrace = time.Second

	// How closely a hop waiting to be proved is watched.
	hopTickInterval = time.Second

	// How long a hopper with nothing to do sleeps, a plan arriving meanwhile wakes whoever drives it.
	hopIdleWait = time.Minute

	// How much has to go out before silence means anything: a keepalive asks nothing, so an idle session cannot tell closed from quiet.
	hopProbeBytes = 4096
)

// HopPlan is what a session was asked to do with its entrance: a band to move
// inside and how far apart the moves are. The zero value is «stay where you
// entered».
type HopPlan struct {
	From      int
	To        int
	MinPeriod time.Duration
	MaxPeriod time.Duration
	SettleFor time.Duration
}

// HopPlanOf reads a band and its cadence in seconds, the unit every contract
// carries them in.
func HopPlanOf(from, to, minPeriod, maxPeriod, settleFor int) HopPlan {
	return HopPlan{
		From:      from,
		To:        to,
		MinPeriod: time.Duration(minPeriod) * time.Second,
		MaxPeriod: time.Duration(maxPeriod) * time.Second,
		SettleFor: time.Duration(settleFor) * time.Second,
	}
}

// Valid refuses a band of one along with the nonsense: there is nowhere to move
// inside it, and a hopper that keeps drawing the port it is already on would
// spend the session writing the same endpoint over and over.
func (p HopPlan) Valid() bool {
	return p.From > 0 && p.To > p.From && p.To <= 65535 &&
		p.MinPeriod > 0 && p.MaxPeriod >= p.MinPeriod &&
		p.SettleFor > 0 && p.SettleFor <= p.MinPeriod
}

// HopReading is one look at the engine: the peer the session talks to, the
// address it is talking to including the entrance, and the two counters that
// say whether the far end is still answering.
type HopReading struct {
	PeerKey  string
	Endpoint netip.AddrPort
	Received uint64
	Sent     uint64
}

// HopCommand is an endpoint to write into the engine. How it gets there is for
// the caller to know and for this file to stay out of.
type HopCommand struct {
	PeerKey  string
	Endpoint netip.AddrPort
}

// HopState is the whole of what the screen is told.
type HopState struct {
	Port     int
	Hops     int
	Reverts  int
	Rejected int
}

// Hopper moves the entrance of a live session inside the band the server publishes, with no handshake or server-side
// state: the datagram arrives on another port of the range, one rule translates it, the far end fixes its way back.
// It never acts: whatever polls the engine hands it a reading and gets an endpoint to write.
type Hopper struct {
	mutex  sync.Mutex
	plan   HopPlan
	random func(int) int

	next     time.Time
	pending  *hopAttempt
	port     int
	hops     int
	reverts  int
	rejected map[int]struct{}
}

// hopAttempt is a hop waiting to be proved. It outlives the setting that started it,
// or a session could be left on an entrance nobody ever answered from.
type hopAttempt struct {
	from     int
	to       int
	at       time.Time
	deadline time.Time
	sent     uint64

	// The window this attempt was given, kept apart from the plan so a setting taken away mid-attempt does not shrink it to nothing.
	settleFor time.Duration

	// What had been received a tick after the hop, earlier arrivals were already on their way.
	received uint64
	graced   bool
}

func NewHopper() *Hopper {
	return &Hopper{random: rand.IntN, rejected: make(map[int]struct{})}
}

// SetPlan takes the cadence a session is to keep, and the zero plan stops it where it
// stands. The entrances that went quiet stay learned, unless the band changes, whose rejections name a range that is gone.
func (h *Hopper) SetPlan(plan HopPlan) {
	h.mutex.Lock()
	defer h.mutex.Unlock()
	if plan.From != h.plan.From || plan.To != h.plan.To {
		h.rejected = make(map[int]struct{})
	}
	h.plan = plan
	h.next = time.Time{}
}

// Reset forgets the session. The plan is not part of it: the client states one
// with every config it starts.
func (h *Hopper) Reset() {
	h.mutex.Lock()
	defer h.mutex.Unlock()
	h.next = time.Time{}
	h.pending = nil
	h.port = 0
	h.hops = 0
	h.reverts = 0
	h.rejected = make(map[int]struct{})
}

func (h *Hopper) State() HopState {
	h.mutex.Lock()
	defer h.mutex.Unlock()
	return HopState{
		Port:     h.port,
		Hops:     h.hops,
		Reverts:  h.reverts,
		Rejected: len(h.rejected),
	}
}

// NextWait says how long there is until this hopper could have something to
// say. A hop waiting to be proved is watched closely, an idle session sleeps out its
// cadence so a phone is not woken every second. Unused where the driver ticks anyway.
func (h *Hopper) NextWait(now time.Time) time.Duration {
	h.mutex.Lock()
	defer h.mutex.Unlock()
	switch {
	case h.pending != nil:
		return hopTickInterval
	case !h.plan.Valid():
		return hopIdleWait
	case h.next.IsZero():
		// Nothing is decided yet, a failed read never reaches [Hopper.Tick], and zero would be a loop with no wait.
		return hopTickInterval
	default:
		if wait := h.next.Sub(now); wait > 0 {
			return wait
		}
		return 0
	}
}

// Idle answers whether there is nothing for a cadence to decide: no band to
// move inside and no attempt waiting to be proved.
func (h *Hopper) Idle() bool {
	h.mutex.Lock()
	defer h.mutex.Unlock()
	return h.pending == nil && !h.plan.Valid()
}

// Tick answers one reading with an endpoint to write, or with nothing.
func (h *Hopper) Tick(now time.Time, reading HopReading) (HopCommand, bool) {
	h.mutex.Lock()
	defer h.mutex.Unlock()

	if reading.PeerKey == "" || !reading.Endpoint.IsValid() {
		return HopCommand{}, false
	}
	h.port = int(reading.Endpoint.Port())

	if h.pending != nil {
		return h.judge(now, reading)
	}
	if !h.plan.Valid() {
		return HopCommand{}, false
	}
	if h.next.IsZero() {
		h.next = now.Add(h.period())
		return HopCommand{}, false
	}
	if now.Before(h.next) {
		return HopCommand{}, false
	}
	return h.hop(now, reading)
}

// judge decides a hop on what the counters did, in this order: anything received after
// the grace proves the entrance, nothing sent proves nothing, only silence under traffic is a closed port.
func (h *Hopper) judge(now time.Time, reading HopReading) (HopCommand, bool) {
	attempt := h.pending
	if !attempt.graced {
		if now.Sub(attempt.at) < hopGrace {
			return HopCommand{}, false
		}
		attempt.received = reading.Received
		attempt.deadline = now.Add(attempt.settleFor)
		attempt.graced = true
		return HopCommand{}, false
	}
	if now.Before(attempt.deadline) {
		return HopCommand{}, false
	}
	if reading.Received > attempt.received {
		h.settle(now)
		return HopCommand{}, false
	}
	if reading.Sent-attempt.sent < hopProbeBytes {
		// The far end was asked nothing, so its silence proves nothing: the window restarts and no new hop is drawn meanwhile.
		attempt.received = reading.Received
		attempt.deadline = now.Add(attempt.settleFor)
		return HopCommand{}, false
	}

	h.reverts++
	h.rejected[attempt.to] = struct{}{}
	back := netip.AddrPortFrom(reading.Endpoint.Addr(), uint16(attempt.from))
	h.port = attempt.from
	h.settle(now)
	return HopCommand{PeerKey: reading.PeerKey, Endpoint: back}, true
}

func (h *Hopper) hop(now time.Time, reading HopReading) (HopCommand, bool) {
	from := int(reading.Endpoint.Port())
	to, ok := h.draw(from)
	if !ok {
		// Every entrance of the band has gone quiet this session, so wait out a whole cadence before asking again.
		h.next = now.Add(h.plan.MaxPeriod)
		return HopCommand{}, false
	}

	h.hops++
	h.port = to
	h.pending = &hopAttempt{
		from:      from,
		to:        to,
		at:        now,
		sent:      reading.Sent,
		settleFor: h.plan.SettleFor,
	}
	return HopCommand{
		PeerKey:  reading.PeerKey,
		Endpoint: netip.AddrPortFrom(reading.Endpoint.Addr(), uint16(to)),
	}, true
}

func (h *Hopper) settle(now time.Time) {
	h.pending = nil
	h.next = now.Add(h.period())
}

// draw picks an entrance the session is not on and has not been let down by.
// Counted first and walked second, so a band of numbers is not gathered into a slice.
func (h *Hopper) draw(current int) (int, bool) {
	candidates := 0
	for port := h.plan.From; port <= h.plan.To; port++ {
		if port == current {
			continue
		}
		if _, quiet := h.rejected[port]; quiet {
			continue
		}
		candidates++
	}
	if candidates == 0 {
		return 0, false
	}

	chosen := h.random(candidates)
	for port := h.plan.From; port <= h.plan.To; port++ {
		if port == current {
			continue
		}
		if _, quiet := h.rejected[port]; quiet {
			continue
		}
		if chosen == 0 {
			return port, true
		}
		chosen--
	}
	return 0, false
}

// period draws the wait rather than fixing it: a hop exactly every minute is a
// pattern of its own, and not having one is the point of the whole feature.
func (h *Hopper) period() time.Duration {
	spread := int((h.plan.MaxPeriod - h.plan.MinPeriod) / time.Millisecond)
	if spread <= 0 {
		return h.plan.MinPeriod
	}
	return h.plan.MinPeriod + time.Duration(h.random(spread+1))*time.Millisecond
}
