package classify

import (
	"net/netip"
	"slices"
	"sync"
	"time"

	"verqis.local/netkit/dnswire"

	"verqis-awg-router/resolve"
	"verqis-awg-router/router"
)

const (
	// How many names an address remembers for new rules to judge again, as on the desktop.
	mostRecentNames = 4
)

// Answer is one address a resolver returned, under the name that was asked for
// and not the record's (a CNAME target like `edge.cdn.example.net`), so a rule about the asked name wins.
type Answer struct {
	Name    string
	Address netip.Addr
	TTL     time.Duration
}

// ParseAnswers reads the addresses out of one DNS response. Anything unreadable
// yields what was read so far.
func ParseAnswers(payload []byte) []Answer {
	asked, records := resolve.Records(payload)
	if len(records) == 0 {
		return nil
	}
	name := canonical(asked)
	answers := make([]Answer, 0, len(records))
	for _, record := range records {
		answers = append(answers, Answer{Name: name, Address: record.Address, TTL: record.TTL})
	}
	return answers
}

// Observation is one address the map is about to learn and the name it
// arrived under.
type Observation struct {
	Name    string
	Address netip.Addr
	TTL     time.Duration
}

// Names is the map an address is looked up in when a flow opens. What a name
// means is asked of [Names.directionOf] under the mutex, so an answer read while
// the rules change cannot keep what the old ones said.
type Names struct {
	limit       int
	now         func() time.Time
	directionOf func(name string, address netip.Addr) router.Direction

	mutex     sync.Mutex
	entries   map[netip.Addr]*nameEntry
	contested int
	network   uint64
}

type nameEntry struct {
	// Newest last, and the newest is the one answered with.
	names     []string
	direction router.Direction

	// Set when two names of this address go different ways, leaving the map no answer.
	contested bool

	expires time.Time
	used    time.Time

	// The network the names were answered on.
	network uint64
}

// NewNames builds a map of at most [limit] addresses whose names [directionOf]
// tells apart.
func NewNames(limit int, directionOf func(name string, address netip.Addr) router.Direction) *Names {
	return &Names{
		limit:       limit,
		now:         time.Now,
		directionOf: directionOf,
		entries:     make(map[netip.Addr]*nameEntry),
	}
}

// Network names the network the device is on, for [Names.Observe].
func (n *Names) Network() uint64 {
	n.mutex.Lock()
	defer n.mutex.Unlock()
	return n.network
}

// Observe records what one response to a question asked on [network] taught. A
// second name on a held address is common (a CDN shares one), and matters only when
// the two names go different ways.
func (n *Names) Observe(network uint64, observations []Observation) {
	if len(observations) == 0 {
		return
	}
	now := n.now()

	n.mutex.Lock()
	defer n.mutex.Unlock()

	for _, observation := range observations {
		address := observation.Address.Unmap()
		if !address.IsValid() || observation.Name == "" {
			continue
		}

		direction := n.directionOf(observation.Name, address)
		entry, known := n.entries[address]
		if known && (!entry.expires.After(now) || entry.network < network) {
			// The entry outlived its answer or network, so this is a first sighting.
			n.remove(address)
			known = false
		}
		// An answer from the network left says nothing of an address already answered for on a later one.
		if known && entry.network > network {
			continue
		}
		if known {
			if entry.direction != direction {
				n.contest(entry)
			}
			entry.names = append(slices.DeleteFunc(entry.names, func(name string) bool {
				return name == observation.Name
			}), observation.Name)
			if len(entry.names) > mostRecentNames {
				entry.names = slices.Delete(entry.names, 0, 1)
			}
			entry.direction = direction
			// A shorter answer must not cut short what an earlier one let a stub cache.
			if expires := now.Add(dnswire.Lifetime(observation.TTL)); expires.After(entry.expires) {
				entry.expires = expires
			}
			entry.used = now
			continue
		}

		if len(n.entries) >= n.limit {
			n.evictLeastRecentlyUsed()
		}
		n.entries[address] = &nameEntry{
			names:     []string{observation.Name},
			direction: direction,
			expires:   now.Add(dnswire.Lifetime(observation.TTL)),
			used:      now,
			network:   network,
		}
	}
}

// Lookup answers with the name only where it is unambiguous. A contested
// address is unknown, and the caller reads the flow itself.
func (n *Names) Lookup(address netip.Addr) (string, bool) {
	names, _, ok := n.Candidates(address)
	if !ok {
		return "", false
	}
	return names[len(names)-1], true
}

// Candidates is [Names.Lookup] with every name the address still remembers,
// newest last, for a caller that tells them apart by more than a direction.
// [current] is false for names answered before the last change of network.
func (n *Names) Candidates(address netip.Addr) (names []string, current bool, ok bool) {
	now := n.now()

	n.mutex.Lock()
	defer n.mutex.Unlock()

	entry, ok := n.entries[address.Unmap()]
	if !ok {
		return nil, false, false
	}
	if !entry.expires.After(now) {
		n.remove(address.Unmap())
		return nil, false, false
	}
	entry.used = now
	if entry.contested {
		return nil, false, false
	}
	return slices.Clone(entry.names), entry.network == n.network, true
}

// NetworkChanged marks every name held as answered on a network the device has
// left. They stay until expiry, since a program keeps the address its own cache gave it.
func (n *Names) NetworkChanged() {
	n.mutex.Lock()
	defer n.mutex.Unlock()
	n.network++
}

// Reassess judges the names of every address again after the rules changed.
// An entry already contested stays so, as it may hold names no longer remembered.
func (n *Names) Reassess() {
	n.mutex.Lock()
	defer n.mutex.Unlock()

	for address, entry := range n.entries {
		if entry.contested {
			continue
		}
		entry.direction = n.directionOf(entry.names[0], address)
		for _, name := range entry.names[1:] {
			if n.directionOf(name, address) != entry.direction {
				n.contest(entry)
				break
			}
		}
	}
}

// contest marks an entry no name may be answered for. The caller holds the
// mutex.
func (n *Names) contest(entry *nameEntry) {
	if !entry.contested {
		entry.contested = true
		n.contested++
	}
}

func (n *Names) Expire() int {
	now := n.now()

	n.mutex.Lock()
	defer n.mutex.Unlock()

	removed := 0
	for address, entry := range n.entries {
		if entry.expires.After(now) {
			continue
		}
		n.remove(address)
		removed++
	}
	return removed
}

// Clear forgets everything, since a name may resolve elsewhere on another network.
func (n *Names) Clear() {
	n.mutex.Lock()
	defer n.mutex.Unlock()
	n.entries = make(map[netip.Addr]*nameEntry)
	n.contested = 0
}

func (n *Names) Len() int {
	n.mutex.Lock()
	defer n.mutex.Unlock()
	return len(n.entries)
}

// Contested is how many addresses carry more than one name with more than one answer.
func (n *Names) Contested() int {
	n.mutex.Lock()
	defer n.mutex.Unlock()
	return n.contested
}

// remove is the one way an entry leaves, keeping the contested count true. The caller holds the mutex.
func (n *Names) remove(address netip.Addr) {
	entry, known := n.entries[address]
	if !known {
		return
	}
	if entry.contested {
		n.contested--
	}
	delete(n.entries, address)
}

func (n *Names) evictLeastRecentlyUsed() {
	for _, address := range router.OldestKeys(n.entries, router.EvictionBatch(n.limit), usedOf) {
		n.remove(address)
	}
}

func usedOf(entry *nameEntry) time.Time { return entry.used }
