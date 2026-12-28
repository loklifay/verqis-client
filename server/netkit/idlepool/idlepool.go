// Package idlepool keeps connections to an encrypted resolver between queries. A resolver closes one it has not
// heard on, so how long they wait is bounded, and how many wait per resolver. A network change moves a generation,
// so a connection dialled on the old network is closed on its way back.
package idlepool

import (
	"context"
	"io"
	"sync"
	"time"
)

// Pool is safe for concurrent use, its zero value keeps nothing.
type Pool[K comparable, C io.Closer] struct {
	// Idle is how long a given-back connection may wait. RFC 7858 leaves it to
	// the server, and the common ones close within tens of seconds.
	Idle time.Duration

	// Most is how many connections wait per key.
	Most int

	now func() time.Time

	mutex      sync.Mutex
	idle       map[K][]waiting[C]
	generation uint64
	closed     bool

	// sweep closes what waited past [Pool.Idle] with no query to take it and what reuse from the queue top leaves below.
	sweep *sweep
}

// sweep tells one armed timer from another.
type sweep struct {
	timer *time.Timer
}

type waiting[C io.Closer] struct {
	connection C
	until      time.Time
}

// Generation is what [Pool.Take] hands out and [Pool.Give] checks.
type Generation uint64

// Take answers the most recently given connection that has not waited past
// [Pool.Idle], and the generation it belongs to. With nothing waiting it still
// answers the generation: a dial made after it belongs to that one too.
func (p *Pool[K, C]) Take(key K) (C, bool, Generation) {
	var expired []C
	defer closeAll(&expired)

	p.mutex.Lock()
	defer p.mutex.Unlock()
	now := p.clock()
	queue := p.idle[key]
	for len(queue) > 0 {
		last := queue[len(queue)-1]
		queue = queue[:len(queue)-1]
		if now.After(last.until) {
			expired = append(expired, last.connection)
			continue
		}
		p.idle[key] = queue
		return last.connection, true, Generation(p.generation)
	}
	delete(p.idle, key)
	var none C
	return none, false, Generation(p.generation)
}

// Give keeps a connection that answered, or closes it: when the generation has
// moved, the pool is closed, or [Pool.Most] already wait.
func (p *Pool[K, C]) Give(key K, connection C, generation Generation) {
	p.mutex.Lock()
	kept := !p.closed && uint64(generation) == p.generation && len(p.idle[key]) < p.Most
	if kept {
		if p.idle == nil {
			p.idle = map[K][]waiting[C]{}
		}
		p.idle[key] = append(p.idle[key], waiting[C]{connection, p.clock().Add(p.Idle)})
		if p.sweep == nil {
			p.sweepAfterLocked(p.Idle)
		}
	}
	p.mutex.Unlock()
	if !kept {
		_ = connection.Close()
	}
}

// sweepAfterLocked hands the timer its own sweep: one that fired while a reset
// replaced it finds another in [Pool.sweep] and leaves that one be.
func (p *Pool[K, C]) sweepAfterLocked(wait time.Duration) {
	armed := &sweep{}
	armed.timer = time.AfterFunc(wait, func() { p.expire(armed) })
	p.sweep = armed
}

// expire closes every connection past its time and waits for the next.
func (p *Pool[K, C]) expire(fired *sweep) {
	var expired []C
	defer closeAll(&expired)

	p.mutex.Lock()
	defer p.mutex.Unlock()
	if p.sweep != fired {
		return
	}
	p.sweep = nil
	now := p.clock()
	var next time.Time
	for key, queue := range p.idle {
		kept := queue[:0]
		for _, held := range queue {
			if now.After(held.until) {
				expired = append(expired, held.connection)
				continue
			}
			kept = append(kept, held)
			if next.IsZero() || held.until.Before(next) {
				next = held.until
			}
		}
		if len(kept) == 0 {
			delete(p.idle, key)
		} else {
			p.idle[key] = kept
		}
	}
	if !next.IsZero() {
		p.sweepAfterLocked(next.Sub(now) + time.Millisecond)
	}
}

// Exchange asks [ask] over a kept connection to [key], or over one [dial] opens
// when none waits or the kept one failed: one the far end closed fails like a resolver that stopped
// answering, and only a fresh one tells the two apart. An answered connection is given back, a failed one closed.
func Exchange[K comparable, C io.Closer, R any](
	ctx context.Context,
	pool *Pool[K, C],
	key K,
	dial func(context.Context) (C, error),
	ask func(C) (R, error),
) (R, error) {
	connection, kept, generation := pool.Take(key)
	if kept {
		answer, err := ask(connection)
		if err == nil {
			pool.Give(key, connection, generation)
			return answer, nil
		}
		_ = connection.Close()
		if ctx.Err() != nil {
			return answer, ctx.Err()
		}
	}
	connection, err := dial(ctx)
	if err != nil {
		var none R
		return none, err
	}
	answer, err := ask(connection)
	if err != nil {
		_ = connection.Close()
		return answer, err
	}
	pool.Give(key, connection, generation)
	return answer, nil
}

// Reset closes everything waiting and moves the generation.
func (p *Pool[K, C]) Reset() { p.drain(false) }

// Close is [Pool.Reset] for good: what is given back afterwards is closed.
func (p *Pool[K, C]) Close() { p.drain(true) }

// drain marks the pool closed under the same lock it empties it under: a
// connection given back while the old ones close would otherwise stay.
func (p *Pool[K, C]) drain(closing bool) {
	var dropped []C
	defer closeAll(&dropped)

	p.mutex.Lock()
	defer p.mutex.Unlock()
	for _, queue := range p.idle {
		for _, held := range queue {
			dropped = append(dropped, held.connection)
		}
	}
	p.idle = nil
	p.generation++
	if p.sweep != nil {
		p.sweep.timer.Stop()
		p.sweep = nil
	}
	if closing {
		p.closed = true
	}
}

func (p *Pool[K, C]) clock() time.Time {
	if p.now != nil {
		return p.now()
	}
	return time.Now()
}

// closeAll runs outside the lock: closing a TLS connection writes an alert, and
// a peer that stopped reading would hold every other query up behind it.
func closeAll[C io.Closer](connections *[]C) {
	for _, connection := range *connections {
		_ = connection.Close()
	}
}
