package failover

import (
	"context"
	"errors"
	"slices"
	"sync"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"
)

func orderAt(clock *time.Time) *Order[string] {
	return &Order[string]{now: func() time.Time { return *clock }}
}

func TestNothingFailedKeepsTheGivenOrder(t *testing.T) {
	var order Order[string]

	if got, _ := order.Of([]string{"first", "second"}); !slices.Equal(got, []string{"first", "second"}) {
		t.Errorf("got %v, want the order given", got)
	}
}

func TestAFailedAddressIsAskedLastButStillAsked(t *testing.T) {
	clock := time.Unix(1_000, 0)
	order := orderAt(&clock)

	order.Failed(order.Generation(), "first")

	want := []string{"second", "third", "first"}
	if got, _ := order.Of([]string{"first", "second", "third"}); !slices.Equal(got, want) {
		t.Errorf("got %v, want %v", got, want)
	}
}

func TestFailedAddressesKeepTheirOrderBehindTheRest(t *testing.T) {
	clock := time.Unix(1_000, 0)
	order := orderAt(&clock)

	order.Failed(order.Generation(), "second")
	order.Failed(order.Generation(), "first")

	want := []string{"third", "first", "second"}
	if got, _ := order.Of([]string{"first", "second", "third"}); !slices.Equal(got, want) {
		t.Errorf("got %v, want %v", got, want)
	}
}

// A first address that came back is noticed only by asking it again.
func TestAFailedAddressGetsItsPlaceBackAfterTheHold(t *testing.T) {
	clock := time.Unix(1_000, 0)
	order := orderAt(&clock)
	order.Failed(order.Generation(), "first")

	clock = clock.Add(Hold - time.Second)
	if got, _ := order.Of([]string{"first", "second"}); got[0] != "second" {
		t.Fatalf("got %v before the hold ran out, want the first behind", got)
	}
	clock = clock.Add(time.Second)
	if got, _ := order.Of([]string{"first", "second"}); got[0] != "first" {
		t.Errorf("got %v once the hold ran out, want the first back in front", got)
	}
}

func TestAnAnswerGivesThePlaceBackAtOnce(t *testing.T) {
	clock := time.Unix(1_000, 0)
	order := orderAt(&clock)
	order.Failed(order.Generation(), "first")

	order.Answered(order.Generation(), "first")

	if got, _ := order.Of([]string{"first", "second"}); got[0] != "first" {
		t.Errorf("got %v, want the first in front", got)
	}
}

func TestResetForgetsEveryFailure(t *testing.T) {
	clock := time.Unix(1_000, 0)
	order := orderAt(&clock)
	order.Failed(order.Generation(), "first")

	order.Reset()

	if got, _ := order.Of([]string{"first", "second"}); got[0] != "first" {
		t.Errorf("got %v after a reset, want the first in front", got)
	}
}

func TestAFailureFromTheNetworkLeftDoesNotMoveTheNext(t *testing.T) {
	clock := time.Unix(1_000, 0)
	order := orderAt(&clock)
	before := order.Generation()

	order.Reset()
	order.Failed(before, "first")

	if got, _ := order.Of([]string{"first", "second"}); got[0] != "first" {
		t.Errorf("got %v, want the first in front", got)
	}
}

func TestAnAnswerFromTheNetworkLeftDoesNotLiftAFailureOnTheNext(t *testing.T) {
	clock := time.Unix(1_000, 0)
	order := orderAt(&clock)
	before := order.Generation()
	order.Reset()
	order.Failed(order.Generation(), "first")

	order.Answered(before, "first")

	if got, _ := order.Of([]string{"first", "second"}); got[0] != "second" {
		t.Errorf("got %v, want the first behind", got)
	}
}

// fakeResolvers answers by address: a name in [answers] answers after its delay,
// one in [refuses] fails at once, any other stays silent until the question is
// cancelled.
type fakeResolvers struct {
	answers map[string]time.Duration
	refuses map[string]bool

	mutex     sync.Mutex
	asked     []string
	cancelled []string
}

func (f *fakeResolvers) ask(ctx context.Context, address string) (string, error) {
	f.mutex.Lock()
	f.asked = append(f.asked, address)
	f.mutex.Unlock()
	if f.refuses[address] {
		return "", errors.New("refused")
	}
	delay, answers := f.answers[address]
	if !answers {
		delay = time.Hour
	}
	select {
	case <-time.After(delay):
		return address, nil
	case <-ctx.Done():
		f.mutex.Lock()
		f.cancelled = append(f.cancelled, address)
		f.mutex.Unlock()
		return "", ctx.Err()
	}
}

func (f *fakeResolvers) seen() (asked, cancelled []string) {
	f.mutex.Lock()
	defer f.mutex.Unlock()
	return slices.Clone(f.asked), slices.Clone(f.cancelled)
}

func TestAnAnswerWithinTheStaggerAsksNothingElse(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var order Order[string]
		resolvers := &fakeResolvers{answers: map[string]time.Duration{"first": 0, "second": 0}}

		answer, from, err := Ask(context.Background(), &order, []string{"first", "second"}, time.Hour, resolvers.ask)

		if err != nil || answer != "first" || from != "first" {
			t.Fatalf("got %q from %q, %v, want the first answer", answer, from, err)
		}
		if asked, _ := resolvers.seen(); !slices.Equal(asked, []string{"first"}) {
			t.Errorf("asked %v, want the first alone", asked)
		}
	})
}

func TestASilentFirstAddressCostsTheFirstQuestionOnlyTheStagger(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var order Order[string]
		resolvers := &fakeResolvers{answers: map[string]time.Duration{"second": 0}}
		const stagger = 50 * time.Millisecond

		started := time.Now()
		answer, from, err := Ask(context.Background(), &order, []string{"first", "second"}, stagger, resolvers.ask)

		if err != nil || answer != "second" || from != "second" {
			t.Fatalf("got %q from %q, %v, want the second answer", answer, from, err)
		}
		if elapsed := time.Since(started); elapsed > stagger {
			t.Errorf("the question took %v, past a stagger of %v", elapsed, stagger)
		}
		if got, _ := order.Of([]string{"first", "second"}); got[0] != "second" {
			t.Errorf("got %v, want the outrun first behind", got)
		}
	})
}

func TestAnOutrunAddressIsCancelled(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var order Order[string]
		resolvers := &fakeResolvers{answers: map[string]time.Duration{"second": 0}}

		if _, _, err := Ask(context.Background(), &order, []string{"first", "second"}, time.Millisecond, resolvers.ask); err != nil {
			t.Fatalf("got %v, want the second answer", err)
		}

		for deadline := time.Now().Add(time.Second); ; {
			if _, cancelled := resolvers.seen(); slices.Equal(cancelled, []string{"first"}) {
				break
			}
			if time.Now().After(deadline) {
				t.Fatal("the outrun first was never cancelled")
			}
			time.Sleep(5 * time.Millisecond)
		}
	})
}

func TestAFailureAsksTheNextAtOnce(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var order Order[string]
		resolvers := &fakeResolvers{
			answers: map[string]time.Duration{"second": 0},
			refuses: map[string]bool{"first": true},
		}

		started := time.Now()
		answer, from, err := Ask(context.Background(), &order, []string{"first", "second"}, time.Hour, resolvers.ask)

		if err != nil || answer != "second" || from != "second" {
			t.Fatalf("got %q from %q, %v, want the second answer", answer, from, err)
		}
		if elapsed := time.Since(started); elapsed > 0 {
			t.Errorf("the question took %v, waiting out the stagger after a failure", elapsed)
		}
	})
}

// The first answered after the second was asked: the second was not outrun but
// overtaken, and that says nothing against it.
func TestAnAddressAskedAfterTheOneThatAnsweredIsNotFailed(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var order Order[string]
		resolvers := &fakeResolvers{answers: map[string]time.Duration{"first": 50 * time.Millisecond}}

		answer, from, err := Ask(context.Background(), &order, []string{"first", "second", "third"}, 10*time.Millisecond, resolvers.ask)

		if err != nil || answer != "first" || from != "first" {
			t.Fatalf("got %q from %q, %v, want the first answer", answer, from, err)
		}
		if asked, _ := resolvers.seen(); len(asked) < 2 {
			t.Fatalf("asked %v, want the stagger to have asked the second too", asked)
		}
		want := []string{"first", "second", "third"}
		if got, _ := order.Of(want); !slices.Equal(got, want) {
			t.Errorf("got %v, want the order given", got)
		}
	})
}

func TestWhenEveryAddressFailsTheLastErrorIsReturned(t *testing.T) {
	var order Order[string]
	resolvers := &fakeResolvers{refuses: map[string]bool{"first": true, "second": true}}

	if _, _, err := Ask(context.Background(), &order, []string{"first", "second"}, time.Hour, resolvers.ask); err == nil {
		t.Fatal("every address failed, yet there was no error")
	}
	if asked, _ := resolvers.seen(); !slices.Equal(asked, []string{"first", "second"}) {
		t.Errorf("asked %v, want both in order", asked)
	}
}

func TestAQuestionGivenUpOnFailsNoAddress(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var order Order[string]
		resolvers := &fakeResolvers{}
		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Millisecond)
		defer cancel()

		if _, _, err := Ask(ctx, &order, []string{"first", "second"}, 10*time.Millisecond, resolvers.ask); err == nil {
			t.Fatal("a question given up on was answered")
		}
		want := []string{"first", "second"}
		if got, _ := order.Of(want); !slices.Equal(got, want) {
			t.Errorf("got %v, want the order given", got)
		}
	})
}

func TestAQuestionGivenUpOnReturnsThoughTheAddressIgnoresTheCancel(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var order Order[string]
		released := make(chan struct{})
		finished := make(chan struct{})
		deaf := func(context.Context, string) (string, error) {
			defer close(finished)
			<-released
			return "late", nil
		}
		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Millisecond)
		defer cancel()

		answered := make(chan error, 1)
		go func() {
			_, _, err := Ask(ctx, &order, []string{"first"}, time.Hour, deaf)
			answered <- err
		}()
		select {
		case err := <-answered:
			if !errors.Is(err, context.DeadlineExceeded) {
				t.Errorf("err = %v, want the deadline", err)
			}
		case <-time.After(time.Second):
			t.Fatal("the question outlived its deadline while the address held on")
		}
		close(released)
		<-finished
		if got, _ := order.Of([]string{"first", "second"}); !slices.Equal(got, []string{"first", "second"}) {
			t.Errorf("got %v, want the order given", got)
		}
	})
}

// An answer that arrives with the cancel neither answers the question nor lifts
// the failure of its address. Both are ready at once and select picks either, so
// the round is repeated.
func TestALateAnswerToAQuestionGivenUpOnLiftsNoFailure(t *testing.T) {
	for range 20 {
		clock := time.Unix(1_000, 0)
		var armed atomic.Bool
		held, resume := make(chan struct{}), make(chan struct{})
		order := &Order[string]{now: func() time.Time {
			if armed.CompareAndSwap(true, false) {
				close(held)
				<-resume
			}
			return clock
		}}
		order.Failed(order.Generation(), "late")

		lateAsked, released := make(chan struct{}), make(chan struct{})
		ask := func(_ context.Context, address string) (string, error) {
			if address == "late" {
				close(lateAsked)
				<-released
				return "late", nil
			}
			<-lateAsked
			armed.Store(true)
			return "", errors.New("refused")
		}
		ctx, cancel := context.WithCancel(context.Background())

		answered := make(chan error, 1)
		go func() {
			_, _, err := Ask(ctx, order, []string{"late", "refusing"}, time.Millisecond, ask)
			answered <- err
		}()
		<-held
		cancel()
		close(released)
		time.Sleep(5 * time.Millisecond)
		close(resume)

		if err := <-answered; !errors.Is(err, context.Canceled) {
			t.Fatalf("err = %v, want the cancel", err)
		}
		if got, _ := order.Of([]string{"late", "other"}); !slices.Equal(got, []string{"other", "late"}) {
			t.Fatalf("got %v, want the late address still behind", got)
		}
	}
}

func TestAQuestionAlreadyGivenUpOnAsksNobody(t *testing.T) {
	var order Order[string]
	resolvers := &fakeResolvers{answers: map[string]time.Duration{"first": 0}}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()

	if _, _, err := Ask(ctx, &order, []string{"first"}, time.Hour, resolvers.ask); !errors.Is(err, context.Canceled) {
		t.Errorf("err = %v, want the cancel", err)
	}
	if asked, _ := resolvers.seen(); len(asked) != 0 {
		t.Errorf("asked %v, want nobody", asked)
	}
}

func TestNoAddressIsAnError(t *testing.T) {
	var order Order[string]
	if _, _, err := Ask(context.Background(), &order, nil, time.Hour, (&fakeResolvers{}).ask); err == nil {
		t.Error("asking nobody was answered")
	}
}

func TestAQuestionOutlivingItsNetworkLeavesTheNextOrderAlone(t *testing.T) {
	var order Order[string]
	asked := make(chan struct{})
	released := make(chan struct{})
	late := func(context.Context, string) (string, error) {
		close(asked)
		<-released
		return "", errors.New("refused")
	}

	answered := make(chan error, 1)
	go func() {
		_, _, err := Ask(context.Background(), &order, []string{"first"}, time.Hour, late)
		answered <- err
	}()
	<-asked
	order.Reset()
	close(released)
	<-answered

	if got, _ := order.Of([]string{"first", "second"}); !slices.Equal(got, []string{"first", "second"}) {
		t.Errorf("got %v, want the order given", got)
	}
}
