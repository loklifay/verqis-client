package router

import (
	"net/netip"
	"slices"
	"sync"
	"time"
)

// Conntrack remembers where a flow was sent.
//
// The decision is made once, on the first packet, and later packets cost only a
// map lookup, so the classifier stays off the data path.
type Conntrack struct {
	limit  int
	idle   time.Duration
	memory time.Duration
	now    func() time.Time

	mutex   sync.Mutex
	flows   map[Flow]*record
	targets map[netip.Addr]*record
}

type record struct {
	direction Direction
	seen      time.Time

	// See [AdmittedLocally].
	confined bool
}

// NewConntrack holds a flow for [idle] and its destination for [memory]. The
// destination outlives the flow, as a connection silent past [idle] comes back
// unknown and the address still says where it was going.
func NewConntrack(limit int, idle, memory time.Duration) *Conntrack {
	return &Conntrack{
		limit:   limit,
		idle:    idle,
		memory:  memory,
		now:     time.Now,
		flows:   make(map[Flow]*record),
		targets: make(map[netip.Addr]*record),
	}
}

// Lookup answers where a flow already goes, in either direction: an inbound
// packet parses into the reverse of the outbound flow that opened it.
func (c *Conntrack) Lookup(flow Flow) (Direction, bool) {
	c.mutex.Lock()
	defer c.mutex.Unlock()

	found, ok := c.flows[flow]
	if !ok {
		found, ok = c.flows[flow.Reversed()]
	}
	if !ok {
		return DirectionUnknown, false
	}
	found.seen = c.now()
	return found.direction, true
}

// LookupTarget answers for a packet that has no flow of its own: a non-first
// fragment or a protocol without ports. It follows the last decision made about
// its destination, because that is the flow it belongs to.
func (c *Conntrack) LookupTarget(target netip.Addr) (Direction, bool) {
	c.mutex.Lock()
	defer c.mutex.Unlock()

	found, ok := c.targets[target]
	if !ok {
		return DirectionUnknown, false
	}
	found.seen = c.now()
	return found.direction, true
}

func (c *Conntrack) Remember(flow Flow, direction Direction) {
	c.mutex.Lock()
	defer c.mutex.Unlock()

	entry := c.remember(flow, direction)
	if len(c.targets) >= c.limit {
		evictOldest(c.targets, c.limit)
	}
	c.targets[flow.Target.Addr()] = entry
}

// Settle is [Conntrack.Remember] for a flow two deciders may race to: the
// first direction recorded stays, and every caller is answered with it. A held
// flow is decided by its handshake and by its hold running out.
func (c *Conntrack) Settle(flow Flow, direction Direction) Direction {
	c.mutex.Lock()
	defer c.mutex.Unlock()

	if found, ok := c.flows[flow]; ok {
		found.seen = c.now()
		return found.direction
	}
	entry := c.remember(flow, direction)
	if len(c.targets) >= c.limit {
		evictOldest(c.targets, c.limit)
	}
	c.targets[flow.Target.Addr()] = entry
	return direction
}

// RememberFlow is [Conntrack.Remember] for one conversation alone. Recording
// the address of a conversation opened from outside would let inbound traffic
// overrule the rules for what the device opens towards it.
func (c *Conntrack) RememberFlow(flow Flow, direction Direction) {
	c.mutex.Lock()
	defer c.mutex.Unlock()

	c.remember(flow, direction)
}

func (c *Conntrack) remember(flow Flow, direction Direction) *record {
	if len(c.flows) >= c.limit {
		evictOldest(c.flows, c.limit)
	}
	entry := &record{direction: direction, seen: c.now()}
	c.flows[flow] = entry
	return entry
}

// Confine marks a remembered flow as [AdmittedLocally].
func (c *Conntrack) Confine(flow Flow) {
	c.mutex.Lock()
	defer c.mutex.Unlock()

	if found, ok := c.flows[flow]; ok {
		found.confined = true
	}
}

func (c *Conntrack) Confined(flow Flow) bool {
	c.mutex.Lock()
	defer c.mutex.Unlock()

	found, ok := c.flows[flow]
	return ok && found.confined
}

func (c *Conntrack) Forget(flow Flow) {
	c.mutex.Lock()
	defer c.mutex.Unlock()

	delete(c.flows, flow)
	delete(c.flows, flow.Reversed())
}

// Expire drops what nothing has touched for a while. TCP has no FIN handling:
// idleness covers both a clean close and a vanished peer.
func (c *Conntrack) Expire() int {
	now := c.now()
	flowDeadline := now.Add(-c.idle)
	targetDeadline := now.Add(-c.memory)

	c.mutex.Lock()
	defer c.mutex.Unlock()

	removed := 0
	for flow, entry := range c.flows {
		if entry.seen.After(flowDeadline) {
			continue
		}
		delete(c.flows, flow)
		removed++
	}
	for target, entry := range c.targets {
		if entry.seen.After(targetDeadline) {
			continue
		}
		delete(c.targets, target)
	}
	return removed
}

func (c *Conntrack) Len() int {
	c.mutex.Lock()
	defer c.mutex.Unlock()
	return len(c.flows)
}

// evictOldest keeps a table bounded when nothing has expired yet.
func evictOldest[K comparable](table map[K]*record, limit int) {
	for _, key := range OldestKeys(table, EvictionBatch(limit), seenOf) {
		delete(table, key)
	}
}

func seenOf(entry *record) time.Time { return entry.seen }

// EvictionBatch is how many entries a full table of [limit] sheds at once.
// Finding the oldest walks the whole table, and a batch avoids that walk on
// every new entry.
func EvictionBatch(limit int) int { return max(1, limit/16) }

// OldestKeys answers the [count] keys of [table] whose [seen] is longest ago,
// in one walk.
func OldestKeys[K comparable, V any](table map[K]V, count int, seen func(V) time.Time) []K {
	type aged struct {
		key  K
		seen time.Time
	}
	byAge := func(a, b aged) int { return a.seen.Compare(b.seen) }
	candidates := make([]aged, 0, 2*count)
	for key, entry := range table {
		candidates = append(candidates, aged{key: key, seen: seen(entry)})
		if len(candidates) == cap(candidates) {
			slices.SortFunc(candidates, byAge)
			candidates = candidates[:count]
		}
	}
	slices.SortFunc(candidates, byAge)
	candidates = candidates[:min(count, len(candidates))]
	keys := make([]K, 0, len(candidates))
	for _, candidate := range candidates {
		keys = append(keys, candidate.key)
	}
	return keys
}
