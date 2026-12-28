package dpi

import (
	"bytes"
	"errors"
	"net"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"verqis.local/netkit/relay"
)

const (
	// accumulationCap bounds how much of a flow's start is held while its kind is in doubt.
	accumulationCap = 8 * 1024

	// accumulationBudget bounds how long that start is held, for a caller that waits for an answer to a fragment.
	accumulationBudget = 3 * time.Second

	// laterWrites is how many writes past the first payload are looked at for one more ClientHello.
	laterWrites = 16
)

// Controllable is answered by a transport that can reach the descriptor under
// it. Only the hop limit and the out-of-band byte need the descriptor.
type Controllable interface {
	Controllable() bool
}

// Conn applies a strategy to the first payload an application writes. A
// handshake that arrives in pieces is held until it is whole, within a byte and
// a time bound, and then written the way the strategy asks.
type Conn struct {
	net.Conn

	transport Transport
	strategy  Strategy
	name      string
	counts    *Counts

	// uncontrolled: the strategy lost what needs the hop limit.
	uncontrolled bool

	// writing orders every write behind the treatment of the first payload.
	writing sync.Mutex
	pending []byte
	timer   *time.Timer
	done    bool
	// failed is what the budget's write failed with, returned by the next write.
	failed error

	// later counts the writes past the first payload looked at for one more hello.
	later int

	// released is told the first message once it is written.
	released func(first []byte)

	// How long the start is held, zero is [accumulationBudget].
	budget time.Duration

	// Closed by [Conn.Close] ahead of the lock, so a pause between segments does not delay the close.
	closing   chan struct{}
	closeOnce sync.Once
}

// closable is the transport of a [Conn], whose pauses end when it is closed.
type closable struct {
	Transport
	closing <-chan struct{}
}

func (c closable) Wait(pause time.Duration) error {
	timer := time.NewTimer(pause)
	defer timer.Stop()
	select {
	case <-timer.C:
		return nil
	case <-c.closing:
		return net.ErrClosed
	}
}

// NewConn wraps a connection past the tunnel, or returns it untouched. [name] is
// what positions are measured from (without one only numeric cuts apply),
// [report] is told once when the socket cannot do what the strategy asked.
func NewConn(connection net.Conn, strategy Strategy, name string, report func(string), counts *Counts) net.Conn {
	if !strategy.TouchesPayload() {
		return connection
	}
	transport := NewTransport(connection)
	uncontrolled := false
	if controllable, ok := transport.(Controllable); ok && !controllable.Controllable() {
		if reduced, lost := strategy.withoutSocketControl(); lost {
			if report != nil {
				report("the socket does not allow the hop limit to be set; the bypass is cutting the payload only")
			}
			strategy = reduced
			uncontrolled = true
		}
	}
	closing := make(chan struct{})
	return &Conn{
		Conn:         connection,
		transport:    closable{Transport: transport, closing: closing},
		strategy:     strategy,
		name:         name,
		counts:       counts,
		uncontrolled: uncontrolled,
		closing:      closing,
	}
}

// OnReleased tells [released] the first message once it has been written the
// way the strategy asks. Set before the first write.
func (c *Conn) OnReleased(released func(first []byte)) {
	c.writing.Lock()
	defer c.writing.Unlock()
	c.released = released
}

// Write holds the start of the flow until it can be recognised, and is told
// it wrote the bytes it handed over: the ones held went out, or will, as part
// of the first payload.
func (c *Conn) Write(payload []byte) (int, error) {
	c.writing.Lock()
	defer c.writing.Unlock()
	if c.failed != nil {
		return 0, c.failed
	}
	if c.done {
		if lead, ok := c.secondHello(payload); ok {
			if lead > 0 {
				if _, err := c.Conn.Write(payload[:lead]); err != nil {
					return 0, err
				}
			}
			start := payload[lead:]
			message := start[:firstMessageEnd(start)]
			if err := c.treat(message); err != nil {
				return lead, err
			}
			if err := c.writeRest(start, message); err != nil {
				return lead + len(message), err
			}
			return len(payload), nil
		}
	}
	if c.done || len(payload) == 0 {
		return c.Conn.Write(payload)
	}
	// A start that arrived whole in one write goes out as it is, uncopied.
	if len(c.pending) == 0 && c.ready(payload) {
		if err := c.release(payload); err != nil {
			return 0, err
		}
		return len(payload), nil
	}
	taken := payload[:min(len(payload), accumulationCap-len(c.pending))]
	c.pending = append(c.pending, taken...)
	rest := payload[len(taken):]
	if len(rest) == 0 && !c.ready(c.pending) {
		c.hold()
		return len(payload), nil
	}
	buffered := c.pending
	c.pending = nil
	if err := c.release(buffered); err != nil {
		return 0, err
	}
	if len(rest) > 0 {
		if written, err := c.Conn.Write(rest); err != nil {
			return len(taken) + written, err
		}
	}
	return len(payload), nil
}

// secondHello answers whether a write past the first payload is one more whole
// ClientHello (after a HelloRetryRequest or STARTTLS) and where it starts, past
// a compatibility-mode ChangeCipherSpec. The caller holds [Conn.writing].
func (c *Conn) secondHello(payload []byte) (int, bool) {
	if c.later >= laterWrites || c.strategy.TLS.Empty() {
		return 0, false
	}
	c.later++
	lead := 0
	for len(payload)-lead >= changeCipherSpecLength && payload[lead] == recordChangeCipherSpec &&
		payload[lead+1] == 0x03 && bytes.Equal(payload[lead+3:lead+changeCipherSpecLength], []byte{0, 1, 1}) {
		lead += changeCipherSpecLength
	}
	start := payload[lead:]
	if Detect(start) != PayloadTLS {
		return 0, false
	}
	if _, whole := HandshakeEnd(start); !whole {
		return 0, false
	}
	c.later = laterWrites
	return lead, true
}

// The ChangeCipherSpec record a TLS 1.3 client in middlebox compatibility mode
// sends and every peer ignores: a header and the single byte 1. Its minor
// version is not checked.
const (
	recordChangeCipherSpec = 0x14
	changeCipherSpecLength = 6
)

// ready answers whether a start is enough to act on: a whole first message of
// a kind the strategy writes, the cap reached, or anything that is no start of
// such a message — then there is nothing to wait for.
func (c *Conn) ready(start []byte) bool {
	if len(start) >= accumulationCap {
		return true
	}
	if start[0] == recordHandshake && !c.strategy.TLS.Empty() {
		_, whole := HandshakeEnd(start)
		return whole
	}
	if !c.strategy.HTTP.Empty() && httpMethodPrefix(start) {
		return bytes.Contains(start, headerTerminator)
	}
	return true
}

// hold starts the budget of a start that is still arriving. The caller holds
// [Conn.writing].
func (c *Conn) hold() {
	if c.timer != nil {
		return
	}
	budget := c.budget
	if budget <= 0 {
		budget = accumulationBudget
	}
	c.timer = time.AfterFunc(budget, func() {
		c.writing.Lock()
		defer c.writing.Unlock()
		if err := c.flush(); err != nil {
			c.failed = err
		}
	})
}

// release treats the first message of a start and writes what came after it
// as it is. The caller holds [Conn.writing].
func (c *Conn) release(start []byte) error {
	c.done = true
	if c.timer != nil {
		c.timer.Stop()
	}
	message := start[:firstMessageEnd(start)]
	if err := c.treat(message); err != nil {
		return err
	}
	if c.released != nil {
		c.released(message)
	}
	return c.writeRest(start, message)
}

// writeRest writes what followed [message] in [start] as it is.
func (c *Conn) writeRest(start, message []byte) error {
	if len(message) < len(start) {
		_, err := c.Conn.Write(start[len(message):])
		return err
	}
	return nil
}

// firstMessageEnd is where the first handshake or request head of a start
// ends, or the end of the start where it is neither or not whole.
func firstMessageEnd(start []byte) int {
	if start[0] == recordHandshake {
		if end, whole := HandshakeEnd(start); whole {
			return end
		}
		return len(start)
	}
	if httpMethodPrefix(start) {
		if index := bytes.Index(start, headerTerminator); index >= 0 {
			return index + len(headerTerminator)
		}
	}
	return len(start)
}

// treat writes one first payload the way the strategy asks, or plainly where
// the strategy has nothing to say about its kind.
func (c *Conn) treat(payload []byte) error {
	kind := Detect(payload)
	plan := c.strategy.For(kind)
	if plan.Empty() {
		_, err := c.Conn.Write(payload)
		return err
	}
	_, short, err := plan.apply(c.transport, payload, c.name, kind)
	// A connection that broke under the write was not treated at all.
	if err != nil {
		return err
	}
	if short == ShortNone && c.uncontrolled {
		short = ShortSocket
	}
	c.counts.note(short)
	return nil
}

// flush writes out a start that never grew enough to be recognised, treated as
// its kind all the same. The caller holds [Conn.writing].
func (c *Conn) flush() error {
	if c.done || len(c.pending) == 0 {
		return nil
	}
	buffered := c.pending
	c.pending = nil
	return c.release(buffered)
}

// Close also stops a budget still running.
func (c *Conn) Close() error {
	c.closeOnce.Do(func() { close(c.closing) })
	c.writing.Lock()
	if c.timer != nil {
		c.timer.Stop()
	}
	c.writing.Unlock()
	return c.Conn.Close()
}

// CloseRead is forwarded by hand: the relay asserts the type it is given, and
// an embedded `net.Conn` does not satisfy it.
func (c *Conn) CloseRead() error {
	relay.CloseRead(c.Conn)
	return nil
}

// CloseWrite flushes the held start first, and fails if that write fails.
func (c *Conn) CloseWrite() error {
	c.writing.Lock()
	err := c.flush()
	c.writing.Unlock()
	if err != nil {
		return err
	}
	relay.CloseWrite(c.Conn)
	return nil
}

// headerTerminator ends the head of an HTTP request, where the name a strategy
// acts on has certainly arrived.
var headerTerminator = []byte("\r\n\r\n")

// httpMethodPrefix answers whether these bytes are, or could still grow into,
// an HTTP request line.
func httpMethodPrefix(payload []byte) bool {
	for _, method := range HTTPMethods {
		if len(payload) >= len(method) {
			if string(payload[:len(method)]) == string(method) {
				return true
			}
		} else if string(payload) == string(method[:len(payload)]) {
			return true
		}
	}
	return false
}

// PacketConn puts the fakes of a strategy in front of the first datagram of an
// association whatever it is: a voice call opens with a STUN binding request,
// which the same boxes read.
type PacketConn struct {
	net.PacketConn

	strategy Strategy
	report   func(string)
	counts   *Counts
	taken    atomic.Bool
}

// NewPacketConn wraps one side of an association, or hands it back untouched.
func NewPacketConn(connection net.PacketConn, strategy Strategy, report func(string), counts *Counts) net.PacketConn {
	if strategy.Datagram.Empty() {
		return connection
	}
	return &PacketConn{PacketConn: connection, strategy: strategy, report: report, counts: counts}
}

func (c *PacketConn) WriteTo(payload []byte, address net.Addr) (int, error) {
	if !c.taken.Load() && HasShape(c.strategy.Datagram.Fake.On, payload) && c.taken.CompareAndSwap(false, true) {
		sendFakes(c.strategy.Datagram, NewDatagramTransport(c.PacketConn, address), payload, c.report, c.counts)
	}
	return c.PacketConn.WriteTo(payload, address)
}

// DatagramConn is [PacketConn] for a connected socket. [refuses], where set,
// answers whether the first datagram makes the strategy drop the whole flow
// (QUIC under `blockQuic`).
type DatagramConn struct {
	net.Conn

	strategy Strategy
	refuses  func([]byte) bool
	report   func(string)
	counts   *Counts
	judged   atomic.Bool
	faked    atomic.Bool
	refused  atomic.Bool
}

// ErrRefused is a datagram flow the strategy drops rather than writes.
var ErrRefused = errors.New("the strategy refuses this flow")

// NewDatagramConn wraps a connected datagram socket, or hands it back
// untouched where there is nothing to do to it.
func NewDatagramConn(connection net.Conn, strategy Strategy, refuses func([]byte) bool, report func(string), counts *Counts) net.Conn {
	if strategy.Datagram.Empty() && refuses == nil {
		return connection
	}
	return &DatagramConn{Conn: connection, strategy: strategy, refuses: refuses, report: report, counts: counts}
}

// Write refuses a flow by its first datagram, and sends the fake in front of
// the first one of the shape it waits for.
func (c *DatagramConn) Write(payload []byte) (int, error) {
	if c.judged.CompareAndSwap(false, true) && c.refuses != nil && c.refuses(payload) {
		c.refused.Store(true)
	}
	if c.refused.Load() {
		return 0, ErrRefused
	}
	if fake := c.strategy.Datagram.Fake; fake != nil && !c.faked.Load() &&
		HasShape(fake.On, payload) && c.faked.CompareAndSwap(false, true) {
		sendFakes(c.strategy.Datagram, NewDatagramTransport(connectedPacket{c.Conn}, c.Conn.RemoteAddr()), payload, c.report, c.counts)
	}
	return c.Conn.Write(payload)
}

// sendFakes puts the fakes in front of [payload] and counts them as one
// treated datagram: short of the socket where they could not go out.
func sendFakes(datagram Datagram, transport HopWriter, payload []byte, report func(string), counts *Counts) {
	if err := datagram.Before(transport, payload); err != nil {
		counts.note(ShortSocket)
		if report != nil {
			report("a fake datagram could not be sent: " + err.Error())
		}
		return
	}
	counts.note(ShortNone)
}

// connectedPacket lets a connected socket stand where a [net.PacketConn] is
// asked for: it has one far end, and every write goes there.
type connectedPacket struct{ net.Conn }

func (c connectedPacket) WriteTo(payload []byte, _ net.Addr) (int, error) {
	return c.Conn.Write(payload)
}

func (c connectedPacket) ReadFrom(buffer []byte) (int, net.Addr, error) {
	count, err := c.Conn.Read(buffer)
	return count, c.Conn.RemoteAddr(), err
}

func (c connectedPacket) SyscallConn() (syscall.RawConn, error) {
	provider, ok := c.Conn.(syscall.Conn)
	if !ok {
		return nil, ErrNoSocketControl
	}
	return provider.SyscallConn()
}

// withoutSocketControl is the strategy with everything that needs the
// descriptor taken out of it. The second result says whether anything was.
func (s Strategy) withoutSocketControl() (Strategy, bool) {
	tls, lostTLS := s.TLS.withoutSocketControl()
	http, lostHTTP := s.HTTP.withoutSocketControl()
	lostDatagram := !s.Datagram.Empty()
	if lostDatagram {
		s.Datagram = Datagram{}
	}
	s.TLS, s.HTTP = tls, http
	return s, lostTLS || lostHTTP || lostDatagram
}

func (s Stream) withoutSocketControl() (Stream, bool) {
	lost := s.Disorder || s.OutOfBand || s.OutOfBandData || s.Fake
	s.Disorder, s.OutOfBand, s.OutOfBandData, s.Fake = false, false, false, false
	return s, lost
}

// Detect answers what the first bytes of a flow are, which decides which half
// of a strategy applies. It is shallower than the classifier's sniffing, as it
// runs on every first write.
func Detect(payload []byte) Payload {
	if len(payload) < 5 {
		return PayloadUnknown
	}
	if payload[0] == recordHandshake && len(payload) > recordHeader && payload[recordHeader] == handshakeClientHello {
		return PayloadTLS
	}
	// A QUIC long header, fixed bit and initial type bits, with a non-zero version.
	if payload[0]&0xf0 == 0xc0 && (payload[1]|payload[2]|payload[3]|payload[4]) != 0 {
		return PayloadQUIC
	}
	if isRequestLine(payload) {
		return PayloadHTTP
	}
	return PayloadUnknown
}

const handshakeClientHello = 0x01

// HTTPMethods are the ones a request line may start with, space included.
var HTTPMethods = [][]byte{
	[]byte("GET "),
	[]byte("POST "),
	[]byte("HEAD "),
	[]byte("PUT "),
	[]byte("DELETE "),
	[]byte("OPTIONS "),
	[]byte("PATCH "),
	[]byte("CONNECT "),
	[]byte("TRACE "),
}

func isRequestLine(payload []byte) bool {
	for _, method := range HTTPMethods {
		if len(payload) >= len(method) && string(payload[:len(method)]) == string(method) {
			return true
		}
	}
	return false
}
