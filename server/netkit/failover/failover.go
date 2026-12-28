// Package failover orders the addresses of one resolver so that an address
// which has just failed is asked last, as a dead first address costs every query its whole timeout.
// A failed address is never dropped, and after [Hold] it gets its place back.
package failover

import (
	"context"
	"errors"
	"sync"
	"time"
)

// Hold is how long a failed address stays behind the others.
const Hold = 30 * time.Second

// Stagger is how long an address has to answer before the next one is asked as
// well: past a round trip through a tunnel and a first TLS handshake.
const Stagger = time.Second

var errNoAddress = errors.New("failover: no address to ask")

// Generation names the network an [Order] learns on. [Order.Reset] starts the
// next, and an outcome learned on an earlier one is dropped.
type Generation uint64

// Order is safe for concurrent use, its zero value is ready.
type Order[K comparable] struct {
	now func() time.Time

	mutex      sync.Mutex
	failed     map[K]time.Time
	generation Generation
}

// Generation is the network the order learns on now.
func (o *Order[K]) Generation() Generation {
	o.mutex.Lock()
	defer o.mutex.Unlock()
	return o.generation
}

// Of answers [addresses] with the ones that failed within [Hold] moved to the
// end, both parts in the order they were given in, and the generation that
// order belongs to.
func (o *Order[K]) Of(addresses []K) ([]K, Generation) {
	o.mutex.Lock()
	defer o.mutex.Unlock()
	if len(o.failed) == 0 {
		return addresses, o.generation
	}
	now := o.clock()
	ahead := make([]K, 0, len(addresses))
	var behind []K
	for _, address := range addresses {
		if at, failed := o.failed[address]; failed {
			if now.Sub(at) < Hold {
				behind = append(behind, address)
				continue
			}
			delete(o.failed, address)
		}
		ahead = append(ahead, address)
	}
	return append(ahead, behind...), o.generation
}

// Failed puts [address] behind the others for [Hold], unless it failed on a
// network the order has since left.
func (o *Order[K]) Failed(on Generation, address K) {
	o.mutex.Lock()
	defer o.mutex.Unlock()
	if on != o.generation {
		return
	}
	if o.failed == nil {
		o.failed = map[K]time.Time{}
	}
	o.failed[address] = o.clock()
}

// Answered gives [address] its place back at once, unless it answered on a
// network the order has since left.
func (o *Order[K]) Answered(on Generation, address K) {
	o.mutex.Lock()
	defer o.mutex.Unlock()
	if on == o.generation {
		delete(o.failed, address)
	}
}

// Reset forgets every failure, as what failed on one network says nothing about the next.
func (o *Order[K]) Reset() {
	o.mutex.Lock()
	defer o.mutex.Unlock()
	o.failed = nil
	o.generation++
}

func (o *Order[K]) clock() time.Time {
	if o.now != nil {
		return o.now()
	}
	return time.Now()
}

// Ask puts one question to [addresses] in the order [o] gives, asking the next one as well when every one in flight
// has failed or none answered within [stagger], and returns the first answer. An address outrun by a later one counts
// as failed. An outrun [ask] may still run, so what it reads must outlive the call.
func Ask[K comparable, A any](
	ctx context.Context,
	o *Order[K],
	addresses []K,
	stagger time.Duration,
	ask func(context.Context, K) (A, error),
) (A, K, error) {
	return AskOn(ctx, o, o.Generation(), addresses, stagger, ask)
}

// AskOn is [Ask] for a caller that took [on] together with the addresses and
// the way to them, so that what it learns lands on that network or nowhere.
func AskOn[K comparable, A any](
	ctx context.Context,
	o *Order[K],
	on Generation,
	addresses []K,
	stagger time.Duration,
	ask func(context.Context, K) (A, error),
) (A, K, error) {
	var none A
	var nobody K
	ordered, _ := o.Of(addresses)
	if len(ordered) == 0 {
		return none, nobody, errNoAddress
	}
	if err := ctx.Err(); err != nil {
		return none, nobody, err
	}
	attempts, cancel := context.WithCancel(ctx)
	defer cancel()

	type outcome struct {
		index  int
		answer A
		err    error
	}
	outcomes := make(chan outcome, len(ordered))
	finished := make([]bool, len(ordered))
	started, inFlight := 0, 0
	timer := time.NewTimer(stagger)
	defer timer.Stop()
	next := func() {
		index := started
		started++
		inFlight++
		go func() {
			answer, err := ask(attempts, ordered[index])
			outcomes <- outcome{index, answer, err}
		}()
		timer.Reset(stagger)
	}

	next()
	var lastErr error
	for {
		select {
		case <-ctx.Done():
			return none, nobody, ctx.Err()
		case <-timer.C:
			if started < len(ordered) && ctx.Err() == nil {
				next()
			}
		case result := <-outcomes:
			inFlight--
			finished[result.index] = true
			// A question the caller gave up on says nothing of the address, even if an answer arrived with the cancel.
			if err := ctx.Err(); err != nil {
				return none, nobody, err
			}
			if result.err == nil {
				o.Answered(on, ordered[result.index])
				for index := range result.index {
					if !finished[index] {
						o.Failed(on, ordered[index])
					}
				}
				return result.answer, ordered[result.index], nil
			}
			lastErr = result.err
			o.Failed(on, ordered[result.index])
			if started < len(ordered) {
				next()
			} else if inFlight == 0 {
				return none, nobody, lastErr
			}
		}
	}
}
