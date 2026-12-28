package wgextras

import (
	"net/netip"
	"time"
)

// CoverIdentifier marks a session's cover echoes, one away from the MTU
// measurement's, so a reply to another program's ping is not taken for one.
const CoverIdentifier = 0xa46d

const (
	// Answering an echo is a courtesy and one lost packet is not an answer, so
	// each candidate gets more than one attempt.
	CoverProbeWait     = 2 * time.Second
	CoverProbeAttempts = 2

	// The packet a candidate is asked with, small enough for any path.
	CoverProbeSize = 64

	// A search nothing answered is tried again once real traffic has crossed
	// the tunnel, read off its counters this often, and given up after this
	// many rounds.
	CoverTrafficPoll  = 5 * time.Second
	CoverSearchRounds = 3
)

// CoverReach is what the screen is told about the target.
type CoverReach int32

const (
	// CoverReachUnknown is cover not asked for, or its target still sought.
	CoverReachUnknown CoverReach = 0
	CoverReachYes     CoverReach = 1
	CoverReachNo      CoverReach = 2
)

// CoverSearch is how a platform's generator finds its target: the platform
// owns the socket, this the order and the patience.
type CoverSearch struct {
	Source     netip.Addr
	Candidates []netip.Addr

	// Ask sends one probe at a candidate and answers whether it came back.
	Ask func(netip.Addr) bool
	// Carried is the real traffic through the tunnel, cover's own left out.
	Carried func() uint64
	// Wait sleeps and answers false once the session is over.
	Wait func(time.Duration) bool
	// Missed hears of each round nothing answered in.
	Missed func()
}

// Find tries the candidates in their order — the tunnel gateway first, then the
// session's resolver — and after a round nothing answered, again once
// [CoverSearch.Carried] has grown, as a session slow to its first handshake or routes answers nothing yet.
func (s CoverSearch) Find() (netip.Addr, bool) {
	for round := 1; ; round++ {
		if target, found := s.round(); found {
			return target, true
		}
		if s.Missed != nil {
			s.Missed()
		}
		if round == CoverSearchRounds {
			return netip.Addr{}, false
		}
		before := s.Carried()
		for s.Carried() <= before {
			if !s.Wait(CoverTrafficPoll) {
				return netip.Addr{}, false
			}
		}
	}
}

func (s CoverSearch) round() (netip.Addr, bool) {
	for _, candidate := range s.Candidates {
		if candidate.Is6() != s.Source.Is6() {
			continue
		}
		for range CoverProbeAttempts {
			if s.Ask(candidate) {
				return candidate, true
			}
		}
	}
	return netip.Addr{}, false
}

// Cover sends at [target] what [coverer] draws, reading [carried] for the
// session's own traffic, until [wait] says the session is over.
func Cover(
	coverer *Coverer,
	target netip.Addr,
	carried func() uint64,
	emit func(netip.Addr, int),
	wait func(time.Duration) bool,
) {
	for {
		size, pause := coverer.Due(CoverReading{At: time.Now(), Real: carried()})
		if size > 0 {
			emit(target, size)
		}
		if !wait(pause) {
			return
		}
	}
}
