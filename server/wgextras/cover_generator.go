package wgextras

import (
	"net/netip"
	"sync"
	"sync/atomic"
	"time"
)

// CoverSend puts one echo request of [size] bytes, headers included, at
// [target] under [sequence], and answers whether it left.
type CoverSend func(target netip.Addr, size int, sequence uint16) bool

// CoverGenerator is the life of one session's cover, shared by the platforms: the cadence,
// the search, the counters and the stop. The platform owns the socket the echoes go through.
type CoverGenerator struct {
	coverer  *Coverer
	echo     CoverEcho
	sequence atomic.Uint32
	sent     atomic.Uint64
	received atomic.Uint64
	reach    atomic.Int32

	wake      chan struct{}
	closed    chan struct{}
	closeOnce sync.Once
	finished  chan struct{}
}

func NewCoverGenerator(plan CoverPlan) *CoverGenerator {
	coverer := NewCoverer()
	coverer.SetPlan(plan)
	return &CoverGenerator{
		coverer:  coverer,
		wake:     make(chan struct{}, 1),
		closed:   make(chan struct{}),
		finished: make(chan struct{}),
	}
}

// Go runs [body] as the generator's goroutine, [CoverGenerator.Wait] waits for it to return.
func (g *CoverGenerator) Go(body func()) {
	go func() {
		defer close(g.finished)
		body()
	}()
}

// Cover finds a target among [targets] and then covers the session until it
// is closed. Nothing is sent until something inside the tunnel has answered.
// [carried] is the session's own traffic, cover left out.
func (g *CoverGenerator) Cover(
	source netip.Addr,
	targets []netip.Addr,
	carried func() uint64,
	send CoverSend,
	log func(string),
) {
	search := CoverSearch{
		Source:     source,
		Candidates: targets,
		Ask: func(candidate netip.Addr) bool {
			return g.echo.Await(
				func() (uint16, bool) { return g.emit(send, candidate, CoverProbeSize) },
				CoverProbeWait,
				g.closed,
			)
		},
		Carried: carried,
		Wait:    g.Sleep,
		Missed:  g.Unreachable,
	}
	target, found := search.Find()
	if !found {
		log("cover found nothing inside the tunnel that answers, and is not sending")
		return
	}
	g.reach.Store(int32(CoverReachYes))
	log("cover is up")

	Cover(g.coverer, target, carried, func(target netip.Addr, size int) { g.emit(send, target, size) }, g.Sleep)
}

func (g *CoverGenerator) emit(send CoverSend, target netip.Addr, size int) (uint16, bool) {
	sequence := uint16(g.sequence.Add(1))
	if !send(target, size, sequence) {
		return sequence, false
	}
	g.sent.Add(uint64(size))
	return sequence, true
}

// Answered counts a reply of [size] bytes to one of the generator's echoes and
// hands its sequence to the probe waiting for it.
func (g *CoverGenerator) Answered(sequence uint16, size int) {
	g.received.Add(uint64(size))
	g.echo.Deliver(sequence)
}

// Sleep waits out the cadence, cut short by a new plan, and answers false once
// the session is over.
func (g *CoverGenerator) Sleep(wait time.Duration) bool {
	if wait <= 0 {
		wait = time.Millisecond
	}
	timer := time.NewTimer(wait)
	defer timer.Stop()
	select {
	case <-timer.C:
		return true
	case <-g.wake:
		return true
	case <-g.closed:
		return false
	}
}

// SetPlan wakes a generator sleeping out the old cadence, which could be ten
// seconds long.
func (g *CoverGenerator) SetPlan(plan CoverPlan) {
	g.coverer.SetPlan(plan)
	select {
	case g.wake <- struct{}{}:
	default:
	}
}

// Unreachable tells the screen nothing inside the tunnel answers.
func (g *CoverGenerator) Unreachable() { g.reach.Store(int32(CoverReachNo)) }

func (g *CoverGenerator) Answering() CoverReach { return CoverReach(g.reach.Load()) }

// Bytes is what the session spent on cover, both directions together.
func (g *CoverGenerator) Bytes() uint64 { return g.sent.Load() + g.received.Load() }

func (g *CoverGenerator) SentBytes() uint64 { return g.sent.Load() }

func (g *CoverGenerator) ReceivedBytes() uint64 { return g.received.Load() }

// Closed is closed once the session is over.
func (g *CoverGenerator) Closed() <-chan struct{} { return g.closed }

func (g *CoverGenerator) Close() {
	g.closeOnce.Do(func() { close(g.closed) })
}

// Wait gives the goroutine [limit] to notice it is over, it is not held to it,
// since one sleeping out a cadence costs nothing.
func (g *CoverGenerator) Wait(limit time.Duration) {
	timer := time.NewTimer(limit)
	defer timer.Stop()
	select {
	case <-g.finished:
	case <-timer.C:
	}
}

// CoverTally is what a session's cover has spent across its generators, kept as long
// as the counters it is taken out of: a generator switched off would give its bytes back to the session's
// traffic, and one switched on again would start the cover over.
type CoverTally struct {
	sent     atomic.Uint64
	received atomic.Uint64
}

// Retire stops [generator] into the tally. Its bytes go in before it stops, so
// no reading in between finds them gone, and what it spent stopping after.
func (t *CoverTally) Retire(generator *CoverGenerator, limit time.Duration) {
	sent, received := generator.SentBytes(), generator.ReceivedBytes()
	t.sent.Add(sent)
	t.received.Add(received)
	generator.Close()
	generator.Wait(limit)
	t.sent.Add(generator.SentBytes() - sent)
	t.received.Add(generator.ReceivedBytes() - received)
}

// Reset starts over with the counters the tally is taken out of.
func (t *CoverTally) Reset() {
	t.sent.Store(0)
	t.received.Store(0)
}

// Spent is the session's cover so far, [running] included, nil is none.
func (t *CoverTally) Spent(running *CoverGenerator) (sent, received uint64) {
	sent, received = t.sent.Load(), t.received.Load()
	if running != nil {
		sent += running.SentBytes()
		received += running.ReceivedBytes()
	}
	return sent, received
}
