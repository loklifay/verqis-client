package wgextras

import (
	"net/netip"
	"testing"
	"time"
)

const hopPeer = "d7f0c0a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f6071829"

var hopServer = netip.MustParseAddr("203.0.113.10")

func hopPlan() HopPlan {
	return HopPlan{
		From:      20000,
		To:        20009,
		MinPeriod: 25 * time.Second,
		MaxPeriod: 70 * time.Second,
		SettleFor: 10 * time.Second,
	}
}

// A hopper that always draws the first of anything: the lowest wait its plan
// allows and the lowest entrance still open to it. The one test that is about
// the draw itself replaces this.
func steadyHopper(plan HopPlan) *Hopper {
	hopper := NewHopper()
	hopper.random = func(int) int { return 0 }
	hopper.SetPlan(plan)
	return hopper
}

func hopReading(port int, received, sent uint64) HopReading {
	return HopReading{
		PeerKey:  hopPeer,
		Endpoint: netip.AddrPortFrom(hopServer, uint16(port)),
		Received: received,
		Sent:     sent,
	}
}

// hopOnce walks a hopper from a standing start to its first hop and answers
// with the moment of it and the entrance it moved to.
func hopOnce(t *testing.T, hopper *Hopper, start time.Time, port int) (time.Time, int) {
	t.Helper()
	if _, ok := hopper.Tick(start, hopReading(port, 0, 0)); ok {
		t.Fatal("hopped before any cadence had passed")
	}
	at := start.Add(hopPlan().MaxPeriod)
	command, ok := hopper.Tick(at, hopReading(port, 0, 0))
	if !ok {
		t.Fatal("the cadence passed and nothing hopped")
	}
	return at, int(command.Endpoint.Port())
}

func TestHopPlanRefusesWhatCannotBeHopped(t *testing.T) {
	valid := hopPlan()
	if !valid.Valid() {
		t.Fatal("a whole band with a cadence is not valid")
	}

	single := valid
	single.To = single.From
	if single.Valid() {
		t.Fatal("a band of one has nowhere to hop")
	}

	backwards := valid
	backwards.MaxPeriod = valid.MinPeriod - time.Second
	if backwards.Valid() {
		t.Fatal("a cadence that ends before it starts is valid")
	}

	slow := valid
	slow.SettleFor = valid.MinPeriod + time.Second
	if slow.Valid() {
		t.Fatal("a window longer than the cadence is valid")
	}

	if (HopPlan{}).Valid() {
		t.Fatal("no plan at all is valid")
	}
}

func TestHopperStaysPutWithoutAPlan(t *testing.T) {
	hopper := NewHopper()
	now := time.Now()
	for tick := range 200 {
		at := now.Add(time.Duration(tick) * time.Second)
		if _, ok := hopper.Tick(at, hopReading(20000, 0, 0)); ok {
			t.Fatal("hopped with no plan to hop by")
		}
	}
	if state := hopper.State(); state.Hops != 0 {
		t.Fatalf("hops = %d, want none", state.Hops)
	}
}

func TestHopperDrawsInsideTheBandAndNeverWhereItIs(t *testing.T) {
	plan := hopPlan()
	hopper := NewHopper()
	draw := 0
	hopper.random = func(n int) int {
		draw++
		return draw * 7 % n
	}
	hopper.SetPlan(plan)

	now := time.Now()
	port := 20000
	for hop := range 40 {
		command, ok := hopper.Tick(now, hopReading(port, uint64(hop), 0))
		now = now.Add(time.Second)
		if !ok {
			continue
		}
		moved := int(command.Endpoint.Port())
		if moved < plan.From || moved > plan.To {
			t.Fatalf("hopped to %d, outside %d-%d", moved, plan.From, plan.To)
		}
		if moved == port {
			t.Fatalf("hopped to %d, the entrance it was already on", moved)
		}
		if command.PeerKey != hopPeer {
			t.Fatalf("peer = %q, want the peer of the session", command.PeerKey)
		}
		if command.Endpoint.Addr() != hopServer {
			t.Fatalf("address = %v, want the server the session resolved", command.Endpoint.Addr())
		}
		port = moved
		// Answered at once, so the next cadence is free to run.
		now = now.Add(2 * time.Second)
		hopper.Tick(now, hopReading(port, uint64(hop)+1, 0))
		now = now.Add(plan.SettleFor)
		hopper.Tick(now, hopReading(port, uint64(hop)+2, 0))
	}
	if state := hopper.State(); state.Hops == 0 {
		t.Fatal("forty cadences and nothing hopped")
	}
}

func TestHopperKeepsTheCadenceInsideItsBoundsAndUneven(t *testing.T) {
	plan := hopPlan()
	hopper := NewHopper()
	spread := 0
	hopper.random = func(n int) int {
		spread += 37
		return spread % n
	}
	hopper.SetPlan(plan)

	now := time.Now()
	port := 20000
	previous := now
	waits := make([]time.Duration, 0, 20)
	for len(waits) < 20 {
		command, ok := hopper.Tick(now, hopReading(port, uint64(now.Unix()), 0))
		if ok {
			waits = append(waits, now.Sub(previous))
			previous = now
			port = int(command.Endpoint.Port())
		}
		now = now.Add(250 * time.Millisecond)
	}

	same := 0
	for _, wait := range waits {
		// The cadence is drawn in milliseconds and read on a tick of 250 ms.
		if wait < plan.MinPeriod-250*time.Millisecond ||
			wait > plan.MaxPeriod+250*time.Millisecond {
			t.Fatalf("waited %v, outside %v-%v", wait, plan.MinPeriod, plan.MaxPeriod)
		}
		if wait == waits[0] {
			same++
		}
	}
	if same == len(waits) {
		t.Fatal("twenty hops the same distance apart is a pattern of its own")
	}
}

func TestHopperConfirmsAHopOnWhatArrivesAfterTheGrace(t *testing.T) {
	hopper := steadyHopper(hopPlan())
	now := time.Now()
	at, moved := hopOnce(t, hopper, now, 20000)

	// What arrives inside the grace was sent to the entrance the session left.
	if _, ok := hopper.Tick(at.Add(hopGrace), hopReading(moved, 4096, 0)); ok {
		t.Fatal("the grace tick moved the session")
	}
	if _, ok := hopper.Tick(at.Add(hopGrace+hopPlan().SettleFor), hopReading(moved, 8192, 0)); ok {
		t.Fatal("an entrance that answered was reverted")
	}
	state := hopper.State()
	if state.Reverts != 0 {
		t.Fatalf("reverts = %d, want none", state.Reverts)
	}
	if state.Rejected != 0 {
		t.Fatalf("rejected = %d, want none", state.Rejected)
	}
	if state.Port != moved {
		t.Fatalf("port = %d, want the entrance it moved to", state.Port)
	}
}

func TestHopperRevertsWhenTrafficWentOutAndNothingCameBack(t *testing.T) {
	plan := hopPlan()
	hopper := steadyHopper(plan)
	now := time.Now()
	at, moved := hopOnce(t, hopper, now, 20000)

	hopper.Tick(at.Add(hopGrace), hopReading(moved, 100, 100))
	command, ok := hopper.Tick(
		at.Add(hopGrace+plan.SettleFor),
		hopReading(moved, 100, 100+hopProbeBytes),
	)
	if !ok {
		t.Fatal("an entrance that swallowed a session was kept")
	}
	if got := int(command.Endpoint.Port()); got != 20000 {
		t.Fatalf("went back to %d, want the entrance that worked", got)
	}
	state := hopper.State()
	if state.Reverts != 1 {
		t.Fatalf("reverts = %d, want one", state.Reverts)
	}
	if state.Rejected != 1 {
		t.Fatalf("rejected = %d, want the entrance that went quiet", state.Rejected)
	}
	if state.Port != 20000 {
		t.Fatalf("port = %d, want the entrance it went back to", state.Port)
	}
}

func TestHopperJudgesNothingWhileTheSessionIsIdle(t *testing.T) {
	plan := hopPlan()
	hopper := steadyHopper(plan)
	now := time.Now()
	at, moved := hopOnce(t, hopper, now, 20000)

	// Keepalives alone ask the far end for nothing, so its silence says nothing.
	sent := uint64(0)
	for window := range 5 {
		sent += 148
		when := at.Add(hopGrace + time.Duration(window+1)*plan.SettleFor)
		if _, ok := hopper.Tick(when, hopReading(moved, 0, sent)); ok {
			t.Fatal("an idle session was called a closed entrance")
		}
	}
	state := hopper.State()
	if state.Reverts != 0 {
		t.Fatalf("reverts = %d, want none", state.Reverts)
	}
	if state.Hops != 1 {
		t.Fatalf("hops = %d, want the one still waiting to be answered", state.Hops)
	}
}

func TestHopperNeverDrawsAnEntranceThatWentQuiet(t *testing.T) {
	plan := hopPlan()
	hopper := steadyHopper(plan)
	now := time.Now()
	at, quiet := hopOnce(t, hopper, now, 20000)

	hopper.Tick(at.Add(hopGrace), hopReading(quiet, 0, 0))
	hopper.Tick(at.Add(hopGrace+plan.SettleFor), hopReading(quiet, 0, hopProbeBytes))

	now = at.Add(hopGrace + plan.SettleFor)
	port := 20000
	for range 40 {
		now = now.Add(time.Second)
		command, ok := hopper.Tick(now, hopReading(port, uint64(now.Unix()), 0))
		if !ok {
			continue
		}
		if got := int(command.Endpoint.Port()); got == quiet {
			t.Fatalf("hopped back onto %d after it went quiet", quiet)
		}
		port = int(command.Endpoint.Port())
		now = now.Add(hopGrace)
		hopper.Tick(now, hopReading(port, uint64(now.Unix()), 0))
		now = now.Add(plan.SettleFor)
		hopper.Tick(now, hopReading(port, uint64(now.Unix())+1, 0))
	}
}

func TestHopperStopsWhenEveryEntranceHasGoneQuiet(t *testing.T) {
	plan := hopPlan()
	plan.To = plan.From + 2
	hopper := steadyHopper(plan)

	now := time.Now()
	for range 2 {
		command, ok := hopper.Tick(now, hopReading(20000, 0, 0))
		for !ok {
			now = now.Add(time.Second)
			command, ok = hopper.Tick(now, hopReading(20000, 0, 0))
		}
		moved := int(command.Endpoint.Port())
		now = now.Add(hopGrace)
		hopper.Tick(now, hopReading(moved, 0, 0))
		now = now.Add(plan.SettleFor)
		hopper.Tick(now, hopReading(moved, 0, hopProbeBytes))
	}

	if state := hopper.State(); state.Rejected != 2 {
		t.Fatalf("rejected = %d, want both entrances of the band", state.Rejected)
	}
	for range 400 {
		now = now.Add(time.Second)
		if _, ok := hopper.Tick(now, hopReading(20000, 0, 0)); ok {
			t.Fatal("hopped with every entrance of the band already quiet")
		}
	}
}

func TestHopperFinishesAnAttemptTheSettingNoLongerAsksFor(t *testing.T) {
	plan := hopPlan()
	hopper := steadyHopper(plan)
	now := time.Now()
	at, moved := hopOnce(t, hopper, now, 20000)

	// Hopping is switched off between a hop and its answer.
	hopper.SetPlan(HopPlan{})
	if hopper.Idle() {
		t.Error("an attempt waiting to be proved read as nothing to decide")
	}

	hopper.Tick(at.Add(hopGrace), hopReading(moved, 0, 0))
	command, ok := hopper.Tick(
		at.Add(hopGrace+plan.SettleFor),
		hopReading(moved, 0, hopProbeBytes),
	)
	if !ok {
		t.Fatal("the attempt was abandoned along with the setting")
	}
	if got := int(command.Endpoint.Port()); got != 20000 {
		t.Fatalf("went back to %d, want the entrance that worked", got)
	}

	for range 400 {
		at = at.Add(time.Second)
		if _, ok := hopper.Tick(at, hopReading(20000, 0, 0)); ok {
			t.Fatal("hopped after the setting was taken away")
		}
	}
	if !hopper.Idle() {
		t.Error("a hopper with no plan and nothing pending still asks for a cadence")
	}
}

func TestHopperForgetsQuietEntrancesWhenTheBandChanges(t *testing.T) {
	plan := hopPlan()
	hopper := steadyHopper(plan)
	now := time.Now()
	at, moved := hopOnce(t, hopper, now, 20000)
	hopper.Tick(at.Add(hopGrace), hopReading(moved, 0, 0))
	hopper.Tick(at.Add(hopGrace+plan.SettleFor), hopReading(moved, 0, hopProbeBytes))

	if state := hopper.State(); state.Rejected != 1 {
		t.Fatalf("rejected = %d, want the entrance that went quiet", state.Rejected)
	}

	// A cadence changed over the same band leaves them: they describe the network.
	slower := plan
	slower.MinPeriod = time.Minute
	slower.MaxPeriod = 2 * time.Minute
	hopper.SetPlan(slower)
	if state := hopper.State(); state.Rejected != 1 {
		t.Fatalf("rejected = %d, want the entrance that went quiet", state.Rejected)
	}

	elsewhere := plan
	elsewhere.From = 30000
	elsewhere.To = 30099
	hopper.SetPlan(elsewhere)
	if state := hopper.State(); state.Rejected != 0 {
		t.Fatalf("rejected = %d, want none: they name a band that is gone", state.Rejected)
	}
}

func TestHopperSaysHowLongItCanBeLeftAlone(t *testing.T) {
	plan := hopPlan()
	hopper := steadyHopper(plan)
	now := time.Now()

	if wait := hopper.NextWait(now); wait != hopTickInterval {
		t.Fatalf("wait = %v, want a close watch before the first cadence is drawn", wait)
	}
	hopper.Tick(now, hopReading(20000, 0, 0))
	if wait := hopper.NextWait(now); wait < plan.MinPeriod || wait > plan.MaxPeriod {
		t.Fatalf("wait = %v, outside the cadence %v-%v", wait, plan.MinPeriod, plan.MaxPeriod)
	}

	at := now.Add(plan.MaxPeriod)
	command, ok := hopper.Tick(at, hopReading(20000, 0, 0))
	if !ok {
		t.Fatal("the cadence passed and nothing hopped")
	}
	moved := int(command.Endpoint.Port())
	if wait := hopper.NextWait(at); wait != hopTickInterval {
		t.Fatalf("wait = %v, want a close watch while a hop waits to be proved", wait)
	}
	hopper.Tick(at.Add(hopGrace), hopReading(moved, 0, 0))
	hopper.Tick(at.Add(hopGrace+plan.SettleFor), hopReading(moved, 4096, 0))

	hopper.SetPlan(HopPlan{})
	if wait := hopper.NextWait(at); wait != hopIdleWait {
		t.Fatalf("wait = %v, want the idle floor with nothing to do", wait)
	}
}

func TestHopperIgnoresAReadingWithNothingInIt(t *testing.T) {
	plan := hopPlan()
	hopper := steadyHopper(plan)
	now := time.Now()

	// The pipe answers before the tunnel has a peer, so the endpoint is empty.
	blank := HopReading{}
	for range 400 {
		now = now.Add(time.Second)
		if _, ok := hopper.Tick(now, blank); ok {
			t.Fatal("hopped on a reading that named no peer")
		}
	}
	if state := hopper.State(); state.Port != 0 {
		t.Fatalf("port = %d, want nothing known yet", state.Port)
	}
	// A wait of zero would spin the loop that asks.
	if wait := hopper.NextWait(now); wait <= 0 {
		t.Fatalf("wait = %v after a reading that named nothing", wait)
	}
}

func TestAHopPlanIsReadInSeconds(t *testing.T) {
	plan := HopPlanOf(30000, 30100, 30, 120, 5)
	want := HopPlan{From: 30000, To: 30100, MinPeriod: 30 * time.Second, MaxPeriod: 2 * time.Minute, SettleFor: 5 * time.Second}
	if plan != want {
		t.Fatalf("plan = %+v, want %+v", plan, want)
	}
}
