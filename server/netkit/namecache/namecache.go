// Package namecache keeps what one UDP association learned about the names its
// datagrams go to, so that not every datagram of a stream asks the resolver again.
// The resolvers give an address without its TTL, hence [Kept]. A socket already open stays on the old address.
package namecache

import (
	"sync"
	"time"
)

const (
	// Kept is how long an answer stands in for the resolver.
	Kept = 60 * time.Second

	// FailedFor is how long a failure is believed, so a name that does not
	// resolve is not asked again for every datagram sent to it.
	FailedFor = 30 * time.Second

	// Most is how many names one association keeps.
	Most = 1024
)

// Cache is safe for concurrent use, its zero value is ready.
type Cache[V any] struct {
	now func() time.Time

	mutex   sync.Mutex
	entries map[string]entry[V]
}

type entry[V any] struct {
	value  V
	failed bool
	at     time.Time
}

func (e entry[V]) standsAt(now time.Time) bool {
	if e.failed {
		return now.Sub(e.at) < FailedFor
	}
	return now.Sub(e.at) < Kept
}

// Get answers a name still known: its value, or failed when it did not resolve
// a moment ago, with the value the failure was kept with. Neither means the
// resolver has to be asked.
func (c *Cache[V]) Get(name string) (value V, known bool, failed bool) {
	c.mutex.Lock()
	defer c.mutex.Unlock()
	found, ok := c.entries[name]
	if !ok || !found.standsAt(c.clock()) {
		return value, false, false
	}
	return found.value, !found.failed, found.failed
}

func (c *Cache[V]) Answered(name string, value V) { c.put(name, entry[V]{value: value}) }

// Failed keeps a failure with [value], by which a caller tells whose failure
// it is: one the policy of a moment ago saw need not hold for the next.
func (c *Cache[V]) Failed(name string, value V) { c.put(name, entry[V]{value: value, failed: true}) }

func (c *Cache[V]) put(name string, fresh entry[V]) {
	c.mutex.Lock()
	defer c.mutex.Unlock()
	fresh.at = c.clock()
	if c.entries == nil {
		c.entries = map[string]entry[V]{}
	}
	if _, replacing := c.entries[name]; !replacing && len(c.entries) >= Most {
		c.dropOldest()
	}
	c.entries[name] = fresh
}

// dropOldest makes room for one: clearing the whole map would send every name
// of a busy association to the resolver at once.
func (c *Cache[V]) dropOldest() {
	var oldest string
	var oldestAt time.Time
	for name, kept := range c.entries {
		if oldestAt.IsZero() || kept.at.Before(oldestAt) {
			oldest, oldestAt = name, kept.at
		}
	}
	delete(c.entries, oldest)
}

func (c *Cache[V]) clock() time.Time {
	if c.now != nil {
		return c.now()
	}
	return time.Now()
}
