package xrayprobe

import (
	"context"
	"sync"
)

// Cancels hands out numbers for probes another thread may end. The number
// exists before its probe starts, so a cancel cannot come too early. A cancel
// forgets the number, so one that comes too late leaves nothing behind.
type Cancels struct {
	mu      sync.Mutex
	last    int64
	waiting map[int64]struct{}
	running map[int64]context.CancelFunc
}

// Open is the number of a probe not started yet.
func (c *Cancels) Open() int64 {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.last++
	if c.waiting == nil {
		c.waiting = map[int64]struct{}{}
		c.running = map[int64]context.CancelFunc{}
	}
	c.waiting[c.last] = struct{}{}
	return c.last
}

// Start is the context the probe [id] runs under and what forgets it once the
// probe is over. A number cancelled, started already or never opened gets a
// context that has ended.
func (c *Cancels) Start(id int64) (context.Context, func()) {
	ctx, cancel := context.WithCancel(context.Background())
	c.mu.Lock()
	defer c.mu.Unlock()
	if _, open := c.waiting[id]; !open {
		cancel()
		return ctx, func() {}
	}
	delete(c.waiting, id)
	c.running[id] = cancel
	return ctx, func() {
		cancel()
		c.mu.Lock()
		defer c.mu.Unlock()
		delete(c.running, id)
	}
}

// Cancel ends the probe [id] wherever it is, and does nothing to one that is
// over or unknown.
func (c *Cancels) Cancel(id int64) {
	c.mu.Lock()
	cancel := c.running[id]
	delete(c.waiting, id)
	delete(c.running, id)
	c.mu.Unlock()
	if cancel != nil {
		cancel()
	}
}

// held is how many numbers are opened and not yet forgotten.
func (c *Cancels) held() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	return len(c.waiting) + len(c.running)
}
