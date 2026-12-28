package wgextras

import (
	"net/netip"
	"sync"
	"testing"
	"time"
)

// echoingSend answers every echo it is given, as a target inside the tunnel
// would, and remembers the sizes that left.
type echoingSend struct {
	generator *CoverGenerator
	answers   bool

	mutex sync.Mutex
	sizes []int
}

func (s *echoingSend) send(_ netip.Addr, size int, sequence uint16) bool {
	s.mutex.Lock()
	s.sizes = append(s.sizes, size)
	s.mutex.Unlock()
	if s.answers {
		go s.generator.Answered(sequence, size)
	}
	return true
}

func (s *echoingSend) count() int {
	s.mutex.Lock()
	defer s.mutex.Unlock()
	return len(s.sizes)
}

func eventually(t *testing.T, what string, done func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for !done() {
		if time.Now().After(deadline) {
			t.Fatalf("never: %s", what)
		}
		time.Sleep(5 * time.Millisecond)
	}
}

func coveringGenerator(t *testing.T, plan CoverPlan, answers bool) (*CoverGenerator, *echoingSend) {
	t.Helper()
	generator := NewCoverGenerator(plan)
	sender := &echoingSend{generator: generator, answers: answers}
	generator.Go(func() {
		generator.Cover(coverSource, []netip.Addr{coverGateway}, func() uint64 { return 0 }, sender.send, func(string) {})
	})
	t.Cleanup(func() { generator.Close(); generator.Wait(time.Second) })
	return generator, sender
}

func finishesWithin(t *testing.T, generator *CoverGenerator, limit time.Duration) {
	t.Helper()
	started := time.Now()
	generator.Wait(limit)
	select {
	case <-generator.finished:
	default:
		t.Fatalf("the generator was still running %v after it was closed", time.Since(started))
	}
}

func TestACoverGeneratorStopsWhileItLooksForATarget(t *testing.T) {
	generator, sender := coveringGenerator(t, coverPlan(), false)

	eventually(t, "the first probe", func() bool { return sender.count() > 0 })
	generator.Close()
	finishesWithin(t, generator, time.Second)
}

func TestACoverGeneratorStopsInTheMiddleOfAPause(t *testing.T) {
	plan := coverPlan()
	plan.MinPeriod, plan.MaxPeriod = time.Minute, time.Minute
	generator, _ := coveringGenerator(t, plan, true)

	eventually(t, "the target answered", func() bool { return generator.Answering() == CoverReachYes })
	generator.Close()
	generator.Close()
	finishesWithin(t, generator, time.Second)
}

func TestANewPlanWakesAGeneratorSleepingOutTheOldOne(t *testing.T) {
	slow := coverPlan()
	slow.MinPeriod, slow.MaxPeriod = time.Minute, time.Minute
	generator, sender := coveringGenerator(t, slow, true)
	eventually(t, "the target answered", func() bool { return generator.Answering() == CoverReachYes })
	before := sender.count()

	generator.SetPlan(coverPlan())

	eventually(t, "a packet on the new cadence", func() bool { return sender.count() > before+1 })
}

func TestATallyKeepsWhatAGeneratorSwitchedOffHadSpent(t *testing.T) {
	var tally CoverTally
	first, _ := coveringGenerator(t, coverPlan(), true)
	eventually(t, "cover went out", func() bool { return first.SentBytes() > CoverProbeSize })
	tally.Retire(first, time.Second)
	sent, received := tally.Spent(nil)
	if sent != first.SentBytes() || received != first.ReceivedBytes() {
		t.Fatalf("the tally holds %d/%d of the %d/%d spent", sent, received, first.SentBytes(), first.ReceivedBytes())
	}

	second, _ := coveringGenerator(t, coverPlan(), true)
	eventually(t, "cover went out again", func() bool { return second.SentBytes() > 0 })
	again, _ := tally.Spent(second)
	if again <= sent {
		t.Fatalf("the session spent %d, under the %d of the first generator", again, sent)
	}

	tally.Reset()
	if sent, received := tally.Spent(nil); sent != 0 || received != 0 {
		t.Fatalf("a reset tally still holds %d/%d", sent, received)
	}
}
