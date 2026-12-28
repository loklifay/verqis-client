package router

import (
	"encoding/binary"
	"net/netip"
	"os"
	"sync"
	"testing"
	"testing/synctest"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
)

// fakeDescriptor stands in for the one the system hands over. It answers with
// the packets a test queues and records what was written back to it.
type fakeDescriptor struct {
	inbound chan []byte

	mutex   sync.Mutex
	written [][]byte
	closed  bool
}

var _ tun.Device = (*fakeDescriptor)(nil)

func newFakeDescriptor() *fakeDescriptor {
	return &fakeDescriptor{inbound: make(chan []byte, 16)}
}

func (f *fakeDescriptor) Read(bufs [][]byte, sizes []int, offset int) (int, error) {
	packet, open := <-f.inbound
	if !open {
		return 0, os.ErrClosed
	}
	sizes[0] = copy(bufs[0][offset:], packet)
	return 1, nil
}

func (f *fakeDescriptor) Write(bufs [][]byte, offset int) (int, error) {
	f.mutex.Lock()
	defer f.mutex.Unlock()
	for _, buffer := range bufs {
		f.written = append(f.written, append([]byte(nil), buffer[offset:]...))
	}
	return len(bufs), nil
}

func (f *fakeDescriptor) Packets() [][]byte {
	f.mutex.Lock()
	defer f.mutex.Unlock()
	return append([][]byte(nil), f.written...)
}

func (f *fakeDescriptor) MTU() (int, error)        { return 1280, nil }
func (f *fakeDescriptor) Name() (string, error)    { return "tun0", nil }
func (f *fakeDescriptor) Events() <-chan tun.Event { return nil }
func (f *fakeDescriptor) BatchSize() int           { return 1 }
func (f *fakeDescriptor) File() *os.File           { return nil }

func (f *fakeDescriptor) Close() error {
	f.mutex.Lock()
	defer f.mutex.Unlock()
	if !f.closed {
		f.closed = true
		close(f.inbound)
	}
	return nil
}

// recordingSink is a terminating stack as the demultiplexer sees it.
type recordingSink struct {
	mutex   sync.Mutex
	packets [][]byte
}

func (s *recordingSink) Inject(packet []byte) {
	s.mutex.Lock()
	defer s.mutex.Unlock()
	s.packets = append(s.packets, append([]byte(nil), packet...))
}

func (s *recordingSink) Packets() [][]byte {
	s.mutex.Lock()
	defer s.mutex.Unlock()
	return append([][]byte(nil), s.packets...)
}

// scriptedDecider answers what a test tells it to, and counts how often it was asked.
type scriptedDecider struct {
	fallback Direction
	answers  []answer

	unread map[netip.AddrPort]Direction
	local  bool

	mutex     sync.Mutex
	asked     int
	observed  [][]byte
	forgotten []Flow

	// Called before each question is answered, outside the lock, to hold one decision against another.
	before func(index int)
}

type answer struct {
	direction Direction
	verdict   Verdict
}

func (d *scriptedDecider) Decide(Flow, []byte) (Direction, Verdict) {
	d.mutex.Lock()
	defer d.mutex.Unlock()

	asked := d.asked
	index := min(d.asked, len(d.answers)-1)
	d.asked++
	before := d.before
	d.mutex.Unlock()
	if before != nil {
		before(asked)
	}
	d.mutex.Lock()
	if len(d.answers) == 0 {
		return d.fallback, VerdictForward
	}
	return d.answers[index].direction, d.answers[index].verdict
}

func (d *scriptedDecider) StaysLocal(Flow, []byte) bool { return d.local }

func (d *scriptedDecider) ForName(string, netip.AddrPort) Direction { return d.fallback }
func (d *scriptedDecider) Default() Direction                       { return d.fallback }

func (d *scriptedDecider) Undecided(target netip.AddrPort, _ uint8) Direction {
	if direction, known := d.unread[target]; known {
		return direction
	}
	return d.fallback
}

func (d *scriptedDecider) Forget(flow Flow) {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	d.forgotten = append(d.forgotten, flow)
}

func (d *scriptedDecider) ObserveDNS(payload []byte) {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	d.observed = append(d.observed, append([]byte(nil), payload...))
}

func (d *scriptedDecider) Asked() int {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	return d.asked
}

func (d *scriptedDecider) Observed() [][]byte {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	return append([][]byte(nil), d.observed...)
}

type harness struct {
	descriptor *fakeDescriptor
	tunnel     *Device
	direct     *recordingSink
	slow       *recordingSink
	decider    *scriptedDecider
	demux      *Demux
	now        time.Time
}

func newHarness(t *testing.T, decider *scriptedDecider) *harness {
	return newHarnessWith(t, decider, nil)
}

func newHarnessWith(t *testing.T, decider *scriptedDecider, delivery Delivery) *harness {
	return newHarnessGated(t, decider, delivery, nil)
}

func newHarnessGated(t *testing.T, decider *scriptedDecider, delivery Delivery, gate Gate) *harness {
	t.Helper()

	setup := &harness{
		descriptor: newFakeDescriptor(),
		tunnel:     NewDevice("awg0", 1280),
		direct:     &recordingSink{},
		slow:       &recordingSink{},
		decider:    decider,
		now:        time.Unix(1_700_000_000, 0),
	}
	setup.demux = NewDemux(
		setup.descriptor,
		setup.tunnel,
		setup.direct,
		setup.slow,
		NewConntrack(64, time.Minute, 30*time.Minute),
		decider,
		delivery,
		gate,
		nil,
	)
	setup.demux.now = func() time.Time { return setup.now }

	go setup.demux.Run()
	t.Cleanup(func() {
		setup.demux.Close()
		setup.descriptor.Close()
		setup.demux.Wait(time.Second)
		setup.tunnel.Close()
	})
	return setup
}

// send queues one outbound packet and waits for the loop to have handled it.
func (h *harness) send(t *testing.T, packet []byte, until func() bool) {
	t.Helper()
	h.descriptor.inbound <- packet

	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if until() {
			return
		}
		time.Sleep(time.Millisecond)
	}
	t.Fatal("the demultiplexer did not act on the packet in time")
}

// queued is how many packets are waiting for AmneziaWG to pick them up.
func (h *harness) queued() int { return len(h.tunnel.outbound) }

// tunnelled reads what was queued for AmneziaWG.
func (h *harness) tunnelled(count int) [][]byte {
	packets := make([][]byte, 0, count)
	buffers := [][]byte{make([]byte, Offset+1280)}
	sizes := make([]int, 1)
	for range count {
		if _, err := h.tunnel.Read(buffers, sizes, Offset); err != nil {
			return packets
		}
		packets = append(packets, append([]byte(nil), buffers[0][Offset:Offset+sizes[0]]...))
	}
	return packets
}

func tcp(source, target string, sourcePort, targetPort uint16, payload []byte) []byte {
	return tcpFlagged(source, target, sourcePort, targetPort, flagSyn, payload)
}

func tcpFlagged(source, target string, sourcePort, targetPort uint16, flags byte, payload []byte) []byte {
	segment := make([]byte, 20+len(payload))
	binary.BigEndian.PutUint16(segment[0:2], sourcePort)
	binary.BigEndian.PutUint16(segment[2:4], targetPort)
	segment[12] = 5 << 4
	segment[13] = flags
	copy(segment[20:], payload)
	return ipv4(protocolTCP, source, target, segment, 0)
}

func udp(source, target string, sourcePort, targetPort uint16, payload []byte) []byte {
	datagram := make([]byte, 8+len(payload))
	binary.BigEndian.PutUint16(datagram[0:2], sourcePort)
	binary.BigEndian.PutUint16(datagram[2:4], targetPort)
	copy(datagram[8:], payload)
	return ipv4(protocolUDP, source, target, datagram, 0)
}

func TestAFlowIsDecidedOnceAndForwardedRaw(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionDirect}
	decider.answers = []answer{{DirectionTunnel, VerdictForward}}
	setup := newHarness(t, decider)

	first := tcp("10.8.1.2", "198.51.100.7", 51234, 443, []byte("one"))
	second := tcp("10.8.1.2", "198.51.100.7", 51234, 443, []byte("two"))

	setup.send(t, first, func() bool { return decider.Asked() == 1 })
	setup.send(t, second, func() bool { return setup.queued() == 2 })
	packets := setup.tunnelled(2)

	if decider.Asked() != 1 {
		t.Errorf("the classifier was asked %d times for one flow", decider.Asked())
	}
	if len(packets) != 2 {
		t.Fatalf("the tunnel received %d packets", len(packets))
	}
	if string(packets[0]) != string(first) || string(packets[1]) != string(second) {
		t.Error("a packet reached the tunnel changed")
	}
	if len(setup.direct.Packets()) != 0 {
		t.Error("a tunnelled flow reached the terminating stack")
	}
}

func TestADirectFlowIsTerminated(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionTunnel}
	decider.answers = []answer{{DirectionDirect, VerdictForward}}
	setup := newHarness(t, decider)

	packet := tcp("10.8.1.2", "198.51.100.7", 51234, 443, nil)
	setup.send(t, packet, func() bool { return len(setup.direct.Packets()) == 1 })

	if got := setup.direct.Packets()[0]; string(got) != string(packet) {
		t.Error("the packet reached the stack changed")
	}
}

func TestASniffedFlowGoesToTheStack(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionTunnel}
	decider.answers = []answer{{DirectionTunnel, VerdictSniff}}
	setup := newHarness(t, decider)

	setup.send(t, tcp("10.8.1.2", "198.51.100.7", 51234, 443, nil), func() bool {
		return len(setup.direct.Packets()) == 1
	})
	setup.send(t, tcp("10.8.1.2", "198.51.100.7", 51234, 443, []byte("hello")), func() bool {
		return len(setup.direct.Packets()) == 2
	})

	if decider.Asked() != 1 {
		t.Errorf("the classifier was asked %d times", decider.Asked())
	}
}

func TestTheMiddleOfAForgottenStreamIsNotSniffed(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionDirect}
	decider.answers = []answer{
		{DirectionTunnel, VerdictForward},
		{DirectionDirect, VerdictSniff},
	}
	setup := newHarness(t, decider)

	opening := tcp("10.8.1.2", "198.51.100.7", 51234, 443, nil)
	setup.send(t, opening, func() bool { return setup.queued() == 1 })
	setup.tunnelled(1)

	flow, _ := ParseFlow(opening)
	setup.demux.table.Forget(flow)

	continued := tcpFlagged("10.8.1.2", "198.51.100.7", 51234, 443, flagAck, []byte("more"))
	setup.send(t, continued, func() bool { return setup.queued() == 1 })

	if packets := setup.direct.Packets(); len(packets) != 0 {
		t.Errorf("the middle of a stream reached the terminating stack %d times", len(packets))
	}
	if got := setup.tunnelled(1); len(got) != 1 || string(got[0]) != string(continued) {
		t.Error("the packet did not follow its destination into the tunnel")
	}
}

func TestHeldDatagramsAreReplayedInOrder(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionDirect}
	decider.answers = []answer{
		{DirectionDirect, VerdictHold},
		{DirectionTunnel, VerdictForward},
	}
	setup := newHarness(t, decider)

	first := udp("10.8.1.2", "198.51.100.7", 51234, 443, []byte("initial one"))
	second := udp("10.8.1.2", "198.51.100.7", 51234, 443, []byte("initial two"))

	setup.send(t, first, func() bool { return setup.demux.Held() == 1 })
	if len(setup.direct.Packets()) != 0 {
		t.Fatal("a held datagram was forwarded")
	}

	setup.send(t, second, func() bool { return decider.Asked() == 2 })
	packets := setup.tunnelled(2)

	if len(packets) != 2 {
		t.Fatalf("the tunnel received %d packets", len(packets))
	}
	if string(packets[0]) != string(first) || string(packets[1]) != string(second) {
		t.Error("the held datagrams were replayed out of order")
	}
}

func TestAHoldThatOverflowsTakesTheDefault(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionTunnel}
	decider.answers = []answer{{DirectionDirect, VerdictHold}}
	setup := newHarness(t, decider)

	for index := range holdPackets + 1 {
		payload := []byte{byte(index)}
		setup.send(t, udp("10.8.1.2", "198.51.100.7", 51234, 443, payload), func() bool {
			return decider.Asked() == index+1
		})
	}
	packets := setup.tunnelled(holdPackets + 1)
	if len(packets) != holdPackets+1 {
		t.Fatalf("the tunnel received %d packets", len(packets))
	}
}

func TestAForgottenHoldIsReleasedBySweeping(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionTunnel}
	decider.answers = []answer{{DirectionDirect, VerdictHold}}
	setup := newHarness(t, decider)

	packet := udp("10.8.1.2", "198.51.100.7", 51234, 443, []byte("initial"))
	setup.send(t, packet, func() bool { return setup.demux.Held() == 1 })

	setup.now = setup.now.Add(holdLifetime + time.Second)
	setup.demux.expireHeld()

	if packets := setup.tunnelled(1); len(packets) != 1 {
		t.Fatalf("the held datagram was not released: %d packets", len(packets))
	}
}

func TestAHeldFlowIsReleasedWhenItsOwnWaitRunsOut(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		decider := &scriptedDecider{fallback: DirectionDirect}
		decider.answers = []answer{{DirectionDirect, VerdictHold}}
		setup := newHarness(t, decider)
		setup.demux.now = time.Now
		hold := func(port uint16) {
			t.Helper()
			setup.descriptor.inbound <- udp("10.8.1.2", "198.51.100.7", port, 443, []byte("initial"))
			synctest.Wait()
		}
		released := func(want int) {
			t.Helper()
			synctest.Wait()
			if got := len(setup.direct.Packets()); got != want {
				t.Fatalf("%d held datagrams were released, want %d", got, want)
			}
		}

		hold(51234)
		time.Sleep(holdLifetime / 2)
		hold(51235)
		released(0)
		time.Sleep(holdLifetime / 2)
		released(1)
		time.Sleep(holdLifetime / 2)
		released(2)

		hold(51236)
		setup.demux.Close()
		time.Sleep(2 * holdLifetime)
		released(2)
	})
}

func TestAHoldGivenUpGoesTheWayOfItsAddress(t *testing.T) {
	for _, datagrams := range []int{1, holdPackets + 1} {
		decider := &scriptedDecider{fallback: DirectionDirect}
		decider.answers = []answer{{DirectionDirect, VerdictHold}}
		decider.unread = map[netip.AddrPort]Direction{netip.MustParseAddrPort("198.51.100.7:443"): DirectionTunnel}
		setup := newHarness(t, decider)

		released := func() int { return setup.queued() + len(setup.direct.Packets()) }
		for index := range datagrams {
			packet := udp("10.8.1.2", "198.51.100.7", 51234, 443, []byte{byte(index)})
			setup.send(t, packet, func() bool {
				return setup.demux.Held() == int64(index+1) || released() == datagrams
			})
		}
		setup.now = setup.now.Add(holdLifetime + time.Second)
		setup.demux.expireHeld()

		if queued := setup.queued(); queued != datagrams {
			t.Errorf("%d of %d held datagrams went into the tunnel", queued, datagrams)
		}
	}
}

func TestAHoldDecidedWhileTheSweepGivesUpGoesOneWay(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionDirect}
	decider.answers = []answer{{DirectionDirect, VerdictHold}, {DirectionTunnel, VerdictForward}}
	entered, proceed := make(chan struct{}), make(chan struct{})
	decider.before = func(index int) {
		if index == 1 {
			close(entered)
			<-proceed
		}
	}
	setup := newHarness(t, decider)

	setup.send(t, udp("10.8.1.2", "198.51.100.7", 51234, 443, []byte("first")), func() bool {
		return setup.demux.Held() == 1
	})
	setup.descriptor.inbound <- udp("10.8.1.2", "198.51.100.7", 51234, 443, []byte("last"))
	<-entered
	setup.now = setup.now.Add(holdLifetime + time.Second)
	setup.demux.expireHeld()
	close(proceed)

	deadline := time.Now().Add(2 * time.Second)
	for len(setup.direct.Packets()) < 2 && setup.queued() == 0 && time.Now().Before(deadline) {
		time.Sleep(time.Millisecond)
	}
	time.Sleep(20 * time.Millisecond)
	if direct, tunnelled := len(setup.direct.Packets()), setup.queued(); direct != 2 || tunnelled != 0 {
		t.Errorf("%d datagrams went past the tunnel and %d into it", direct, tunnelled)
	}
}

func TestAFragmentFollowsItsDestination(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionDirect}
	decider.answers = []answer{{DirectionTunnel, VerdictForward}}
	setup := newHarness(t, decider)

	setup.send(t, tcp("10.8.1.2", "198.51.100.7", 51234, 443, nil), func() bool {
		return decider.Asked() == 1
	})
	fragment := ipv4(protocolTCP, "10.8.1.2", "198.51.100.7", make([]byte, 40), 0x0100)
	setup.send(t, fragment, func() bool { return setup.queued() == 2 })

	packets := setup.tunnelled(2)
	if len(packets) != 2 {
		t.Fatalf("the tunnel received %d packets", len(packets))
	}
	if decider.Asked() != 1 {
		t.Errorf("the fragment was classified on its own: %d", decider.Asked())
	}
}

func TestDecryptedPacketsAreDemultiplexedToo(t *testing.T) {
	setup := newHarness(t, &scriptedDecider{fallback: DirectionTunnel})

	ordinary := tcp("198.51.100.7", "10.8.1.2", 443, 51234, []byte("answer"))
	buffer := make([]byte, Offset+len(ordinary))
	copy(buffer[Offset:], ordinary)
	if err := setup.demux.Deliver(buffer, Offset); err != nil {
		t.Fatal(err)
	}
	if packets := setup.descriptor.Packets(); len(packets) != 1 {
		t.Fatalf("the descriptor received %d packets", len(packets))
	}

	slowFlow := Flow{
		Protocol: protocolTCP,
		Source:   netip.MustParseAddrPort("10.8.1.2:40000"),
		Target:   netip.MustParseAddrPort("198.51.100.9:443"),
	}
	setup.demux.RegisterSlow(slowFlow)

	slowPacket := tcp("198.51.100.9", "10.8.1.2", 443, 40000, []byte("answer"))
	buffer = make([]byte, Offset+len(slowPacket))
	copy(buffer[Offset:], slowPacket)
	if err := setup.demux.Deliver(buffer, Offset); err != nil {
		t.Fatal(err)
	}

	if packets := setup.slow.Packets(); len(packets) != 1 {
		t.Fatalf("the tunnel-side stack received %d packets", len(packets))
	}
	if packets := setup.descriptor.Packets(); len(packets) != 1 {
		t.Error("a slow-path answer reached the application")
	}

	setup.demux.ForgetSlow(slowFlow)
	if err := setup.demux.Deliver(buffer, Offset); err != nil {
		t.Fatal(err)
	}
	if packets := setup.descriptor.Packets(); len(packets) != 2 {
		t.Error("a flow that ended did not go back to the descriptor")
	}
}

func TestAnswersFromTheTunnelAreObserved(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionTunnel}
	setup := newHarness(t, decider)
	setup.send(t, udp("10.8.1.2", "10.8.1.1", 51234, 53, []byte("a question")),
		func() bool { return setup.queued() == 1 })

	response := udp("10.8.1.1", "10.8.1.2", 53, 51234, []byte("a response"))
	buffer := make([]byte, Offset+len(response))
	copy(buffer[Offset:], response)
	if err := setup.demux.Deliver(buffer, Offset); err != nil {
		t.Fatal(err)
	}

	observed := decider.Observed()
	if len(observed) != 1 || string(observed[0]) != "a response" {
		t.Fatalf("observed = %q", observed)
	}

	other := udp("198.51.100.7", "10.8.1.2", 443, 51234, []byte("not a response"))
	buffer = make([]byte, Offset+len(other))
	copy(buffer[Offset:], other)
	setup.demux.Deliver(buffer, Offset)

	if len(decider.Observed()) != 1 {
		t.Error("something that is not a DNS answer was read as one")
	}
}

func TestAnUnsolicitedAnswerIsNotObserved(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionTunnel}
	setup := newHarness(t, decider)

	forged := udp("10.8.1.1", "10.8.1.2", 53, 51234, []byte("a forged answer"))
	buffer := make([]byte, Offset+len(forged))
	copy(buffer[Offset:], forged)
	if err := setup.demux.Deliver(buffer, Offset); err != nil {
		t.Fatal(err)
	}

	if observed := decider.Observed(); len(observed) != 0 {
		t.Errorf("an unsolicited answer was observed: %q", observed)
	}
}

func TestAnAnswerToTheSlowPathIsNotObservedTwice(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionTunnel}
	setup := newHarness(t, decider)

	setup.demux.RegisterSlow(Flow{
		Protocol: protocolUDP,
		Source:   netip.MustParseAddrPort("10.8.1.2:40000"),
		Target:   netip.MustParseAddrPort("10.8.1.1:53"),
	})
	response := udp("10.8.1.1", "10.8.1.2", 53, 40000, []byte("a response"))
	buffer := make([]byte, Offset+len(response))
	copy(buffer[Offset:], response)
	if err := setup.demux.Deliver(buffer, Offset); err != nil {
		t.Fatal(err)
	}

	if packets := setup.slow.Packets(); len(packets) != 1 {
		t.Fatalf("the tunnel-side stack received %d packets", len(packets))
	}
	if observed := decider.Observed(); len(observed) != 0 {
		t.Errorf("observed = %q", observed)
	}
}

func TestAConversationOpenedFromOutsideIsAnsweredIntoTheTunnel(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionDirect}
	setup := newHarness(t, decider)

	knock := tcp("203.0.113.9", "10.8.1.2", 54321, 51501, nil)
	buffer := make([]byte, Offset+len(knock))
	copy(buffer[Offset:], knock)
	if err := setup.demux.Deliver(buffer, Offset); err != nil {
		t.Fatal(err)
	}
	if packets := setup.descriptor.Packets(); len(packets) != 1 {
		t.Fatalf("the descriptor received %d packets", len(packets))
	}
	if setup.demux.Unsolicited() != 1 {
		t.Errorf("unsolicited = %d", setup.demux.Unsolicited())
	}

	answer := tcpFlagged("10.8.1.2", "203.0.113.9", 51501, 54321, flagSyn|flagAck, nil)
	setup.send(t, answer, func() bool {
		return setup.queued() == 1 || len(setup.direct.Packets()) == 1
	})

	if packets := setup.direct.Packets(); len(packets) != 0 {
		t.Fatal("the answer to a knock was terminated past the tunnel")
	}
	if decider.Asked() != 0 {
		t.Error("the answer to a knock was decided by the rules")
	}
}

func TestAnICMPErrorFollowsTheConversationItAnswers(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionDirect}
	gate := NewOwnerGate(func(uint8, netip.AddrPort, netip.AddrPort, bool) Admission { return Refused })
	setup := newHarnessGated(t, decider, nil, gate)

	knock := udp("203.0.113.9", "10.8.1.2", 54321, 51501, []byte("a knock"))
	buffer := make([]byte, Offset+len(knock))
	copy(buffer[Offset:], knock)
	if err := setup.demux.Deliver(buffer, Offset); err != nil {
		t.Fatal(err)
	}

	refusal := ipv4(protocolICMP, "10.8.1.2", "203.0.113.9", icmpError(icmpUnreachable, knock), 0)
	setup.send(t, refusal, func() bool {
		return setup.queued() == 1 || len(setup.direct.Packets()) == 1
	})

	if got := setup.tunnelled(1); len(got) != 1 || string(got[0]) != string(refusal) {
		t.Fatal("the refusal did not reach the tunnel unchanged")
	}
	if decider.Asked() != 0 {
		t.Error("an ICMP error was decided by the rules")
	}
	if setup.demux.Blocked() != 0 {
		t.Error("an ICMP error was refused by the gate")
	}
}

func TestAnICMPErrorAboutTheSlowPathReachesItsStack(t *testing.T) {
	setup := newHarness(t, &scriptedDecider{fallback: DirectionTunnel})
	setup.demux.RegisterSlow(Flow{
		Protocol: protocolTCP,
		Source:   netip.MustParseAddrPort("10.8.1.2:40000"),
		Target:   netip.MustParseAddrPort("198.51.100.9:443"),
	})

	for _, quoted := range [][]byte{
		tcp("10.8.1.2", "198.51.100.9", 40000, 443, nil),
		tcp("10.8.1.2", "198.51.100.7", 51234, 443, nil),
	} {
		tooBig := ipv4(protocolICMP, "10.8.1.1", "10.8.1.2", icmpError(icmpUnreachable, quoted), 0)
		buffer := make([]byte, Offset+len(tooBig))
		copy(buffer[Offset:], tooBig)
		if err := setup.demux.Deliver(buffer, Offset); err != nil {
			t.Fatal(err)
		}
	}

	if packets := setup.slow.Packets(); len(packets) != 1 {
		t.Errorf("the tunnel-side stack received %d packets", len(packets))
	}
	if packets := setup.descriptor.Packets(); len(packets) != 1 {
		t.Errorf("the descriptor received %d packets", len(packets))
	}
	if setup.demux.Unsolicited() != 0 {
		t.Errorf("unsolicited = %d", setup.demux.Unsolicited())
	}
}

func TestAKnockDoesNotDecideForWhatTheDeviceOpens(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionDirect}
	decider.answers = []answer{{DirectionDirect, VerdictForward}}
	setup := newHarness(t, decider)

	knock := tcp("203.0.113.9", "10.8.1.2", 54321, 51501, nil)
	buffer := make([]byte, Offset+len(knock))
	copy(buffer[Offset:], knock)
	if err := setup.demux.Deliver(buffer, Offset); err != nil {
		t.Fatal(err)
	}

	opened := tcp("10.8.1.2", "203.0.113.9", 40000, 443, nil)
	setup.send(t, opened, func() bool {
		return len(setup.direct.Packets()) == 1 || setup.queued() == 1
	})

	if setup.queued() != 0 {
		t.Error("a flow the device opened followed a knock instead of the rules")
	}
	if packets := setup.direct.Packets(); len(packets) != 1 {
		t.Errorf("the stack received %d packets", len(packets))
	}
}

func TestAnUndeliverableDatagramIsRefused(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionDirect}
	decider.answers = []answer{{DirectionDirect, VerdictForward}}
	setup := newHarnessWith(t, decider, onlyIPv4{})

	datagram := ipv6(protocolUDP, "fd00::2", "2606:4700::1111", udpSegment(51234, 443, []byte("one")))

	setup.send(t, datagram, func() bool { return len(setup.descriptor.Packets()) == 1 })

	if got := setup.demux.Undeliverable(); got != 1 {
		t.Errorf("%d packets are counted as undeliverable", got)
	}
	if got := len(setup.direct.Packets()); got != 0 {
		t.Errorf("the terminating stack was given %d packets it could not deliver", got)
	}
	if setup.queued() != 0 {
		t.Errorf("the tunnel was given %d packets of a family it has no address for", setup.queued())
	}
}

func TestAnUndeliverableStreamStillReachesTheStack(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionDirect}
	decider.answers = []answer{{DirectionDirect, VerdictForward}}
	setup := newHarnessWith(t, decider, onlyIPv4{})

	segment := make([]byte, 20)
	binary.BigEndian.PutUint16(segment[0:2], 51234)
	binary.BigEndian.PutUint16(segment[2:4], 443)
	segment[12] = 5 << 4
	stream := ipv6(protocolTCP, "fd00::2", "2606:4700::1111", segment)

	setup.send(t, stream, func() bool { return len(setup.direct.Packets()) == 1 })

	if setup.demux.Undeliverable() != 0 {
		t.Error("a stream was dropped instead of being left for the reset")
	}
}

func TestAnUndeliverableStreamIntoTheTunnelIsDropped(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionTunnel}
	decider.answers = []answer{{DirectionTunnel, VerdictForward}}
	setup := newHarnessWith(t, decider, onlyIPv4{})

	segment := make([]byte, 20)
	binary.BigEndian.PutUint16(segment[0:2], 51234)
	binary.BigEndian.PutUint16(segment[2:4], 443)
	segment[12] = 5 << 4
	stream := ipv6(protocolTCP, "fd00::2", "2606:4700::1111", segment)

	setup.send(t, stream, func() bool { return setup.demux.Undeliverable() == 1 })

	if setup.queued() != 0 {
		t.Errorf("the tunnel was given %d packets it has no address family for", setup.queued())
	}
}

// onlyIPv4 is a device whose tunnel and whose network both stop at IPv4.
type onlyIPv4 struct{}

func (onlyIPv4) CanTunnel(address netip.Addr) bool { return address.Unmap().Is4() }
func (onlyIPv4) CanBypass(address netip.Addr) bool { return address.Unmap().Is4() }

func udpSegment(sourcePort, targetPort uint16, payload []byte) []byte {
	datagram := make([]byte, 8+len(payload))
	binary.BigEndian.PutUint16(datagram[0:2], sourcePort)
	binary.BigEndian.PutUint16(datagram[2:4], targetPort)
	copy(datagram[8:], payload)
	return datagram
}

func TestARefusedStreamReachesTheStackForItsReset(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionDirect}
	decider.answers = []answer{{DirectionBlock, VerdictForward}}
	setup := newHarness(t, decider)

	packet := tcp("10.8.1.2", "198.51.100.7", 51234, 443, nil)
	setup.send(t, packet, func() bool { return len(setup.direct.Packets()) == 1 })

	if setup.demux.Blocked() != 1 {
		t.Errorf("the demultiplexer counted %d refusals", setup.demux.Blocked())
	}
	if setup.queued() != 0 {
		t.Errorf("the tunnel was given %d packets of a refused flow", setup.queued())
	}
}

func TestARefusedDatagramIsDropped(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionDirect}
	decider.answers = []answer{{DirectionBlock, VerdictForward}}
	setup := newHarness(t, decider)

	setup.send(t, udp("10.8.1.2", "198.51.100.7", 51234, 443, []byte("one")), func() bool {
		return setup.demux.Blocked() == 1
	})

	if got := len(setup.direct.Packets()); got != 0 {
		t.Errorf("the terminating stack was given %d packets of a refused flow", got)
	}
	if setup.queued() != 0 {
		t.Errorf("the tunnel was given %d packets of a refused flow", setup.queued())
	}
}

func TestHeldDatagramsAreDroppedWhenTheNameIsRefused(t *testing.T) {
	decider := &scriptedDecider{fallback: DirectionDirect}
	decider.answers = []answer{
		{DirectionDirect, VerdictHold},
		{DirectionBlock, VerdictForward},
	}
	setup := newHarness(t, decider)

	first := udp("10.8.1.2", "198.51.100.7", 51234, 443, []byte("one"))
	second := udp("10.8.1.2", "198.51.100.7", 51234, 443, []byte("two"))

	setup.send(t, first, func() bool { return decider.Asked() == 1 })
	setup.send(t, second, func() bool { return setup.demux.Blocked() == 2 })

	if got := len(setup.direct.Packets()); got != 0 {
		t.Errorf("%d held datagrams were released to the stack after a refusal", got)
	}
}
