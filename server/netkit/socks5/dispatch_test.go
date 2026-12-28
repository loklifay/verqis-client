package socks5

import (
	"context"
	"errors"
	"fmt"
	"net/netip"
	"sync"
	"testing"
	"time"
)

// destinations stands in for one side: [ready] are known at once, [refused]
// are dropped, and every other one waits for its gate in Prepare.
type destinations struct {
	mutex    sync.Mutex
	ready    map[Target]bool
	refused  map[Target]bool
	failing  map[string]bool
	gates    map[string]chan struct{}
	prepared []Target
	sent     []string
	arrived  chan string
}

func newDestinations() *destinations {
	return &destinations{
		ready:   map[Target]bool{},
		refused: map[Target]bool{},
		failing: map[string]bool{},
		gates:   map[string]chan struct{}{},
		arrived: make(chan string, 256),
	}
}

func (d *destinations) gate(name string) chan struct{} {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	gate, open := d.gates[name]
	if !open {
		gate = make(chan struct{})
		d.gates[name] = gate
	}
	return gate
}

func (d *destinations) dispatcher(ctx context.Context) *Dispatcher[Target] {
	return d.grouped(ctx, ByName)
}

func (d *destinations) grouped(ctx context.Context, grouping Grouping) *Dispatcher[Target] {
	return NewDispatcher(ctx, grouping,
		func(where Target) (Target, Readiness) {
			d.mutex.Lock()
			defer d.mutex.Unlock()
			switch {
			case d.refused[where]:
				return Target{}, Refused
			case d.ready[where]:
				return where, Ready
			}
			return Target{}, Unknown
		},
		func(ctx context.Context, where Target) (Target, error) {
			select {
			case <-d.gate(where.Name):
			case <-ctx.Done():
				return Target{}, ctx.Err()
			}
			d.mutex.Lock()
			defer d.mutex.Unlock()
			d.prepared = append(d.prepared, where)
			if d.failing[where.Name] {
				return Target{}, errors.New("no such name")
			}
			d.ready[where] = true
			return where, nil
		},
		func(where Target, _ Target, body []byte) {
			d.mutex.Lock()
			d.sent = append(d.sent, string(body))
			d.mutex.Unlock()
			d.arrived <- string(body)
		})
}

func (d *destinations) expect(t *testing.T, bodies ...string) {
	t.Helper()
	for _, want := range bodies {
		select {
		case got := <-d.arrived:
			if got != want {
				t.Fatalf("sent %q, want %q", got, want)
			}
		case <-time.After(5 * time.Second):
			t.Fatalf("%q was never sent", want)
		}
	}
}

func (d *destinations) expectNothing(t *testing.T) {
	t.Helper()
	select {
	case got := <-d.arrived:
		t.Errorf("%q was sent", got)
	case <-time.After(100 * time.Millisecond):
	}
}

var (
	known   = Target{Address: netip.MustParseAddr("192.0.2.1"), Port: 6881}
	tracker = Target{Name: "tracker.example", Port: 6969}
)

func TestADestinationBeingResolvedHoldsUpNobodyElse(t *testing.T) {
	side := newDestinations()
	side.ready[known] = true
	dispatcher := side.dispatcher(t.Context())

	dispatcher.Forward(tracker, []byte("announce"))
	dispatcher.Forward(known, []byte("peer"))

	side.expect(t, "peer")
	close(side.gate(tracker.Name))
	side.expect(t, "announce")
}

func TestDatagramsToADestinationBeingResolvedKeepTheirOrder(t *testing.T) {
	side := newDestinations()
	dispatcher := side.dispatcher(t.Context())

	for index := range 5 {
		dispatcher.Forward(tracker, fmt.Appendf(nil, "%d", index))
	}
	close(side.gate(tracker.Name))
	side.expect(t, "0", "1", "2", "3", "4")
	dispatcher.Forward(tracker, []byte("5"))
	side.expect(t, "5")
}

func TestOneNameIsPreparedOnceForAllItsDatagrams(t *testing.T) {
	side := newDestinations()
	dispatcher := side.dispatcher(t.Context())
	otherPort := Target{Name: tracker.Name, Port: 80}

	dispatcher.Forward(tracker, []byte("a"))
	dispatcher.Forward(otherPort, []byte("b"))
	dispatcher.Forward(tracker, []byte("c"))
	close(side.gate(tracker.Name))
	side.expect(t, "a", "b", "c")

	side.mutex.Lock()
	defer side.mutex.Unlock()
	if len(side.prepared) != 2 {
		t.Errorf("prepared %v, want each port of the name once", side.prepared)
	}
}

func TestAPortBeingPreparedHoldsUpNoOtherPortOfItsNameWhereTheyAreApart(t *testing.T) {
	side := newDestinations()
	otherPort := Target{Name: tracker.Name, Port: 80}
	side.ready[otherPort] = true
	dispatcher := side.grouped(t.Context(), ByNameAndPort)

	dispatcher.Forward(tracker, []byte("a"))
	dispatcher.Forward(tracker, []byte("b"))
	for index := range QueuedMost + 8 {
		dispatcher.Forward(otherPort, fmt.Appendf(nil, "%d", index))
		side.expect(t, fmt.Sprint(index))
	}
	close(side.gate(tracker.Name))
	side.expect(t, "a", "b")
}

func TestAWaitingQueueStopsAtItsLimit(t *testing.T) {
	side := newDestinations()
	dispatcher := side.dispatcher(t.Context())

	for index := range QueuedMost + 5 {
		dispatcher.Forward(tracker, fmt.Appendf(nil, "%d", index))
	}
	close(side.gate(tracker.Name))
	for index := range QueuedMost {
		side.expect(t, fmt.Sprint(index))
	}
	side.expectNothing(t)
}

func TestNewDestinationsPastTheLimitAreDropped(t *testing.T) {
	side := newDestinations()
	side.ready[known] = true
	dispatcher := side.dispatcher(t.Context())

	for index := range PreparingMost + 1 {
		dispatcher.Forward(Target{Name: fmt.Sprintf("n%d.example", index), Port: 53}, fmt.Appendf(nil, "n%d", index))
	}
	dispatcher.Forward(known, []byte("peer"))
	side.expect(t, "peer")
	for index := range PreparingMost + 1 {
		close(side.gate(fmt.Sprintf("n%d.example", index)))
	}

	got := map[string]bool{}
	for range PreparingMost {
		got[<-side.arrived] = true
	}
	side.expectNothing(t)
	if got[fmt.Sprintf("n%d", PreparingMost)] {
		t.Error("a destination past the limit was made ready")
	}
}

func TestAFailedPreparationDropsWhatWaited(t *testing.T) {
	side := newDestinations()
	side.failing[tracker.Name] = true
	dispatcher := side.dispatcher(t.Context())

	dispatcher.Forward(tracker, []byte("a"))
	dispatcher.Forward(tracker, []byte("b"))
	close(side.gate(tracker.Name))
	side.expectNothing(t)

	side.mutex.Lock()
	defer side.mutex.Unlock()
	if len(side.prepared) != 1 {
		t.Errorf("prepared %d times, want the failure believed for the rest", len(side.prepared))
	}
}

func TestARefusedDestinationIsNotPrepared(t *testing.T) {
	side := newDestinations()
	side.refused[tracker] = true
	dispatcher := side.dispatcher(t.Context())

	dispatcher.Forward(tracker, []byte("a"))
	close(side.gate(tracker.Name))
	side.expectNothing(t)

	side.mutex.Lock()
	defer side.mutex.Unlock()
	if len(side.prepared) != 0 {
		t.Error("a refused destination was prepared")
	}
}

func TestTheEndOfTheAssociationDropsWhatWaits(t *testing.T) {
	side := newDestinations()
	ctx, cancel := context.WithCancel(t.Context())
	dispatcher := side.dispatcher(ctx)

	dispatcher.Forward(tracker, []byte("a"))
	cancel()
	side.expectNothing(t)

	deadline := time.Now().Add(5 * time.Second)
	for {
		dispatcher.mutex.Lock()
		preparing := dispatcher.preparing
		dispatcher.mutex.Unlock()
		if preparing == 0 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("a preparation outlived its association")
		}
		time.Sleep(10 * time.Millisecond)
	}
	dispatcher.Forward(tracker, []byte("b"))
	side.expectNothing(t)
}

func TestAKnownDestinationIsSentWithoutAllocating(t *testing.T) {
	side := newDestinations()
	side.ready[known] = true
	dispatcher := NewDispatcher(t.Context(), ByNameAndPort,
		func(Target) (int, Readiness) { return 1, Ready },
		func(context.Context, Target) (int, error) { return 0, nil },
		func(int, Target, []byte) {})
	body := []byte("peer")

	if allocations := testing.AllocsPerRun(100, func() { dispatcher.Forward(known, body) }); allocations != 0 {
		t.Errorf("%v allocations per datagram to a known destination", allocations)
	}
}
