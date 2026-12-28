package router

import (
	"net/netip"
	"sync/atomic"
	"testing"
	"time"
)

func addr(t *testing.T, text string) netip.Addr {
	t.Helper()
	address, err := netip.ParseAddr(text)
	if err != nil {
		t.Fatalf("%s is not an address: %v", text, err)
	}
	return address
}

func TestTheTunnelCarriesOnlyTheFamiliesItWasAddressed(t *testing.T) {
	reach := NewReach([]netip.Addr{addr(t, "10.8.1.2")}, nil)

	if !reach.CanTunnel(addr(t, "198.51.100.7")) {
		t.Error("an IPv4 target was called untunnellable on an IPv4 tunnel")
	}
	if reach.CanTunnel(addr(t, "2606:4700::1111")) {
		t.Error("an IPv6 target was called tunnellable without an IPv6 address")
	}

	both := NewReach([]netip.Addr{addr(t, "10.8.1.2"), addr(t, "fd00::2")}, nil)
	if !both.CanTunnel(addr(t, "2606:4700::1111")) {
		t.Error("a tunnel with both families refused IPv6")
	}
}

func TestTheBypassBranchAnswersWhatWasMeasured(t *testing.T) {
	reach := NewReach([]netip.Addr{addr(t, "10.8.1.2")}, nil)

	if reach.CanBypass(addr(t, "198.51.100.7")) {
		t.Error("a family answered as reachable before anything was measured")
	}

	reach.SetBypass(true, false)
	if !reach.CanBypass(addr(t, "198.51.100.7")) {
		t.Error("IPv4 was measured reachable and answered otherwise")
	}
	if reach.CanBypass(addr(t, "2606:4700::1111")) {
		t.Error("IPv6 was measured unreachable and answered otherwise")
	}

	reach.SetBypass(true, true)
	if !reach.CanBypass(addr(t, "2606:4700::1111")) {
		t.Error("a family that came back was not picked up")
	}
}

func TestDeliverableAsksBothBranches(t *testing.T) {
	reach := NewReach([]netip.Addr{addr(t, "10.8.1.2")}, nil)
	reach.SetBypass(true, true)

	target := addr(t, "2606:4700::1111")
	if CanCarry(reach, DirectionTunnel, target) {
		t.Error("the tunnel claimed a family it has no address for")
	}
	if !CanCarry(reach, DirectionDirect, target) {
		t.Error("the branch past the tunnel refused a family it can reach")
	}
	if !Deliverable(reach, target) {
		t.Error("an address one branch can carry was called undeliverable")
	}

	reach.SetBypass(true, false)
	if Deliverable(reach, target) {
		t.Error("an address neither branch can carry was called deliverable")
	}
}

func TestNoDeliveryMeansNoOpinion(t *testing.T) {
	if !Deliverable(nil, addr(t, "2606:4700::1111")) {
		t.Error("a missing answer was read as a refusal")
	}
	if !CanCarry(nil, DirectionTunnel, addr(t, "2606:4700::1111")) {
		t.Error("a missing answer was read as a refusal for one branch")
	}
}

func TestMeasureTakesTheFirstReadingOnTheSpot(t *testing.T) {
	reach := NewReach(
		[]netip.Addr{addr(t, "10.8.1.2")},
		func() (bool, bool) { return true, false },
	)
	reach.Measure()

	if !reach.CanBypass(addr(t, "198.51.100.7")) {
		t.Error("the reading Measure took was not the answer")
	}
	if reach.CanBypass(addr(t, "2606:4700::1111")) {
		t.Error("a family the probe called unreachable answered otherwise")
	}
}

func TestAStaleReadingIsTakenAgainBesideTheQuestion(t *testing.T) {
	var clock atomic.Int64
	clock.Store(time.Now().UnixNano())

	probes := make(chan struct{}, 4)
	release := make(chan struct{})
	reach := NewReach([]netip.Addr{addr(t, "10.8.1.2")}, func() (bool, bool) {
		probes <- struct{}{}
		<-release
		return true, false
	})
	reach.now = func() time.Time { return time.Unix(0, clock.Load()) }

	reach.SetBypass(false, false)
	clock.Add(int64(staleAfter) + int64(time.Second))

	target := addr(t, "198.51.100.7")
	for range 4 {
		if reach.CanBypass(target) {
			t.Fatal("a stale reading was not the answer to the question that found it")
		}
	}
	// The probe is held, so the rest of the burst finds a refresh running.
	<-probes
	if extra := len(probes); extra != 0 {
		t.Errorf("a burst of questions took %d probes more than one", extra)
	}

	close(release)
	waitFor(t, "the fresh reading to arrive", func() bool { return reach.CanBypass(target) })
}

func TestAReadingTakenInTheGapIsCorrectedByAFreshMeasurement(t *testing.T) {
	var reachable atomic.Bool
	reach := NewReach([]netip.Addr{addr(t, "10.8.1.2")}, func() (bool, bool) {
		return reachable.Load(), false
	})

	// The old link is gone and the new one is not up.
	reach.Measure()
	if reach.CanBypass(addr(t, "198.51.100.7")) {
		t.Fatal("a probe through a dead link read as reachable")
	}

	reachable.Store(true)
	reach.Measure()
	if !reach.CanBypass(addr(t, "198.51.100.7")) {
		t.Error("a fresh measurement did not correct the stale reading")
	}
}

func TestAReadingOvertakenByALaterOneIsDropped(t *testing.T) {
	var clock atomic.Int64
	clock.Store(time.Now().UnixNano())
	var probes atomic.Int32
	oldStarted, releaseOld := make(chan struct{}), make(chan struct{})
	reach := NewReach([]netip.Addr{addr(t, "10.8.1.2")}, func() (bool, bool) {
		if probes.Add(1) == 1 {
			close(oldStarted)
			<-releaseOld
			return false, false
		}
		return true, true
	})
	reach.now = func() time.Time { return time.Unix(0, clock.Load()) }

	old := make(chan struct{})
	go func() {
		defer close(old)
		reach.Measure()
	}()
	<-oldStarted
	reach.Measure()
	taken := reach.taken.Load()
	clock.Add(int64(time.Second))
	close(releaseOld)
	<-old

	if !reach.CanBypass(addr(t, "198.51.100.7")) || !reach.CanBypass(addr(t, "2606:4700::1111")) {
		t.Error("the overtaken reading replaced the one taken after it")
	}
	if reach.taken.Load() != taken {
		t.Error("the overtaken reading restarted the clock")
	}
}

// waitFor polls until [reached] holds or fails the test after five seconds.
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
