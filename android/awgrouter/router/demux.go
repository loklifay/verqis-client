package router

import (
	"sync"
	"sync/atomic"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
)

// Offset is the headroom every buffer carries in front of the packet, where
// AmneziaWG writes its transport header and the Linux tun device its virtio header.
const Offset = device.MessageTransportHeaderSize

const (
	// Held datagrams per flow and the hold time, past which the default direction applies.
	holdPackets  = 4
	holdLifetime = 2 * time.Second
)

// Sink takes the packets the demultiplexer routed to a terminating stack. The
// packet must not be retained: the buffer belongs to the reader.
type Sink interface {
	Inject(packet []byte)
}

// Demux is the fork in the data path. It reads the descriptor and sends each
// packet raw into AmneziaWG, or into a stack that terminates it and reopens it
// on a protected socket. The tunnel branch never meets a TCP stack.
type Demux struct {
	device   tun.Device
	tunnel   *Device
	direct   Sink
	slow     Sink
	table    *Conntrack
	decider  Decider
	delivery Delivery
	gate     Gate
	log      func(string)
	now      func() time.Time

	mutex   sync.Mutex
	pending map[Flow][][]byte
	since   map[Flow]time.Time
	slowSet map[Flow]struct{}

	// Runs while anything is held.
	expiry *time.Timer

	// The second [Demux.refuse] is counting in, and how many it was asked for.
	refusing time.Time
	refusals int

	// One-element write slices for [Demux.Deliver], which runs per peer goroutine.
	batches sync.Pool

	held          atomic.Int64
	dropped       atomic.Int64
	undeliverable atomic.Int64
	blocked       atomic.Int64
	givenUp       atomic.Int64
	unsolicited   atomic.Int64

	closeOnce sync.Once
	closed    chan struct{}
	finished  chan struct{}
}

func NewDemux(
	descriptor tun.Device,
	tunnel *Device,
	direct Sink,
	slow Sink,
	table *Conntrack,
	decider Decider,
	delivery Delivery,
	gate Gate,
	log func(string),
) *Demux {
	if log == nil {
		log = func(string) {}
	}
	return &Demux{
		device:   descriptor,
		tunnel:   tunnel,
		direct:   direct,
		slow:     slow,
		table:    table,
		decider:  decider,
		delivery: delivery,
		gate:     gate,
		log:      log,
		now:      time.Now,
		pending:  make(map[Flow][][]byte),
		since:    make(map[Flow]time.Time),
		slowSet:  make(map[Flow]struct{}),
		closed:   make(chan struct{}),
		finished: make(chan struct{}),
	}
}

// Run reads the descriptor until it is closed. It owns one thread and blocks
// on nothing else: a stalled peer drops packets rather than stopping the rest.
func (d *Demux) Run() {
	defer close(d.finished)

	batch := max(d.device.BatchSize(), 1)
	mtu, err := d.device.MTU()
	if err != nil || mtu <= 0 {
		mtu = device.DefaultMTU
	}

	buffers := make([][]byte, batch)
	sizes := make([]int, batch)
	for index := range buffers {
		buffers[index] = make([]byte, Offset+mtu+Offset)
	}

	for {
		count, err := d.device.Read(buffers, sizes, Offset)
		if err != nil {
			select {
			case <-d.closed:
			default:
				d.log("the tunnel descriptor stopped answering")
			}
			return
		}
		for index := range count {
			if sizes[index] > 0 {
				d.route(buffers[index], sizes[index])
			}
		}
	}
}

// route decides where one outbound packet goes. Everything after the first
// packet of a flow costs a map lookup.
func (d *Demux) route(buffer []byte, size int) {
	packet := buffer[Offset : Offset+size]

	flow, parsed := ParseFlow(packet)
	if !parsed {
		if quoted, related := RelatedFlow(packet); related {
			d.routeError(quoted, buffer, size)
			return
		}
		direction, followed := d.directionOfUnparsed(packet)
		if d.gate != nil && !d.gate.AdmitUnparsed(packet, followed) {
			d.forward(DirectionBlock, buffer, size)
			return
		}
		d.forward(direction, buffer, size)
		return
	}
	if direction, known := d.table.Lookup(flow); known {
		d.deliver(flow, direction, buffer, size)
		return
	}

	admission := Admitted
	if d.gate != nil {
		admission = d.gate.Admit(flow, packet, d.decider.StaysLocal(flow, PayloadOf(packet)))
	}
	if admission == Refused {
		d.block(flow, buffer, size)
		return
	}

	direction, verdict := d.decider.Decide(flow, PayloadOf(packet))
	if admission == AdmittedLocally {
		// The rules may have changed since the gate was asked.
		if verdict != VerdictForward || !direction.PastTheTunnel() {
			d.decider.Forget(flow)
			d.block(flow, buffer, size)
			return
		}
		direction = d.table.Settle(flow, direction)
		d.table.Confine(flow)
		d.deliver(flow, direction, buffer, size)
		return
	}
	// A stream whose flow expired comes back unknown with nothing to sniff, so it follows its destination.
	if verdict == VerdictSniff && !OpensConnection(packet) {
		if remembered, known := d.table.LookupTarget(flow.Target.Addr()); known {
			direction = remembered
		}
		verdict = VerdictForward
	}
	switch verdict {
	case VerdictHold:
		d.hold(flow, packet)

	case VerdictSniff:
		// Reading the name means answering the handshake, whichever way the flow goes.
		d.table.Remember(flow, DirectionDirect)
		d.direct.Inject(packet)

	default:
		direction = d.table.Settle(flow, direction)
		d.release(flow, direction)
		d.deliver(flow, direction, buffer, size)
	}
}

// block refuses a flow for itself alone, as the same address is carried for allowed apps.
func (d *Demux) block(flow Flow, buffer []byte, size int) {
	d.table.RememberFlow(flow, DirectionBlock)
	d.deliver(flow, DirectionBlock, buffer, size)
}

// deliver forwards a packet that has somewhere to go and drops one that does
// not. Either way the application hears of it at once: the stack resets a TCP
// connection, and [Demux.refuse] answers a datagram.
func (d *Demux) deliver(flow Flow, direction Direction, buffer []byte, size int) {
	packet := buffer[Offset : Offset+size]
	if direction == DirectionBlock {
		d.blocked.Add(1)
		if flow.Protocol == protocolTCP {
			d.direct.Inject(packet)
		} else {
			d.refuse(flow, packet)
		}
		return
	}
	if CanCarry(d.delivery, direction, flow.Target.Addr()) {
		d.forward(direction, buffer, size)
		return
	}
	if flow.Protocol == protocolTCP && direction != DirectionTunnel {
		d.forward(direction, buffer, size)
		return
	}
	d.undeliverable.Add(1)
	d.refuse(flow, packet)
}

// routeError sends an ICMP error the way the conversation it answers goes. It
// opens no flow and asks no rule, as the gate has no owner to ask.
func (d *Demux) routeError(quoted Flow, buffer []byte, size int) {
	packet := buffer[Offset : Offset+size]
	direction, known := d.table.Lookup(quoted)
	if !known {
		direction, _ = d.directionOfUnparsed(packet)
	}
	protocol, _ := transportSegment(packet)
	d.deliver(Flow{Protocol: protocol, Target: quoted.Source}, direction, buffer, size)
}

// directionOfUnparsed answers for a packet with no flow of its own: a non-first
// fragment, or a protocol without ports. It follows the last decision made
// about its destination and reports whether there was one.
func (d *Demux) directionOfUnparsed(packet []byte) (Direction, bool) {
	target, known := TargetOf(packet)
	if !known {
		return d.decider.Default(), false
	}
	if direction, remembered := d.table.LookupTarget(target); remembered {
		return direction, true
	}
	return d.decider.Default(), false
}

func (d *Demux) forward(direction Direction, buffer []byte, size int) {
	switch direction {
	case DirectionTunnel:
		d.intoTunnel(buffer[Offset : Offset+size])
	case DirectionBlock:
		// Reached by a packet with no flow of its own, so no handshake to answer.
		d.blocked.Add(1)
	default:
		d.direct.Inject(buffer[Offset : Offset+size])
	}
}

// intoTunnel hands one packet to the engine and drops it when there is none.
// A session without a tunnel refuses a policy that points into one.
func (d *Demux) intoTunnel(packet []byte) {
	if d.tunnel == nil || !d.tunnel.Send(packet) {
		d.dropped.Add(1)
	}
}

// hold keeps the datagrams of a flow whose name is still arriving, as a QUIC
// ClientHello can span packets. They are replayed after the decision.
func (d *Demux) hold(flow Flow, packet []byte) {
	owned := make([]byte, len(packet))
	copy(owned, packet)

	d.mutex.Lock()
	queued := append(d.pending[flow], owned)
	if _, waiting := d.since[flow]; !waiting {
		d.since[flow] = d.now()
	}
	overflowed := len(queued) > holdPackets
	if overflowed {
		delete(d.pending, flow)
		delete(d.since, flow)
	} else {
		d.pending[flow] = queued
		if d.expiry == nil {
			d.expiry = time.AfterFunc(holdLifetime, d.expireHeld)
		}
	}
	d.mutex.Unlock()

	if !overflowed {
		d.held.Add(1)
		return
	}

	d.decider.Forget(flow)
	direction := d.table.Settle(flow, d.decider.Undecided(flow.Target, flow.Protocol))
	d.givenUp.Add(1)
	d.log("a handshake outgrew its buffer; taking the default direction unless a rule forbids it")
	d.replay(flow, queued, direction)
}

// release replays what was held once the flow has a direction.
func (d *Demux) release(flow Flow, direction Direction) {
	d.mutex.Lock()
	queued := d.pending[flow]
	delete(d.pending, flow)
	delete(d.since, flow)
	d.mutex.Unlock()

	d.replay(flow, queued, direction)
}

func (d *Demux) replay(flow Flow, packets [][]byte, direction Direction) {
	if len(packets) == 0 {
		return
	}
	if direction == DirectionBlock {
		d.blocked.Add(int64(len(packets)))
		d.refuse(flow, packets[0])
		return
	}
	if !CanCarry(d.delivery, direction, flow.Target.Addr()) {
		d.undeliverable.Add(int64(len(packets)))
		d.refuse(flow, packets[0])
		return
	}
	for _, packet := range packets {
		if direction == DirectionTunnel {
			d.intoTunnel(packet)
			continue
		}
		d.direct.Inject(packet)
	}
}

// Expire forgets the flows of the table that went quiet.
func (d *Demux) Expire() { d.table.Expire() }

// expireHeld lets go of held flows whose wait has run out.
func (d *Demux) expireHeld() {
	select {
	case <-d.closed:
		return
	default:
	}
	now := d.now()

	d.mutex.Lock()
	var expired []Flow
	var next time.Duration
	for flow, since := range d.since {
		left := holdLifetime - now.Sub(since)
		if left <= 0 {
			expired = append(expired, flow)
		} else if next == 0 || left < next {
			next = left
		}
	}
	d.expiry = nil
	if next > 0 {
		d.expiry = time.AfterFunc(next, d.expireHeld)
	}
	queued := make([][][]byte, 0, len(expired))
	for _, flow := range expired {
		queued = append(queued, d.pending[flow])
		delete(d.pending, flow)
		delete(d.since, flow)
	}
	d.mutex.Unlock()

	for index, flow := range expired {
		d.decider.Forget(flow)
		d.replay(flow, queued[index], d.table.Settle(flow, d.decider.Undecided(flow.Target, flow.Protocol)))
	}
	if len(expired) > 0 {
		d.givenUp.Add(int64(len(expired)))
		d.log("a handshake did not finish in time; taking the default direction unless a rule forbids it")
	}
}

// Deliver takes a packet AmneziaWG decrypted and puts it where it belongs:
// almost always straight into the descriptor, and into the stack that dialled
// it when the flow is one the slow path opened inside the tunnel.
func (d *Demux) Deliver(buffer []byte, offset int) error {
	packet := buffer[offset:]

	if flow, parsed := ParseFlow(packet); parsed {
		opened := flow.Reversed()
		if d.isSlow(opened) {
			d.slow.Inject(packet)
			return nil
		}
		// Only answers to this device's own questions may teach the rules an address.
		if d.returnPath(flow) && opened.IsDNS() {
			d.decider.ObserveDNS(PayloadOf(packet))
		}
	} else if quoted, related := RelatedFlow(packet); related && d.isSlow(quoted) {
		// Path MTU discovery of a slow-path connection lives in its stack.
		d.slow.Inject(packet)
		return nil
	}
	batch, _ := d.batches.Get().(*[1][]byte)
	if batch == nil {
		batch = new([1][]byte)
	}
	batch[0] = buffer
	_, err := d.device.Write(batch[:], offset)
	batch[0] = nil
	d.batches.Put(batch)
	return err
}

// returnPath records a conversation opened from the far side so its answers go
// back into the tunnel, and reports whether the device opened it. Without the
// record a rule about the address could send the answer past the tunnel.
func (d *Demux) returnPath(flow Flow) bool {
	if _, known := d.table.Lookup(flow); known {
		return true
	}
	d.table.RememberFlow(flow.Reversed(), DirectionTunnel)
	d.unsolicited.Add(1)
	return false
}

// RegisterSlow marks a connection the slow path dialled inside the tunnel, in
// the orientation it was opened: what comes back is its reverse.
func (d *Demux) RegisterSlow(flow Flow) {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	d.slowSet[flow] = struct{}{}
}

func (d *Demux) ForgetSlow(flow Flow) {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	delete(d.slowSet, flow)
}

func (d *Demux) isSlow(flow Flow) bool {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	_, known := d.slowSet[flow]
	return known
}

func (d *Demux) Held() int64    { return d.held.Load() }
func (d *Demux) Dropped() int64 { return d.dropped.Load() }

// Undeliverable is how many packets were thrown away because neither branch
// carries their address family.
func (d *Demux) Undeliverable() int64 { return d.undeliverable.Load() }

// Blocked is how many packets a rule refused, as opposed to
// [Demux.Undeliverable] where there was nowhere to go.
func (d *Demux) Blocked() int64 { return d.blocked.Load() }

// Unsolicited is how many conversations arrived from the tunnel that nothing on
// this device had opened.
func (d *Demux) Unsolicited() int64 { return d.unsolicited.Load() }

// GivenUp is how many flows took the default direction because their name never
// finished arriving, so a rule did not act.
func (d *Demux) GivenUp() int64 { return d.givenUp.Load() }

func (d *Demux) Close() {
	d.closeOnce.Do(func() {
		close(d.closed)
		d.mutex.Lock()
		defer d.mutex.Unlock()
		if d.expiry != nil {
			d.expiry.Stop()
		}
	})
}

// Wait blocks until the read loop has stopped, so the stacks it writes into can
// be closed. The descriptor has to be closed first, which ends the loop.
func (d *Demux) Wait(limit time.Duration) {
	select {
	case <-d.finished:
	case <-time.After(limit):
	}
}
