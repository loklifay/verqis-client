package relay

import (
	"testing"
	"time"
)

func TestTheDeadlineMovesOncePerQuarterAndNeverFallsShort(t *testing.T) {
	var set []time.Time
	clock := time.Unix(1_000, 0)
	deadline := NewDeadline(func(at time.Time) error {
		set = append(set, at)
		return nil
	}, time.Minute)
	deadline.now = func() time.Time { return clock }

	for range 15 {
		if err := deadline.Extend(); err != nil {
			t.Fatal(err)
		}
		if last := set[len(set)-1]; last.Before(clock.Add(time.Minute)) {
			t.Fatalf("at %v the deadline is %v, sooner than a minute away", clock, last)
		}
		clock = clock.Add(time.Second)
	}
	if len(set) != 1 {
		t.Errorf("the deadline was set %d times in fifteen seconds", len(set))
	}

	clock = time.Unix(1_000, 0).Add(15 * time.Second)
	if err := deadline.Extend(); err != nil {
		t.Fatal(err)
	}
	if len(set) != 2 {
		t.Errorf("the deadline did not move after a quarter of the timeout")
	}
}
