package idlepool

import (
	"context"
	"io"
	"sync/atomic"
	"testing"
	"time"
)

type connection struct {
	name   string
	closed bool
}

func (c *connection) Close() error {
	c.closed = true
	return nil
}

func poolAt(clock *time.Time) *Pool[string, *connection] {
	return &Pool[string, *connection]{
		Idle: 30 * time.Second,
		Most: 2,
		now:  func() time.Time { return *clock },
	}
}

func TestTheMostRecentlyGivenIsTakenFirst(t *testing.T) {
	clock := time.Unix(1_000, 0)
	pool := poolAt(&clock)
	_, _, generation := pool.Take("resolver")
	first, second := &connection{name: "first"}, &connection{name: "second"}
	pool.Give("resolver", first, generation)
	pool.Give("resolver", second, generation)

	taken, ok, _ := pool.Take("resolver")
	if !ok || taken != second {
		t.Errorf("took %v, want the second", taken)
	}
	if _, ok, _ = pool.Take("elsewhere"); ok {
		t.Error("another key was answered from this one's connections")
	}
}

// A resolver closes an idle connection, and a query sent on one waits out its
// whole timeout.
func TestAConnectionThatWaitedTooLongIsClosedRatherThanTaken(t *testing.T) {
	clock := time.Unix(1_000, 0)
	pool := poolAt(&clock)
	_, _, generation := pool.Take("resolver")
	stale, fresh := &connection{name: "stale"}, &connection{name: "fresh"}
	pool.Give("resolver", stale, generation)
	clock = clock.Add(20 * time.Second)
	pool.Give("resolver", fresh, generation)
	clock = clock.Add(15 * time.Second)

	taken, ok, _ := pool.Take("resolver")
	if !ok || taken != fresh {
		t.Fatalf("took %v, want the one still within its idle time", taken)
	}
	pool.Give("resolver", fresh, generation)
	clock = clock.Add(31 * time.Second)
	if taken, ok, _ = pool.Take("resolver"); ok {
		t.Errorf("took %v after it waited past the idle time", taken)
	}
	if !stale.closed || !fresh.closed {
		t.Errorf("expired connections left open: stale %v, fresh %v", stale.closed, fresh.closed)
	}
}

func TestPastTheBoundAGivenConnectionIsClosed(t *testing.T) {
	clock := time.Unix(1_000, 0)
	pool := poolAt(&clock)
	_, _, generation := pool.Take("resolver")
	all := []*connection{{name: "1"}, {name: "2"}, {name: "3"}}
	for _, each := range all {
		pool.Give("resolver", each, generation)
	}
	if all[0].closed || all[1].closed || !all[2].closed {
		t.Errorf("closed %v %v %v, want only the third", all[0].closed, all[1].closed, all[2].closed)
	}
}

// A query that started before the network changed hands its connection back
// after: kept, it would answer the next query by the old network.
func TestAConnectionOfAnEarlierGenerationIsClosedOnItsWayBack(t *testing.T) {
	clock := time.Unix(1_000, 0)
	pool := poolAt(&clock)
	_, _, before := pool.Take("resolver")
	waitingThrough := &connection{name: "waiting"}
	pool.Give("resolver", waitingThrough, before)
	inFlight := &connection{name: "in flight"}

	pool.Reset()
	pool.Give("resolver", inFlight, before)

	if !waitingThrough.closed || !inFlight.closed {
		t.Errorf("left open across the change: waiting %v, in flight %v", waitingThrough.closed, inFlight.closed)
	}
	_, _, after := pool.Take("resolver")
	kept := &connection{name: "new"}
	pool.Give("resolver", kept, after)
	if taken, ok, _ := pool.Take("resolver"); !ok || taken != kept {
		t.Errorf("a connection of the new generation was not kept")
	}
}

func TestNothingIsKeptOnceThePoolIsClosed(t *testing.T) {
	clock := time.Unix(1_000, 0)
	pool := poolAt(&clock)
	pool.Close()
	_, _, generation := pool.Take("resolver")
	late := &connection{name: "late"}
	pool.Give("resolver", late, generation)
	if !late.closed {
		t.Error("a connection given back after Close was kept")
	}
}

// heldClose stays in Close until released, as a TLS alert to a peer that stopped
// reading does.
type heldClose struct {
	entered chan struct{}
	release chan struct{}
}

func (h *heldClose) Close() error {
	close(h.entered)
	<-h.release
	return nil
}

func TestAConnectionGivenWhileThePoolClosesIsClosedToo(t *testing.T) {
	pool := &Pool[string, io.Closer]{Idle: time.Minute, Most: 2}
	_, _, generation := pool.Take("resolver")
	stuck := &heldClose{entered: make(chan struct{}), release: make(chan struct{})}
	pool.Give("resolver", stuck, generation)
	closed := make(chan struct{})
	go func() {
		pool.Close()
		close(closed)
	}()
	<-stuck.entered

	_, _, later := pool.Take("resolver")
	late := &connection{name: "late"}
	pool.Give("resolver", late, later)
	close(stuck.release)
	<-closed

	if !late.closed {
		t.Error("a connection given back while the pool closed was kept by a closed pool")
	}
}

// dialing hands out fresh connections and remembers them.
type dialing struct {
	opened []*connection
	err    error
}

func (d *dialing) dial(context.Context) (*connection, error) {
	if d.err != nil {
		return nil, d.err
	}
	fresh := &connection{name: "fresh"}
	d.opened = append(d.opened, fresh)
	return fresh, nil
}

func answering(c *connection) (string, error) { return c.name, nil }

func TestAnExchangeAsksOverAKeptConnectionAndKeepsIt(t *testing.T) {
	clock := time.Unix(1_000, 0)
	pool := poolAt(&clock)
	_, _, generation := pool.Take("resolver")
	kept := &connection{name: "kept"}
	pool.Give("resolver", kept, generation)
	var dialer dialing

	answer, err := Exchange(context.Background(), pool, "resolver", dialer.dial, answering)

	if err != nil || answer != "kept" {
		t.Fatalf("answered %q, %v, want the kept connection", answer, err)
	}
	if len(dialer.opened) != 0 {
		t.Error("a fresh connection was dialled beside a kept one that answered")
	}
	if again, ok, _ := pool.Take("resolver"); !ok || again != kept {
		t.Error("the connection that answered was not kept")
	}
}

func TestAKeptConnectionThatFailsGivesWayToAFreshOne(t *testing.T) {
	clock := time.Unix(1_000, 0)
	pool := poolAt(&clock)
	_, _, generation := pool.Take("resolver")
	stale := &connection{name: "stale"}
	pool.Give("resolver", stale, generation)
	var dialer dialing
	ask := func(c *connection) (string, error) {
		if c == stale {
			return "", io.EOF
		}
		return c.name, nil
	}

	answer, err := Exchange(context.Background(), pool, "resolver", dialer.dial, ask)

	if err != nil || answer != "fresh" {
		t.Fatalf("answered %q, %v, want the fresh connection", answer, err)
	}
	if !stale.closed {
		t.Error("the connection that failed was not closed")
	}
	if kept, ok, _ := pool.Take("resolver"); !ok || kept != dialer.opened[0] {
		t.Error("the fresh connection that answered was not kept")
	}
}

func TestACancelledQuestionDialsNothingAfterTheKeptOneFailed(t *testing.T) {
	clock := time.Unix(1_000, 0)
	pool := poolAt(&clock)
	_, _, generation := pool.Take("resolver")
	pool.Give("resolver", &connection{name: "stale"}, generation)
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	var dialer dialing

	_, err := Exchange(ctx, pool, "resolver", dialer.dial,
		func(*connection) (string, error) { return "", io.EOF })

	if err == nil {
		t.Fatal("a cancelled question was answered")
	}
	if len(dialer.opened) != 0 {
		t.Error("a cancelled question dialled a fresh connection")
	}
}

func TestAFreshConnectionThatFailsIsClosedRatherThanKept(t *testing.T) {
	clock := time.Unix(1_000, 0)
	pool := poolAt(&clock)
	var dialer dialing

	_, err := Exchange(context.Background(), pool, "resolver", dialer.dial,
		func(*connection) (string, error) { return "", io.EOF })

	if err == nil {
		t.Fatal("a failed question was answered")
	}
	if !dialer.opened[0].closed {
		t.Error("the fresh connection that failed was not closed")
	}
	if _, ok, _ := pool.Take("resolver"); ok {
		t.Error("a connection that failed was kept")
	}
}

type sweptConnection struct{ closed atomic.Bool }

func (c *sweptConnection) Close() error {
	c.closed.Store(true)
	return nil
}

// A socket left open after the last query holds one at the resolver too.
func TestAConnectionNobodyTakesIsClosedOnceItsTimeIsUp(t *testing.T) {
	pool := &Pool[string, *sweptConnection]{Idle: 20 * time.Millisecond, Most: 2}
	t.Cleanup(pool.Close)
	_, _, generation := pool.Take("resolver")
	last := &sweptConnection{}
	pool.Give("resolver", last, generation)

	deadline := time.Now().Add(5 * time.Second)
	for !last.closed.Load() {
		if time.Now().After(deadline) {
			t.Fatal("the connection outlived its idle time with no query to take it")
		}
		time.Sleep(5 * time.Millisecond)
	}
}

func TestAConnectionReusedFromTheTopLeavesNoExpiredOneBelow(t *testing.T) {
	clock := time.Unix(1_000, 0)
	pool := poolAt(&clock)
	_, _, generation := pool.Take("resolver")
	below, top := &connection{name: "below"}, &connection{name: "top"}
	pool.Give("resolver", below, generation)
	clock = clock.Add(20 * time.Second)
	pool.Give("resolver", top, generation)
	clock = clock.Add(5 * time.Second)
	taken, _, generation := pool.Take("resolver")
	pool.Give("resolver", taken, generation)

	clock = clock.Add(6 * time.Second)
	pool.expire(pool.sweep)

	if !below.closed || top.closed {
		t.Errorf("after the sweep below is closed %v and top %v, want only below", below.closed, top.closed)
	}
}

func TestASweepThatFiredBeforeAResetLeavesTheNextOneAlone(t *testing.T) {
	clock := time.Unix(1_000, 0)
	pool := poolAt(&clock)
	t.Cleanup(pool.Close)
	_, _, generation := pool.Take("resolver")
	pool.Give("resolver", &connection{name: "before"}, generation)
	stale := pool.sweep

	pool.Reset()
	_, _, generation = pool.Take("resolver")
	pool.Give("resolver", &connection{name: "after"}, generation)
	next := pool.sweep
	pool.expire(stale)

	if pool.sweep != next {
		t.Error("a sweep of the reset pool scheduled another beside the one standing")
	}
}
