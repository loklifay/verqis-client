package classify

import (
	"net/netip"
	"slices"
	"strings"
	"sync"
	"time"
)

// StalledList is the sites a session under a tunnel gave up reaching past it. Two dead flows
// to one name inside [autoWindow] send it into the tunnel until the session ends.
type StalledList struct {
	mutex sync.Mutex

	pending map[string]attempt

	// Names and the addresses they died on, so that a flow nobody named follows its site.
	moved map[string]struct{}
	order []string

	// The last names that answered past the tunnel: the newest, and when any other one did.
	heard   string
	heardAt time.Time
	otherAt time.Time

	epoch uint64
	text  string
}

// stalledLimit bounds the names and the addresses together.
const stalledLimit = 512

func newStalledList() *StalledList {
	return &StalledList{pending: make(map[string]attempt), moved: make(map[string]struct{})}
}

// Heard records that a flow to [name] was answered past the tunnel.
func (l *StalledList) Heard(name string, now time.Time) {
	if l == nil {
		return
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	if name != l.heard {
		l.heard, l.otherAt = name, l.heardAt
	}
	l.heardAt = now
}

// Note counts a dead flow and answers whether it moved the name. The name moves only where
// another one was answered since its first failure: a lost network kills every flow alike.
func (l *StalledList) Note(name string, target netip.Addr, now time.Time, epoch uint64) bool {
	if l == nil || name == "" {
		return false
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	if epoch != l.epoch {
		return false
	}
	if _, held := l.moved[name]; held {
		return false
	}
	record, counting := l.pending[name]
	if !counting && !l.room(now) {
		return false
	}
	if !counting || now.Sub(record.first) > autoWindow {
		record = attempt{first: now}
	}
	record.count++
	if record.count < autoFailures || !l.othersAnswered(name, record.first) {
		l.pending[name] = record
		return false
	}
	address := AddressKey(target)
	if len(l.moved)+2 > stalledLimit {
		return false
	}
	delete(l.pending, name)
	l.moved[name] = struct{}{}
	l.moved[address] = struct{}{}
	if !isAddressKey(name) {
		l.order = append(l.order, name)
		l.text = strings.Join(l.order, "\n")
	}
	return true
}

func (l *StalledList) othersAnswered(name string, since time.Time) bool {
	answered := l.heardAt
	if name == l.heard {
		answered = l.otherAt
	}
	return !answered.Before(since)
}

func (l *StalledList) room(now time.Time) bool {
	if len(l.pending) < autoPendingLimit {
		return true
	}
	for name, record := range l.pending {
		if now.Sub(record.first) > autoWindow {
			delete(l.pending, name)
		}
	}
	return len(l.pending) < autoPendingLimit
}

// Holds answers for a flow to [target], by its name or, where it has none, by the address.
func (l *StalledList) Holds(name string, target netip.Addr) bool {
	if l == nil {
		return false
	}
	if name == "" {
		if !target.IsValid() {
			return false
		}
		name = AddressKey(target)
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	_, held := l.moved[name]
	return held
}

// Names is the list as the client reads it, one name per line, oldest first.
func (l *StalledList) Names() string {
	if l == nil {
		return ""
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	return l.text
}

// Forget empties the list, so the sites leave past the tunnel again.
func (l *StalledList) Forget() {
	if l == nil {
		return
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	l.pending = make(map[string]attempt)
	l.moved = make(map[string]struct{})
	l.order = nil
	l.text = ""
	l.epoch++
}

// ForgetName takes one name off. The addresses go with it, since none remembers whose it was.
func (l *StalledList) ForgetName(name string) {
	if l == nil {
		return
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	delete(l.pending, name)
	if _, held := l.moved[name]; !held {
		return
	}
	for key := range l.moved {
		if key == name || isAddressKey(key) {
			delete(l.moved, key)
		}
	}
	l.order = slices.DeleteFunc(l.order, func(moved string) bool { return moved == name })
	l.text = strings.Join(l.order, "\n")
	l.epoch++
}

// NetworkChanged drops the failures met on the old link. The moved sites stay moved.
func (l *StalledList) NetworkChanged() {
	if l == nil {
		return
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	l.pending = make(map[string]attempt)
	l.heard, l.heardAt, l.otherAt = "", time.Time{}, time.Time{}
	l.epoch++
}

func (l *StalledList) Epoch() uint64 {
	if l == nil {
		return 0
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	return l.epoch
}

// MoveStalled lets the session send the sites that die past the tunnel into it, while the
// policy says so. Called before the classifier is shared, and only where there is a tunnel.
func (c *Classifier) MoveStalled() { c.stalled = newStalledList() }

// StalledNames is the moved sites as they travel to the client.
func (c *Classifier) StalledNames() string { return c.stalled.Names() }

// Heard is a stream of [name] past the tunnel that was answered at all.
func (c *Classifier) Heard(name string) { c.stalled.Heard(canonicalKey(name), time.Now()) }

// NoteCut is a stream the far end reset in the middle of its answer.
func (c *Classifier) NoteCut(name string, target netip.AddrPort, epoch uint64) {
	c.noteStalled(name, target, epoch)
}

func (c *Classifier) noteStalled(name string, target netip.AddrPort, epoch uint64) {
	if c.stalled == nil || !c.rules.Load().StalledToTunnel {
		return
	}
	key := canonicalKey(name)
	if direction, movable := c.statedMovable(key, target.Addr(), streamTo(target)); !movable || !direction.PastTheTunnel() {
		return
	}
	if c.stalled.Note(key, target.Addr(), time.Now(), epoch) {
		c.log("a site kept dying past the tunnel and goes into it until the session ends")
	}
}

// movesIntoTunnel is whether a flow the policy sends past the tunnel goes into it instead.
func (c *Classifier) movesIntoTunnel(name string, target netip.Addr, traffic Traffic) bool {
	if c.stalled == nil || !c.rules.Load().StalledToTunnel || !c.stalled.Holds(canonicalKey(name), target) {
		return false
	}
	_, movable := c.statedMovable(name, target, traffic)
	return movable
}

// statedMovable is [Classifier.stated] with whether the session may overrule it. A name, a zone,
// an expression or an address written as a rule is a promise. A country, a category, a list
// and the default only sort names in bulk. A local address never moves.
func (c *Classifier) statedMovable(name string, target netip.Addr, traffic Traffic) (Direction, bool) {
	rules := c.rules.Load()
	if isAddressKey(name) {
		name = ""
	}
	if !publicAddress(target) {
		return c.stated(name, target, traffic), false
	}
	if name != "" {
		if matched, found := rules.MatchFlowRule(name, traffic); found {
			return matched.Direction, matched.Rule.Kind == KindList || matched.Rule.Kind == KindGeosite
		}
	}
	if matched, found := rules.MatchAddressFlowRule(target, traffic); found {
		return matched.Direction, matched.Rule.Kind == KindGeoIP
	}
	return rules.Default, true
}

var sharedAddressSpace = netip.MustParsePrefix("100.64.0.0/10")

// publicAddress also takes the missing address of a question about a name alone.
func publicAddress(address netip.Addr) bool {
	if !address.IsValid() {
		return true
	}
	address = address.Unmap()
	return address.IsGlobalUnicast() && !address.IsPrivate() && !sharedAddressSpace.Contains(address)
}

func canonicalKey(name string) string {
	if isAddressKey(name) {
		return name
	}
	return canonical(name)
}
