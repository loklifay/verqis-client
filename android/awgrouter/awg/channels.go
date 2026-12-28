package awg

import (
	"errors"
	"fmt"
	"net"
	"slices"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"

	"verqis-awg-router/direct"
)

// SystemChannel is the link nobody named: a socket the system routes by itself,
// following the default network of the device.
const SystemChannel int64 = 0

// familiesPerChannel is how many receive positions one link takes. IPv4 and
// IPv6 are separate sockets and each blocks in a read of its own.
const familiesPerChannel = 2

// readRetryDelay is how long a position waits out a socket that refused a read,
// the engine's own backoff.
const readRetryDelay = time.Second / 3

// readFailuresBeforeRebuild is the run of refused reads, with none read between,
// after which the socket is taken for broken: a couple of seconds.
const readFailuresBeforeRebuild = 6

// sendFailuresBeforeRebuild and sendRefusalSpan are the same run for sends, held
// to the same span as well, since one batch refused buffer by buffer is a run in a millisecond.
const (
	sendFailuresBeforeRebuild = readFailuresBeforeRebuild
	sendRefusalSpan           = readFailuresBeforeRebuild * readRetryDelay
)

// rebuildAttempts is how many times in a row a broken link is raised again, a
// second apart and doubling. Reading anything restarts the count.
const rebuildAttempts = 4

var (
	// ErrNoChannel is a send with nothing under it: every link the session had
	// has gone, and the datagram has nowhere to leave from.
	ErrNoChannel = errors.New("the session has no channel to send on")

	// ErrNoRoom is a second link asked of a session raised without a position for
	// one. The engine takes its receive positions only when the bind opens.
	ErrNoRoom = errors.New("this session was raised without room for a second channel")

	// ErrMeteredBudgetSpent is a send that only a metered link could have
	// carried, after the session's metered bytes reached their ceiling.
	ErrMeteredBudgetSpent = errors.New("the metered links of the session have spent their budget")

	// ErrUnboundChannel is a socket that could not be tied to its network, and
	// left on the default route it would duplicate the first channel.
	ErrUnboundChannel = errors.New("the socket could not be tied to its network")
)

// ChannelBinder ties a socket to one of the device's networks. On Android that is
// `Network.bindSocket`, which keeps what `VpnService.protect` wrote into the same mark.
type ChannelBinder interface {
	BindToChannel(descriptor int, channel int64) bool
}

// ChannelBind is a [conn.Bind] over more than one link of the device at once.
// Each datagram leaves through every link that is up, and the far end drops repeats at its
// replay filter (`device/receive.go:505`). Links fill and leave the engine's fixed receive positions.
type ChannelBind struct {
	protector direct.Protector
	binder    ChannelBinder
	log       func(string)

	// A never-opened bind of the platform's kind, which parses endpoints into the type its sends assert on.
	parser conn.Bind

	newBind      func() conn.Bind
	retryDelay   time.Duration
	rebuildDelay time.Duration
	refusalSpan  time.Duration

	mutex    sync.Mutex
	open     bool
	closing  chan struct{}
	slots    []*slot
	channels []*link
	wanted   int64

	// wantedMetered is the cost the device last said of the wanted link, kept for a restart.
	wantedMetered bool

	// carried is what links taken out of each position moved before they went.
	carried []Delivery

	// budget outlives every link and every restart, as [carried] does.
	budget meteredBudget

	// The links a send goes to, so the send path avoids the lock a start and a stop hold.
	sending atomic.Pointer[[]*link]
}

// ChannelOptions is what a bind is built with.
//
// [Extra] is how many links beyond the first the session may hold, decided before
// open as the engine starts one goroutine per receive position at [ChannelBind.Open].
type ChannelOptions struct {
	Protector direct.Protector
	Binder    ChannelBinder
	Extra     int
	Log       func(string)

	// MeteredSpent hears, on a goroutine of its own, that the metered bytes
	// reached the ceiling of [ChannelBind.Attach], once per ceiling.
	MeteredSpent func()
}

// DefaultBind is the platform's own sockets. The tests on Windows hold it to loopback,
// those of the packages that start an engine too.
var DefaultBind = conn.NewDefaultBind

func NewChannelBind(options ChannelOptions) *ChannelBind {
	log := options.Log
	if log == nil {
		log = func(string) {}
	}
	spent := options.MeteredSpent
	if spent == nil {
		spent = func() {}
	}
	bind := &ChannelBind{
		protector:    options.Protector,
		binder:       options.Binder,
		log:          log,
		parser:       DefaultBind(),
		newBind:      DefaultBind,
		retryDelay:   readRetryDelay,
		rebuildDelay: time.Second,
		refusalSpan:  sendRefusalSpan,
		channels:     make([]*link, 1+max(options.Extra, 0)),
		carried:      make([]Delivery, 1+max(options.Extra, 0)),
	}
	bind.budget.spent = spent
	bind.budget.ceiling.Store(NoMeteredCeiling)
	return bind
}

// NoMeteredCeiling lets the metered links carry without limit.
const NoMeteredCeiling int64 = -1

// meteredBudget holds the session's metered bytes to a ceiling the device sets.
// A counter poll comes late, so sends past it are refused per datagram, while arrivals are only counted.
type meteredBudget struct {
	total   atomic.Uint64
	ceiling atomic.Int64
	told    atomic.Bool
	spent   func()
}

// limit takes a new ceiling. The same ceiling is not told twice, and one already
// behind the count is told at once.
func (m *meteredBudget) limit(ceiling int64) {
	ceiling = max(ceiling, NoMeteredCeiling)
	if m.ceiling.Swap(ceiling) == ceiling {
		return
	}
	m.told.Store(false)
	m.charge(0)
}

func (m *meteredBudget) charge(bytes uint64) {
	total := m.total.Add(bytes)
	ceiling := m.ceiling.Load()
	if ceiling != NoMeteredCeiling && total >= uint64(ceiling) && m.told.CompareAndSwap(false, true) {
		go m.spent()
	}
}

func (m *meteredBudget) exhausted() bool {
	ceiling := m.ceiling.Load()
	return ceiling != NoMeteredCeiling && m.total.Load() >= uint64(ceiling)
}

// Delivery is what one position of the session has moved since it began, across
// every link it held. A local send that went is not a datagram the peer got.
type Delivery struct {
	Sent     uint64
	Received uint64
	Failures uint64

	// LastReceived is Unix milliseconds, zero for nothing yet.
	LastReceived int64

	// Rebuilds counts links raised again after refusing, and Broken marks a link
	// given up on: it stays in place and is still read, and reading anything clears it.
	Rebuilds uint64
	Broken   bool

	// Metered is the part of Sent and Received that moved while the device said
	// the link's network was metered, judged per datagram.
	Metered uint64

	// NoPathTo is the family, 4 or 6, the link now in the position has no
	// route to the peer over, and 0 while its sends go out.
	NoPathTo int
}

func (d Delivery) plus(held *link) Delivery {
	if held == nil {
		return d
	}
	return Delivery{
		Sent:         d.Sent + held.sent.Load(),
		Received:     d.Received + held.received.Load(),
		Metered:      d.Metered + held.meteredBytes.Load(),
		Failures:     d.Failures + held.failures.Load(),
		LastReceived: max(d.LastReceived, held.lastReceived.Load()),
		Rebuilds:     d.Rebuilds,
		NoPathTo:     int(held.noPathTo.Load()),
	}
}

// link is one channel the session sends on: a bind of its own, kept out of the
// tunnel and, where the device named a network, tied to it.
type link struct {
	id   int64
	bind conn.Bind

	sent         atomic.Uint64
	received     atomic.Uint64
	failures     atomic.Uint64
	lastReceived atomic.Int64

	metered      atomic.Bool
	meteredBytes atomic.Uint64
	budget       *meteredBudget

	// rebuilt is how many links in a row before this one were raised again without reading, written under the bind's lock.
	rebuilt    int
	read       atomic.Bool
	rebuilding atomic.Bool
	givenUp    atomic.Bool

	// The run of sends refused with none going out in between, and when it began.
	refusedSends  atomic.Int32
	refusingSince atomic.Int64

	// noPathTo is the family the last send was refused a route to, 0 once one goes out.
	noPathTo atomic.Int32
}

// refusedSend answers whether the run of refused sends is long enough, in
// number and in time, to take the link for broken.
func (c *link) refusedSend(span time.Duration) bool {
	now := time.Now().UnixMilli()
	if c.refusedSends.Add(1) == 1 {
		c.refusingSince.Store(now)
	}
	return c.refusedSends.Load() >= sendFailuresBeforeRebuild &&
		now-c.refusingSince.Load() >= span.Milliseconds() &&
		!c.rebuilding.Load()
}

func (c *link) count(sizes []int) {
	if !c.read.Load() {
		c.read.Store(true)
	}
	if c.rebuilding.Load() {
		c.rebuilding.Store(false)
	}
	if c.givenUp.Load() {
		c.givenUp.Store(false)
	}
	var total int
	for _, size := range sizes {
		total += size
	}
	c.received.Add(uint64(total))
	c.meter(uint64(total))
	if total > 0 {
		c.lastReceived.Store(time.Now().UnixMilli())
	}
}

func (c *link) meter(bytes uint64) {
	if c.metered.Load() {
		c.meteredBytes.Add(bytes)
		c.budget.charge(bytes)
	}
}

// reader is one read of one socket. Closures cannot be compared in Go, so a
// position recognises the read that failed by pointer.
type reader struct {
	receive conn.ReceiveFunc
	on      *link
}

// slot is one receive position, held open for the length of the session.
type slot struct {
	closing <-chan struct{}
	retry   time.Duration
	broken  func(*link)

	mutex   sync.Mutex
	reader  *reader
	arrived chan struct{}
}

func newSlot(closing <-chan struct{}, retry time.Duration, broken func(*link)) *slot {
	return &slot{closing: closing, retry: retry, broken: broken, arrived: make(chan struct{})}
}

func (s *slot) install(receive conn.ReceiveFunc, on *link) {
	s.mutex.Lock()
	s.reader = &reader{receive: receive, on: on}
	arrived := s.arrived
	s.arrived = make(chan struct{})
	s.mutex.Unlock()
	close(arrived)
}

func (s *slot) retire(previous *reader) {
	s.mutex.Lock()
	defer s.mutex.Unlock()
	if s.reader == previous {
		s.reader = nil
	}
}

func (s *slot) current() (*reader, <-chan struct{}) {
	s.mutex.Lock()
	defer s.mutex.Unlock()
	return s.reader, s.arrived
}

// read is the [conn.ReceiveFunc] the engine is given. It never fails, as the engine ends the
// routine for good on a non-temporary [net.Error] and the position would be lost.
// A socket that refuses read after read is handed to the bind to raise again.
func (s *slot) read(
	packets [][]byte,
	sizes []int,
	endpoints []conn.Endpoint,
) (int, error) {
	var refusing *reader
	refusals := 0
	for {
		reading, arrived := s.current()
		if reading == nil {
			select {
			case <-s.closing:
				return 0, net.ErrClosed
			case <-arrived:
			}
			continue
		}

		count, err := reading.receive(packets, sizes, endpoints)
		if err == nil {
			reading.on.count(sizes[:count])
			return count, nil
		}
		select {
		case <-s.closing:
			return 0, net.ErrClosed
		default:
		}
		if !errors.Is(err, net.ErrClosed) {
			reading.on.failures.Add(1)
			if refusing != reading {
				refusing, refusals = reading, 0
			}
			if refusals++; refusals == readFailuresBeforeRebuild {
				s.broken(reading.on)
			}
			select {
			case <-s.closing:
				return 0, net.ErrClosed
			case <-time.After(s.retry):
			}
			continue
		}
		// The socket under this position was taken away.
		s.retire(reading)
	}
}

func (b *ChannelBind) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) {
	b.mutex.Lock()
	defer b.mutex.Unlock()

	if b.open {
		return nil, 0, conn.ErrBindAlreadyOpen
	}

	b.closing = make(chan struct{})
	b.slots = make([]*slot, len(b.channels)*familiesPerChannel)
	for index := range b.slots {
		b.slots[index] = newSlot(b.closing, b.retryDelay, b.broken)
	}

	actual, err := b.raise(0, SystemChannel, port, false)
	if err != nil {
		b.shutdown()
		return nil, 0, err
	}
	b.open = true

	// A restart closes the whole bind, so the second channel comes back by itself.
	if b.wanted != SystemChannel {
		if _, err := b.raise(1, b.wanted, 0, b.wantedMetered); err != nil {
			b.log("the second channel did not come back with the session")
			b.wanted = SystemChannel
			b.wantedMetered = false
		}
	}
	b.publish()

	reads := make([]conn.ReceiveFunc, len(b.slots))
	for index, position := range b.slots {
		reads[index] = position.read
	}
	return reads, actual, nil
}

// Attach puts a link under the session, replacing the one in that position. The same link twice is
// no error and [SystemChannel] takes it away. A failed replacement leaves the old link carrying,
// unless the device can no longer bind a socket to its network. [meteredCeiling] bounds the whole session.
func (b *ChannelBind) Attach(id int64, metered bool, meteredCeiling int64) error {
	b.budget.limit(meteredCeiling)
	b.mutex.Lock()
	defer b.mutex.Unlock()

	if len(b.channels) < 2 {
		// Taking the link away is already true here, and refusing would fail every ordinary disconnect.
		if id == SystemChannel {
			return nil
		}
		return ErrNoRoom
	}
	metered = metered && id != SystemChannel
	if b.wanted == id && (id == SystemChannel || b.channels[1] != nil) {
		b.wantedMetered = metered
		if held := b.channels[1]; held != nil {
			held.metered.Store(metered)
		}
		return nil
	}

	if !b.open || id == SystemChannel {
		b.wanted = id
		b.wantedMetered = metered
		b.drop(1)
		b.publish()
		return nil
	}
	if _, err := b.raise(1, id, 0, metered); err != nil {
		if held := b.channels[1]; held != nil && b.keepOutOfTunnel(held.bind, held.id) != nil {
			b.drop(1)
			b.publish()
		}
		b.wanted = SystemChannel
		b.wantedMetered = false
		if held := b.channels[1]; held != nil {
			b.wanted = held.id
			b.wantedMetered = held.metered.Load()
		}
		return err
	}
	b.wanted = id
	b.wantedMetered = metered
	return nil
}

// Channels is how many links the session is sending on, and Channel names the
// second of them, or [SystemChannel] where there is none.
func (b *ChannelBind) Channels() int {
	set := b.sending.Load()
	if set == nil {
		return 0
	}
	return len(*set)
}

func (b *ChannelBind) Channel() int64 {
	b.mutex.Lock()
	defer b.mutex.Unlock()
	if len(b.channels) < 2 || b.channels[1] == nil {
		return SystemChannel
	}
	return b.channels[1].id
}

// Delivered is what one position of the session has moved so far, the links
// already taken out of it included.
func (b *ChannelBind) Delivered(index int) Delivery {
	b.mutex.Lock()
	defer b.mutex.Unlock()
	return b.deliveredLocked(index)
}

func (b *ChannelBind) deliveredLocked(index int) Delivery {
	if index < 0 || index >= len(b.channels) {
		return Delivery{}
	}
	delivered := b.carried[index].plus(b.channels[index])
	delivered.Broken = b.channels[index] != nil && b.channels[index].givenUp.Load()
	return delivered
}

// State is [ChannelState] under one lock: the count, the second link's name and
// what its sends found all belong to the same link.
func (b *ChannelBind) State() ChannelState {
	b.mutex.Lock()
	defer b.mutex.Unlock()
	state := ChannelState{
		Second:        SystemChannel,
		Primary:       b.deliveredLocked(0),
		SecondChannel: b.deliveredLocked(1),
	}
	if set := b.sending.Load(); set != nil {
		state.Channels = len(*set)
	}
	if len(b.channels) > 1 && b.channels[1] != nil {
		state.Second = b.channels[1].id
	}
	return state
}

// Send hands the datagrams to every link that is up. A refusing link is counted
// and passed over, as one copy leaving is enough.
func (b *ChannelBind) Send(buffers [][]byte, endpoint conn.Endpoint) error {
	set := b.sending.Load()
	if set == nil || len(*set) == 0 {
		return ErrNoChannel
	}

	var refused error
	delivered := false
	spent := b.budget.exhausted()
	for _, sending := range *set {
		// Passed over without a failure: the link is fine, and a refusal would raise it again.
		if spent && sending.metered.Load() {
			if refused == nil {
				refused = ErrMeteredBudgetSpent
			}
			continue
		}
		if err := sending.bind.Send(buffers, endpoint); err != nil {
			sending.failures.Add(1)
			refused = err
			// A new socket on the same network has no more route than this one.
			if noPathTo(err) {
				family := familyOf(endpoint)
				if sending.noPathTo.Swap(int32(family)) != int32(family) {
					b.log(fmt.Sprintf("A link's network has no path to the server over IPv%d", family))
				}
				continue
			}
			// The datagram is too wide for the path, and another socket would not carry it either.
			if errors.Is(err, syscall.EMSGSIZE) {
				continue
			}
			// Asynchronous: the engine sends under its own lock and a close holds it while waiting for the bind's.
			if sending.refusedSend(b.refusalSpan) {
				go b.broken(sending)
			}
			continue
		}
		sending.refusedSends.Store(0)
		sending.noPathTo.Store(0)
		moved := volume(buffers)
		sending.sent.Add(moved)
		sending.meter(moved)
		delivered = true
	}
	if delivered {
		return nil
	}
	return refused
}

// noPathTo is a send the network had no route for, as an IPv6-only link without
// translation refuses an IPv4 peer. A retry on the same network does not cure it.
func noPathTo(err error) bool {
	return errors.Is(err, syscall.ENETUNREACH) ||
		errors.Is(err, syscall.EAFNOSUPPORT) ||
		errors.Is(err, syscall.EADDRNOTAVAIL)
}

// familyOf is 4 or 6, so the address stays out of the log. A missing endpoint
// counts as IPv4, the family a network lacks more often.
func familyOf(endpoint conn.Endpoint) int {
	if endpoint == nil || endpoint.DstIP().Unmap().Is4() {
		return 4
	}
	return 6
}

// ParseEndpoint goes to a never-opened bind, as the engine asks before anything opens.
// It must be the platform's own kind, as each asserts its endpoint type in [conn.Bind.Send].
func (b *ChannelBind) ParseEndpoint(address string) (conn.Endpoint, error) {
	return b.parser.ParseEndpoint(address)
}

func (b *ChannelBind) SetMark(mark uint32) error {
	b.mutex.Lock()
	defer b.mutex.Unlock()

	for _, held := range b.channels {
		if held == nil {
			continue
		}
		if err := held.bind.SetMark(mark); err != nil {
			return err
		}
	}
	return nil
}

// BatchSize is the engine's own and may not be smaller: a bind with receive
// offload sizes both halves of a batch by [conn.IdealBatchSize].
func (b *ChannelBind) BatchSize() int { return conn.IdealBatchSize }

func (b *ChannelBind) Close() error {
	b.mutex.Lock()
	defer b.mutex.Unlock()
	return b.shutdown()
}

// raise opens one link and installs its reads into the positions of [index].
// Whatever held the position goes only once the new link is in it, so a link
// that fails to come up costs nothing.
func (b *ChannelBind) raise(index int, id int64, port uint16, metered bool) (uint16, error) {
	raising := b.newBind()
	reads, actual, err := raising.Open(port)
	if err != nil {
		return 0, err
	}
	if err := b.keepOutOfTunnel(raising, id); err != nil {
		raising.Close()
		return 0, err
	}

	raised := &link{id: id, bind: raising, budget: &b.budget}
	raised.metered.Store(metered)
	for family, read := range reads {
		if family >= familiesPerChannel {
			break
		}
		b.slots[index*familiesPerChannel+family].install(read, raised)
	}
	replaced := b.channels[index]
	b.channels[index] = raised
	b.publish()
	b.release(index, replaced)
	return actual, nil
}

// drop takes a link out of the session. Its positions stay, as closing the socket
// makes the read give its position back.
func (b *ChannelBind) drop(index int) {
	held := b.channels[index]
	b.channels[index] = nil
	b.release(index, held)
}

// release closes a link no longer in the session and keeps what it carried.
func (b *ChannelBind) release(index int, held *link) {
	if held == nil {
		return
	}
	_ = held.bind.Close()
	b.carried[index] = b.carried[index].plus(held)
	b.carried[index].NoPathTo = 0
}

// broken raises again a link whose socket keeps refusing reads or sends.
// Silence never gets here: a link nobody answers is read without an error.
func (b *ChannelBind) broken(held *link) {
	b.mutex.Lock()
	defer b.mutex.Unlock()
	index := slices.Index(b.channels, held)
	if !b.open || index < 0 || held.rebuilding.Swap(true) {
		return
	}
	attempt := held.rebuilt
	if held.read.Load() {
		attempt = 0
	}
	go b.rebuild(b.closing, index, held, attempt)
}

func (b *ChannelBind) rebuild(closing <-chan struct{}, index int, held *link, attempt int) {
	for ; attempt < rebuildAttempts; attempt++ {
		select {
		case <-closing:
			return
		case <-time.After(b.rebuildDelay << attempt):
		}
		b.mutex.Lock()
		// A link that read anything since it was found broken is carrying again.
		if b.closing != closing || b.channels[index] != held || !held.rebuilding.Load() {
			b.mutex.Unlock()
			return
		}
		_, err := b.raise(index, held.id, 0, held.metered.Load())
		if err == nil {
			b.channels[index].rebuilt = attempt + 1
			b.carried[index].Rebuilds++
			b.mutex.Unlock()
			b.log(fmt.Sprintf("The link in position %d kept refusing and was raised again", index))
			return
		}
		b.mutex.Unlock()
		b.log(fmt.Sprintf("The link in position %d could not be raised again: %v", index, err))
	}
	if !held.rebuilding.Load() {
		return
	}
	held.givenUp.Store(true)
	b.log(fmt.Sprintf("The link in position %d keeps refusing and is left as it is", index))
}

func (b *ChannelBind) shutdown() error {
	if b.closing != nil {
		select {
		case <-b.closing:
		default:
			close(b.closing)
		}
	}
	var refused error
	for index, held := range b.channels {
		if held == nil {
			continue
		}
		b.channels[index] = nil
		b.carried[index] = b.carried[index].plus(held)
		b.carried[index].NoPathTo = 0
		if err := held.bind.Close(); err != nil && refused == nil {
			refused = err
		}
	}
	b.open = false
	b.publish()
	return refused
}

func (b *ChannelBind) publish() {
	set := make([]*link, 0, len(b.channels))
	for _, held := range b.channels {
		if held != nil {
			set = append(set, held)
		}
	}
	b.sending.Store(&set)
}

// keepOutOfTunnel protects the sockets of a link and ties them to its network where it names one.
// A socket tied but not protected still leaves through the tunnel it carries.
func (b *ChannelBind) keepOutOfTunnel(raising conn.Bind, id int64) error {
	if b.protector == nil && id == SystemChannel {
		return nil
	}
	peeker, ok := raising.(conn.PeekLookAtSocketFd)
	if !ok {
		return ErrUnprotectedTunnel
	}

	held := false
	for _, peek := range []func() (int, error){
		peeker.PeekLookAtSocketFd4,
		peeker.PeekLookAtSocketFd6,
	} {
		descriptor, err := peek()
		if err != nil {
			continue
		}
		if b.protector != nil && !b.protector.Protect(descriptor) {
			return ErrUnprotectedTunnel
		}
		if id != SystemChannel {
			if b.binder == nil || !b.binder.BindToChannel(descriptor, id) {
				return fmt.Errorf("%w: %d", ErrUnboundChannel, id)
			}
		}
		held = true
	}
	if !held {
		return ErrUnprotectedTunnel
	}
	return nil
}

// SendWhole keeps the kernel from cutting up what the links send until the returned call.
// A measurement asks for it: in pieces, a packet of any size arrives.
func (b *ChannelBind) SendWhole() (restore func()) {
	set := b.sending.Load()
	if set == nil {
		return func() {}
	}
	b.eachSocket(*set, true)
	return func() { b.eachSocket(*set, false) }
}

func (b *ChannelBind) eachSocket(links []*link, whole bool) {
	for _, held := range links {
		peeker, ok := held.bind.(conn.PeekLookAtSocketFd)
		if !ok {
			continue
		}
		for six, peek := range map[bool]func() (int, error){
			false: peeker.PeekLookAtSocketFd4,
			true:  peeker.PeekLookAtSocketFd6,
		} {
			descriptor, err := peek()
			if err != nil {
				continue
			}
			if err := sendWhole(descriptor, six, whole); err != nil {
				b.log(fmt.Sprintf("a socket did not take whole datagrams = %v: %v", whole, err))
			}
		}
	}
}

func volume(buffers [][]byte) uint64 {
	var total uint64
	for _, buffer := range buffers {
		total += uint64(len(buffer))
	}
	return total
}
