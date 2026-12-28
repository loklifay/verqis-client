package awgrouter

import (
	"net/netip"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"verqis-awg-router/router"
	"verqis.local/wgextras"
)

// echoingPeer answers every echo as a stock Linux does: same size, identifier and sequence, source and target swapped.
type echoingPeer struct {
	runner *coverRunner

	mutex sync.Mutex
	sizes []int
	deaf  bool
}

func (p *echoingPeer) send(packet []byte) bool {
	p.mutex.Lock()
	p.sizes = append(p.sizes, len(packet))
	deaf := p.deaf
	p.mutex.Unlock()

	if !deaf {
		p.runner.consume(reply(packet))
	}
	return true
}

func (p *echoingPeer) sent() []int {
	p.mutex.Lock()
	defer p.mutex.Unlock()
	return append([]int(nil), p.sizes...)
}

// reply turns a request into its answer: the same packet with the addresses swapped and the type changed.
func reply(request []byte) []byte {
	answer := append([]byte(nil), request...)
	switch answer[0] >> 4 {
	case 4:
		copy(answer[12:16], request[16:20])
		copy(answer[16:20], request[12:16])
		answer[20] = 0
	case 6:
		copy(answer[8:24], request[24:40])
		copy(answer[24:40], request[8:24])
		answer[40] = 129
	}
	return answer
}

func coverProfile() wgextras.CoverPlan {
	return wgextras.CoverPlan{
		Mode:      wgextras.CoverSteady,
		MinSize:   128,
		MaxSize:   256,
		MinPeriod: wgextras.MinCoverPeriod,
		MaxPeriod: 100 * time.Millisecond,
		QuietFor:  time.Second,
	}
}

func startedCover(t *testing.T, peer *echoingPeer, targets []netip.Addr) *coverRunner {
	t.Helper()
	runner := newCoverRunner(
		coverProfile(),
		address(t, "10.8.1.2"),
		targets,
		peer.send,
		func() uint64 { return 0 },
		func(string) {},
	)
	peer.runner = runner
	runner.start()
	t.Cleanup(func() {
		runner.Close()
		runner.Wait(time.Second)
	})
	return runner
}

// waitFor polls until reached returns true or fails the test after five seconds.
func waitFor(t *testing.T, what string, reached func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if reached() {
			return
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for %s", what)
}

func TestCoverSendsOnlyWhereSomethingAnswers(t *testing.T) {
	peer := &echoingPeer{}
	runner := startedCover(t, peer, []netip.Addr{address(t, "10.8.1.1")})

	waitFor(t, "the target to answer", func() bool {
		return runner.Answering() == wgextras.CoverReachYes
	})
	waitFor(t, "a few cover packets", func() bool {
		return len(peer.sent()) > 3
	})

	for _, size := range peer.sent()[1:] {
		if size < coverProfile().MinSize || size > coverProfile().MaxSize {
			t.Fatalf("a %d-byte cover packet is outside the band", size)
		}
	}
	if sent, received := runner.SentBytes(), runner.ReceivedBytes(); sent == 0 || received == 0 {
		t.Fatalf("cover counted %d out and %d back", sent, received)
	}
	if runner.Bytes() != runner.SentBytes()+runner.ReceivedBytes() {
		t.Fatal("the cover counter is not the two directions together")
	}
}

func TestCoverRefusesATargetThatNeverAnswers(t *testing.T) {
	peer := &echoingPeer{deaf: true}
	runner := startedCover(t, peer, []netip.Addr{address(t, "10.8.1.1")})

	waitFor(t, "the target to be given up on", func() bool {
		return runner.Answering() == wgextras.CoverReachNo
	})
	if sent := len(peer.sent()); sent != wgextras.CoverProbeAttempts {
		t.Fatalf("a deaf target was sent %d packets, want the %d it is asked with", sent, wgextras.CoverProbeAttempts)
	}
	if runner.SentBytes() != uint64(wgextras.CoverProbeAttempts*wgextras.CoverProbeSize) {
		t.Fatalf("cover counted %d bytes against a target it never used", runner.SentBytes())
	}
}

func TestCoverWalksOnToTheNextTarget(t *testing.T) {
	peer := &echoingPeer{}
	runner := newCoverRunner(
		coverProfile(),
		address(t, "10.8.1.2"),
		[]netip.Addr{address(t, "fd00::1"), address(t, "10.8.1.1")},
		peer.send,
		func() uint64 { return 0 },
		func(string) {},
	)
	peer.runner = runner
	runner.start()
	t.Cleanup(func() { runner.Close(); runner.Wait(time.Second) })

	// The first candidate is of a family this tunnel has no address for.
	waitFor(t, "the second target to answer", func() bool {
		return runner.Answering() == wgextras.CoverReachYes
	})
}

func TestCoverDiesWithTheSessionItCovers(t *testing.T) {
	peer := &echoingPeer{}
	runner := startedCover(t, peer, []netip.Addr{address(t, "10.8.1.1")})

	waitFor(t, "a few cover packets", func() bool { return len(peer.sent()) > 3 })

	runner.Close()
	runner.Wait(time.Second)

	settled := len(peer.sent())
	time.Sleep(20 * coverProfile().MaxPeriod)
	if after := len(peer.sent()); after != settled {
		t.Fatalf("%d cover packets went out after the session ended", after-settled)
	}
}

func TestCoverQuietDoesNotHearItself(t *testing.T) {
	peer := &echoingPeer{}
	plan := coverProfile()
	plan.Mode = wgextras.CoverQuiet
	plan.QuietFor = wgextras.MinCoverQuiet

	// What the tunnel carried, cover included, as the router reports it.
	var crossed func() uint64
	runner := newCoverRunner(
		plan,
		address(t, "10.8.1.2"),
		[]netip.Addr{address(t, "10.8.1.1")},
		peer.send,
		func() uint64 { return crossed() },
		func(string) {},
	)
	peer.runner = runner
	crossed = func() uint64 { return runner.SentBytes() }
	runner.start()
	t.Cleanup(func() { runner.Close(); runner.Wait(time.Second) })

	waitFor(t, "cover to keep going over its own traffic", func() bool {
		return len(peer.sent()) > 4
	})
}

func TestCoverLooksForATargetOnlyOnceTheSessionIsUp(t *testing.T) {
	peer := &echoingPeer{}
	runner := newCoverRunner(
		coverProfile(),
		address(t, "10.8.1.2"),
		[]netip.Addr{address(t, "10.8.1.1")},
		peer.send,
		func() uint64 { return 0 },
		func(string) {},
	)
	peer.runner = runner
	var up atomic.Bool
	runner.handshaken = up.Load
	runner.start()
	t.Cleanup(func() {
		runner.Close()
		runner.Wait(time.Second)
	})

	time.Sleep(50 * time.Millisecond)
	if sent := peer.sent(); len(sent) != 0 {
		t.Fatalf("%d packets went out before the session was up", len(sent))
	}
	up.Store(true)
	runner.SetPlan(coverProfile())
	waitFor(t, "the target to answer", func() bool {
		return runner.Answering() == wgextras.CoverReachYes
	})
}

// coveringRouter is a running session with runner as its generator, with no engine.
func coveringRouter(t *testing.T, runner *coverRunner) *Router {
	t.Helper()
	r := &Router{
		running: true,
		inner:   router.NewDevice("cover", 1280),
		local:   []netip.Addr{address(t, "10.8.1.2")},
		mtu:     1280,
	}
	r.cover.Store(runner)
	t.Cleanup(r.stopCover)
	return r
}

func TestCoverSwitchedOffKeepsWhatItSpentOutOfTheSession(t *testing.T) {
	peer := &echoingPeer{}
	runner := startedCover(t, peer, []netip.Addr{address(t, "10.8.1.1")})
	waitFor(t, "a few cover packets", func() bool { return len(peer.sent()) > 3 })
	r := coveringRouter(t, runner)

	r.SetTrafficCover("off", 0, 0, 0, 0, 0, "")

	if r.cover.Load() != nil {
		t.Fatal("the generator outlived cover switched off")
	}
	if spent := r.Sample().CoverBytes; spent != int64(runner.Bytes()) || spent == 0 {
		t.Fatalf("the session shows %d bytes of cover, the generator spent %d", spent, runner.Bytes())
	}
}

func TestCoverLooksAgainAmongTargetsChangedUnderIt(t *testing.T) {
	peer := &echoingPeer{deaf: true}
	runner := startedCover(t, peer, []netip.Addr{address(t, "10.8.1.1")})
	r := coveringRouter(t, runner)
	plan := coverProfile()

	r.SetTrafficCover("steady", int32(plan.MinSize), int32(plan.MaxSize),
		int32(plan.MinPeriod/time.Millisecond), int32(plan.MaxPeriod/time.Millisecond),
		int32(plan.QuietFor/time.Millisecond), "10.8.0.1")

	select {
	case <-runner.Closed():
	default:
		t.Fatal("the generator went on looking among the old targets")
	}
	next := r.cover.Load()
	if next == nil || len(next.targets) != 1 || next.targets[0] != address(t, "10.8.0.1") {
		t.Fatalf("the session covers with %+v, not the new target", next)
	}
}
