package classify

import (
	"net/netip"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"verqis-awg-router/router"
)

const (
	// Dead flows to one name before it gets the bypass, and their window.
	autoFailures = 2
	autoWindow   = time.Minute

	// Names one device may learn.
	autoLimit = 256

	// Names counting failures at once. Past it a new name waits for an old count to run out.
	autoPendingLimit = 1024

	// PlainRung is a name written without the bypass. A silent name is tried
	// plain before it climbs, since some servers break on a cut handshake.
	PlainRung = -1
)

// AddressKey is what a flow without a name (ECH) is learned under. Brackets
// never start a name. The key stays in the session, never travels to the
// client and never climbs.
func AddressKey(address netip.Addr) string {
	return "[" + address.Unmap().String() + "]"
}

func isAddressKey(key string) bool { return strings.HasPrefix(key, "[") }

// Path is the address family and transport a flow reaches a name over. A rung
// is learned per path because a middlebox treats them apart (IPv6 cut where
// IPv4 passes, QUIC open where TLS is not). The zero value is no path.
type Path uint8

const (
	PathTCP4 Path = iota + 1
	PathTCP6
	PathUDP4
	PathUDP6
)

var pathWords = map[Path]string{PathTCP4: "4t", PathTCP6: "6t", PathUDP4: "4u", PathUDP6: "6u"}

// hintPaths are the paths a name learned without a path is a hint for.
var hintPaths = []Path{PathTCP4, PathTCP6}

// PathOf answers the path of a flow to [address] over [protocol], and false if either is unknown.
func PathOf(address netip.Addr, protocol uint8) (Path, bool) {
	if !address.IsValid() {
		return 0, false
	}
	v6 := address.Unmap().Is6()
	switch {
	case protocol == router.ProtocolTCP && v6:
		return PathTCP6, true
	case protocol == router.ProtocolTCP:
		return PathTCP4, true
	case protocol == router.ProtocolUDP && v6:
		return PathUDP6, true
	case protocol == router.ProtocolUDP:
		return PathUDP4, true
	}
	return 0, false
}

func (p Path) String() string { return pathWords[p] }

func (p Path) MarshalText() ([]byte, error) { return []byte(p.String()), nil }

// UnmarshalText reads an unknown path as none, which makes the name a hint.
func (p *Path) UnmarshalText(text []byte) error {
	*p = 0
	for path, word := range pathWords {
		if word == string(text) {
			*p = path
		}
	}
	return nil
}

// Source is where a rung came from, so the client can tell a proved rung from a carried-over one.
type Source string

const (
	// SourceSilence is a rung reached because flows answered nothing.
	SourceSilence Source = "silence"
	// SourceRace is a rung reached because a raced flow answered it first.
	SourceRace Source = "race"
	// SourceSeed is a rung the client remembered without saying how.
	SourceSeed Source = "seed"
	// SourceHint is a rung not proved on this path or network. The first failure drops it to the start of the climb.
	SourceHint Source = "hint"
)

// AutoName is one learned name on one path with its rung and the mark of the
// set that rung stood for. Rung zero is where every name starts, [PlainRung]
// is below it. A name with no path is a hint for every stream.
type AutoName struct {
	Name     string `json:"name"`
	Rung     int    `json:"rung,omitempty"`
	Path     Path   `json:"path,omitempty"`
	Strategy string `json:"strategy,omitempty"`
	Source   Source `json:"source,omitempty"`
	// Frozen is a name whose bodies froze on the last set of the climb.
	Frozen bool `json:"frozen,omitempty"`
}

type autoKey struct {
	name string
	path Path
}

type autoEntry struct {
	rung     int
	strategy string
	source   Source
	frozen   bool
}

// AutoList is the names a session learned it cannot reach without the bypass
// and the set each needs on each path. Dead flows (handshake out, nothing back)
// put a name on it, then move it up the climb of [rungs] sets. A nil list does not learn.
type AutoList struct {
	mutex   sync.Mutex
	pending map[autoKey]attempt
	// freezes counts the frozen flows of names on the last set.
	freezes map[autoKey]attempt
	// Before this no count in [pending] can have run out.
	sweepable time.Time
	marked    map[autoKey]autoEntry
	// How many paths each name is held on, since the bound is on names.
	paths map[string]int
	// retrying is the rungs not proved where written, each owed one climb from the start.
	retrying map[autoKey]struct{}
	order    []autoKey
	rungs    int
	// marks names the set of each rung, so a rung follows its set when the climb is reordered.
	marks    []string
	text     string
	overflow bool

	// epoch moves when an outcome may concern a gone state (network change, clearing, adoption, reordering).
	epoch uint64
}

// attempt is how many flows to one name died unanswered, and when the first did.
// The window runs from the first, so a name failing once an hour never reaches the threshold.
type attempt struct {
	count int
	first time.Time
}

// NewAutoList starts from the names a previous session learned, applied from
// the first flow. Each is a hint until the network adopts it. [marks] names the sets of the climb, rung by rung.
func NewAutoList(seed []AutoName, marks []string, rungs int) *AutoList {
	list := &AutoList{
		pending:  make(map[autoKey]attempt),
		freezes:  make(map[autoKey]attempt),
		marked:   make(map[autoKey]autoEntry),
		paths:    make(map[string]int),
		retrying: make(map[autoKey]struct{}),
		rungs:    rungs,
		marks:    marks,
	}
	for _, learned := range seed {
		list.seed(learned)
	}
	// The seed was learned elsewhere, so none of it is proved on this network.
	for key := range list.marked {
		list.retrying[key] = struct{}{}
	}
	list.rewrite()
	return list
}

// seed writes one name as the client remembers it: on its path where it has
// one, and as a hint for every stream where it has none. A hint never
// overrides a rung already held.
func (l *AutoList) seed(learned AutoName) bool {
	name := canonical(learned.Name)
	if name == "" || isAddressKey(name) {
		return false
	}
	if learned.Path != 0 {
		key := autoKey{name, learned.Path}
		source := learned.Source
		switch source {
		case SourceHint:
			l.retrying[key] = struct{}{}
		case "":
			source = SourceSeed
			fallthrough
		default:
			delete(l.retrying, key)
		}
		return l.put(key, learned.Rung, learned.Strategy, source, learned.Frozen)
	}
	changed := false
	for _, path := range hintPaths {
		key := autoKey{name, path}
		if _, held := l.marked[key]; held {
			continue
		}
		if l.put(key, learned.Rung, learned.Strategy, SourceHint, false) {
			l.retrying[key] = struct{}{}
			changed = true
		}
	}
	return changed
}

// Rung answers which set of the climb this name is written with on [path],
// and whether the bypass is written for it there at all. The name is canonicalised first.
func (l *AutoList) Rung(name string, path Path) (int, bool) {
	if l == nil || name == "" {
		return 0, false
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	entry, held := l.marked[autoKey{canonical(name), path}]
	return entry.rung, held
}

// Learned answers whether the name is on the list on any path.
func (l *AutoList) Learned(name string) bool {
	if l == nil || name == "" {
		return false
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	return l.paths[canonical(name)] > 0
}

// Note records one flow to [name] over [path] that heard nothing back, and
// answers whether the name was put on the list at [start] or moved up a rung.
// An outcome from an older [AutoList.Epoch] changes nothing.
func (l *AutoList) Note(name string, path Path, start int, now time.Time, epoch uint64) bool {
	if l == nil {
		return false
	}
	key := autoKey{canonical(name), path}
	if key.name == "" {
		return false
	}

	l.mutex.Lock()
	defer l.mutex.Unlock()
	if epoch != l.epoch {
		return false
	}
	return l.note(key, start, now)
}

// NoteFrozen is [AutoList.Note] for a flow whose body started and then froze.
// On the last set two of them in the window mark the name frozen.
func (l *AutoList) NoteFrozen(name string, path Path, start int, now time.Time, epoch uint64) bool {
	if l == nil {
		return false
	}
	key := autoKey{canonical(name), path}
	if key.name == "" || isAddressKey(key.name) {
		return false
	}

	l.mutex.Lock()
	defer l.mutex.Unlock()
	if epoch != l.epoch {
		return false
	}
	entry, held := l.marked[key]
	if !held || entry.rung < l.top() || l.owesRetry(key, entry.rung, start) {
		return l.note(key, start, now)
	}
	if entry.frozen {
		return false
	}
	record, counting := l.freezes[key]
	if !counting || now.Sub(record.first) > autoWindow {
		record = attempt{first: now}
	}
	record.count++
	if record.count < autoFailures {
		l.freezes[key] = record
		return false
	}
	delete(l.freezes, key)
	entry.frozen = true
	l.marked[key] = entry
	l.rewrite()
	return true
}

func (l *AutoList) note(key autoKey, start int, now time.Time) bool {
	entry, held := l.marked[key]
	if held && (isAddressKey(key.name) || entry.rung >= l.top() && !l.owesRetry(key, entry.rung, start)) {
		return false
	}
	record, counting := l.pending[key]
	if !counting && !l.room(now) {
		return false
	}
	if !counting || now.Sub(record.first) > autoWindow {
		record = attempt{first: now}
	}
	record.count++
	if record.count < autoFailures {
		l.pending[key] = record
		return false
	}
	delete(l.pending, key)
	return l.advance(key, start, entry, held, SourceSilence)
}

// Doubted answers whether a flow to [name] over [path] already died unanswered
// within the window, so the next one is worth sending two ways at once.
func (l *AutoList) Doubted(name string, path Path, now time.Time) bool {
	if l == nil {
		return false
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	record, counting := l.pending[autoKey{canonical(name), path}]
	return counting && now.Sub(record.first) <= autoWindow
}

// Epoch names the state the list is in, for an outcome to be held against.
func (l *AutoList) Epoch() uint64 {
	if l == nil {
		return 0
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	return l.epoch
}

// Next answers the rung [Note] would move [name] to on [path], and false where
// it would move nowhere.
func (l *AutoList) Next(name string, path Path, start int) (int, bool) {
	if l == nil {
		return 0, false
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	return l.next(autoKey{canonical(name), path}, start)
}

func (l *AutoList) next(key autoKey, start int) (int, bool) {
	entry, held := l.marked[key]
	switch {
	case !held:
		return start, true
	case l.owesRetry(key, entry.rung, start):
		return start, true
	case entry.rung >= l.top():
		return 0, false
	default:
		return entry.rung + 1, true
	}
}

// Advance moves [name] where [Note] would at its threshold, since a won race is
// evidence enough. It moves only to [to], the rung the race was run for.
func (l *AutoList) Advance(name string, path Path, start int, to int, epoch uint64) bool {
	if l == nil {
		return false
	}
	key := autoKey{canonical(name), path}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	if epoch != l.epoch {
		return false
	}
	if next, moves := l.next(key, start); !moves || next != to {
		return false
	}
	delete(l.pending, key)
	entry, held := l.marked[key]
	return l.advance(key, start, entry, held, SourceRace)
}

// Settle forgets the failures and the freeze of [name] on [path], after a body got past the ceiling.
func (l *AutoList) Settle(name string, path Path, epoch uint64) {
	if l == nil {
		return
	}
	key := autoKey{canonical(name), path}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	if epoch != l.epoch {
		return
	}
	delete(l.pending, key)
	delete(l.freezes, key)
	if entry, held := l.marked[key]; held && entry.frozen {
		entry.frozen = false
		l.marked[key] = entry
		l.rewrite()
	}
}

func (l *AutoList) advance(key autoKey, start int, entry autoEntry, held bool, source Source) bool {
	if !held {
		if !l.put(key, start, "", source, false) {
			return false
		}
		l.rewrite()
		return true
	}
	rung := entry.rung + 1
	if l.owesRetry(key, entry.rung, start) {
		rung = start
	}
	if rung > l.top() {
		return false
	}
	delete(l.retrying, key)
	l.marked[key] = autoEntry{rung: rung, strategy: l.markAt(rung), source: source}
	l.rewrite()
	return true
}

// owesRetry answers whether a failure of [key] restarts its climb at [start].
func (l *AutoList) owesRetry(key autoKey, rung, start int) bool {
	_, owed := l.retrying[key]
	return owed && rung > start
}

// top is the highest rung a name can reach.
func (l *AutoList) top() int {
	if l.rungs <= 1 {
		return 0
	}
	return l.rungs - 1
}

func (l *AutoList) markAt(rung int) string {
	if rung < 0 || rung >= len(l.marks) {
		return ""
	}
	return l.marks[rung]
}

// placed is where a rung written with [strategy] stands on this climb: its
// set's rung, the first if the set is gone, clamped to the climb. Rung zero and below stay.
func (l *AutoList) placed(rung int, strategy string) int {
	if rung > 0 && strategy != "" && len(l.marks) > 0 {
		rung = max(slices.Index(l.marks, strategy), 0)
	}
	return min(max(rung, PlainRung), l.top())
}

// Reclimb takes the climb of new rules: each rung follows its set, so a reordered climb keeps each name's set.
func (l *AutoList) Reclimb(marks []string, rungs int) {
	if l == nil {
		return
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	l.marks = marks
	l.rungs = rungs
	changed := false
	for key, entry := range l.marked {
		rung := l.placed(entry.rung, entry.strategy)
		strategy := l.markAt(rung)
		if rung == entry.rung && strategy == entry.strategy {
			continue
		}
		l.marked[key] = autoEntry{rung: rung, strategy: strategy, source: entry.source}
		// A set that left the climb proved nothing about its replacement.
		if entry.strategy != "" && !slices.Contains(marks, entry.strategy) {
			l.retrying[key] = struct{}{}
		}
		changed = true
	}
	if changed {
		l.epoch++
		l.rewrite()
	}
}

// Names is the list as it travels to the client, one tab-separated line per
// name and path: name, rung, moment, set mark, network, path, source and
// `frozen`. The client's own fields (moment, network) are empty. Built on change, as it is read every second.
func (l *AutoList) Names() string {
	if l == nil {
		return ""
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	return l.text
}

// Forget empties the list while the session runs, so the flows stop being written with the bypass.
func (l *AutoList) Forget() {
	if l == nil {
		return
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	l.pending = make(map[autoKey]attempt)
	l.freezes = make(map[autoKey]attempt)
	l.sweepable = time.Time{}
	l.marked = make(map[autoKey]autoEntry)
	l.paths = make(map[string]int)
	l.retrying = make(map[autoKey]struct{})
	l.order = nil
	l.text = ""
	l.overflow = false
	l.epoch++
}

// ForgetName takes one name, and the counts against it, off the list on every path.
func (l *AutoList) ForgetName(name string) {
	if l == nil {
		return
	}
	name = canonical(name)
	l.mutex.Lock()
	defer l.mutex.Unlock()
	for key := range l.pending {
		if key.name == name {
			delete(l.pending, key)
		}
	}
	for key := range l.freezes {
		if key.name == name {
			delete(l.freezes, key)
		}
	}
	if l.paths[name] == 0 {
		return
	}
	l.order = slices.DeleteFunc(l.order, func(key autoKey) bool {
		if key.name != name {
			return false
		}
		delete(l.marked, key)
		delete(l.retrying, key)
		return true
	})
	delete(l.paths, name)
	l.overflow = false
	l.epoch++
	l.rewrite()
}

// NetworkChanged forgets the failures still counting, since they were met on
// the old link. Learned names stay applied as hints and climb again from the start once.
func (l *AutoList) NetworkChanged() {
	if l == nil {
		return
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	l.pending = make(map[autoKey]attempt)
	l.freezes = make(map[autoKey]attempt)
	l.sweepable = time.Time{}
	l.epoch++
	l.retrying = make(map[autoKey]struct{}, len(l.marked))
	for key := range l.marked {
		if !isAddressKey(key.name) {
			l.retrying[key] = struct{}{}
		}
	}
	l.rewrite()
}

// Adopt writes each name with the rung the client remembers for the network
// just moved to. Such a name owes no fresh climb, any other stays the hint [AutoList.NetworkChanged] made it.
func (l *AutoList) Adopt(seed []AutoName) bool {
	if l == nil {
		return false
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	l.epoch++
	changed := false
	for _, learned := range seed {
		changed = l.seed(learned) || changed
	}
	l.rewrite()
	return changed
}

// put writes a name on one path, keeping a freeze with its rung, and answers whether the rung changed.
// Past the bound no name is added. The caller owes one [AutoList.rewrite] for all the names it puts.
func (l *AutoList) put(key autoKey, rung int, strategy string, source Source, frozen bool) bool {
	if key.name == "" {
		return false
	}
	rung = l.placed(rung, strategy)
	entry := autoEntry{rung: rung, strategy: l.markAt(rung), source: source, frozen: frozen}
	if held, known := l.marked[key]; known {
		entry.frozen = frozen || held.frozen && held.rung == rung
		l.marked[key] = entry
		return held.rung != rung
	}
	if l.paths[key.name] == 0 && len(l.paths) >= autoLimit {
		l.overflow = true
		return false
	}
	l.marked[key] = entry
	l.paths[key.name]++
	l.order = append(l.order, key)
	return true
}

// Overflowed answers whether the list has stopped learning at its bound.
func (l *AutoList) Overflowed() bool {
	if l == nil {
		return false
	}
	l.mutex.Lock()
	defer l.mutex.Unlock()
	return l.overflow
}

// rewrite builds the text the client reads the list out of.
func (l *AutoList) rewrite() {
	lines := make([]string, 0, len(l.order))
	for _, key := range l.order {
		if isAddressKey(key.name) {
			continue
		}
		entry := l.marked[key]
		source := entry.source
		if _, owed := l.retrying[key]; owed {
			source = SourceHint
		}
		fields := []string{
			key.name, strconv.Itoa(entry.rung), "", entry.strategy, "", key.path.String(), string(source),
		}
		if entry.frozen {
			fields = append(fields, "frozen")
		}
		lines = append(lines, strings.Join(fields, "\t"))
	}
	l.text = strings.Join(lines, "\n")
}

// room answers whether one more name may start counting, dropping the counts
// that can no longer reach the threshold once the map is full.
func (l *AutoList) room(now time.Time) bool {
	if len(l.pending) < autoPendingLimit {
		return true
	}
	if !now.After(l.sweepable) {
		return false
	}
	oldest := now
	for key, record := range l.pending {
		if now.Sub(record.first) > autoWindow {
			delete(l.pending, key)
		} else if record.first.Before(oldest) {
			oldest = record.first
		}
	}
	l.sweepable = oldest.Add(autoWindow)
	return len(l.pending) < autoPendingLimit
}
