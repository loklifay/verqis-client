package awg

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
)

// Link identifiers: any number but [SystemChannel] will do, the bind only hands
// it back to the binder.
const (
	cellular = int64(0x1001)
	wifi     = int64(0x1002)
)

// acceptingBinder ties every socket to whatever it is asked to and records
// which links were asked for.
type acceptingBinder struct {
	mutex sync.Mutex
	asked []int64
}

func (b *acceptingBinder) BindToChannel(_ int, channel int64) bool {
	b.mutex.Lock()
	defer b.mutex.Unlock()
	b.asked = append(b.asked, channel)
	return true
}

func (b *acceptingBinder) links() []int64 {
	b.mutex.Lock()
	defer b.mutex.Unlock()
	return append([]int64(nil), b.asked...)
}

// refusingBinder is a device whose network went away between being offered and
// being raised.
type refusingBinder struct{}

func (refusingBinder) BindToChannel(int, int64) bool { return false }

func openedBind(t *testing.T, extra int, binder ChannelBinder) (*ChannelBind, []conn.ReceiveFunc) {
	t.Helper()

	bind := NewChannelBind(ChannelOptions{Binder: binder, Extra: extra})
	reads, _, err := bind.Open(0)
	if err != nil {
		t.Fatalf("the bind did not open: %v", err)
	}
	t.Cleanup(func() { _ = bind.Close() })
	return bind, reads
}

// listener stands in for the peer.
func listener(t *testing.T) *net.UDPConn {
	t.Helper()

	socket, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatalf("the peer could not listen: %v", err)
	}
	t.Cleanup(func() { _ = socket.Close() })
	return socket
}

// arrivals reads what reached the peer until nothing more comes and returns the
// source port of every datagram, which tells the sockets apart.
func arrivals(t *testing.T, socket *net.UDPConn, wait time.Duration) []int {
	t.Helper()

	var ports []int
	buffer := make([]byte, 2048)
	for {
		_ = socket.SetReadDeadline(time.Now().Add(wait))
		_, from, err := socket.ReadFromUDP(buffer)
		if err != nil {
			return ports
		}
		ports = append(ports, from.Port)
	}
}

func endpointOf(t *testing.T, bind *ChannelBind, socket *net.UDPConn) conn.Endpoint {
	t.Helper()

	endpoint, err := bind.ParseEndpoint(socket.LocalAddr().String())
	if err != nil {
		t.Fatalf("the peer address was not readable: %v", err)
	}
	return endpoint
}

func TestASecondChannelSendsEveryDatagramTwice(t *testing.T) {
	binder := &acceptingBinder{}
	bind, _ := openedBind(t, 1, binder)
	peer := listener(t)

	if err := bind.Attach(cellular, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	if err := bind.Send([][]byte{[]byte("out")}, endpointOf(t, bind, peer)); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}

	ports := arrivals(t, peer, 500*time.Millisecond)
	if len(ports) != 2 {
		t.Fatalf("the peer saw %d copies, want 2", len(ports))
	}
	if ports[0] == ports[1] {
		t.Errorf("both copies came from port %d, so one link carried them both", ports[0])
	}
	if asked := binder.links(); len(asked) == 0 || asked[0] != cellular {
		t.Errorf("the binder was asked for %v, want the second channel first", asked)
	}
}

func TestTakingTheSecondChannelAwayLeavesOneCopy(t *testing.T) {
	bind, _ := openedBind(t, 1, &acceptingBinder{})
	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)

	if err := bind.Attach(cellular, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	if err := bind.Attach(SystemChannel, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel would not go away: %v", err)
	}
	if err := bind.Send([][]byte{[]byte("out")}, endpoint); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}

	if ports := arrivals(t, peer, 500*time.Millisecond); len(ports) != 1 {
		t.Fatalf("the peer saw %d copies, want 1", len(ports))
	}
	if bind.Channels() != 1 {
		t.Errorf("the session says it has %d channels, want 1", bind.Channels())
	}
	if bind.Channel() != SystemChannel {
		t.Errorf("the session still names channel %d", bind.Channel())
	}
}

func TestAReceivePositionOutlivesTheChannelInIt(t *testing.T) {
	bind, reads := openedBind(t, 1, &acceptingBinder{})
	payloads := drained(reads)
	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)

	if err := bind.Attach(cellular, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	if err := bind.Send([][]byte{[]byte("out")}, endpoint); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}
	ports := arrivals(t, peer, 500*time.Millisecond)
	if len(ports) != 2 {
		t.Fatalf("the peer saw %d copies, want 2", len(ports))
	}

	answer := func(port int, payload string) {
		t.Helper()
		to := &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: port}
		if _, err := peer.WriteToUDP([]byte(payload), to); err != nil {
			t.Fatalf("the peer could not answer: %v", err)
		}
	}
	for index, port := range ports {
		answer(port, "back")
		if payload := readOne(t, payloads); payload != "back" {
			t.Fatalf("position %d handed over %q", index, payload)
		}
	}

	if err := bind.Attach(SystemChannel, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel would not go away: %v", err)
	}
	if err := bind.Attach(wifi, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the third attempt was refused: %v", err)
	}
	if err := bind.Send([][]byte{[]byte("out")}, endpoint); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}
	ports = arrivals(t, peer, 500*time.Millisecond)
	if len(ports) != 2 {
		t.Fatalf("the peer saw %d copies after the link came back, want 2", len(ports))
	}
	answer(ports[1], "again")
	if payload := readOne(t, payloads); payload != "again" {
		t.Fatalf("the position that was given back handed over %q", payload)
	}
}

// drained reads every receive position the way the engine does: one routine
// each, started once and never restarted.
func drained(reads []conn.ReceiveFunc) <-chan string {
	payloads := make(chan string, 64)
	for _, read := range reads {
		go func(read conn.ReceiveFunc) {
			packets := make([][]byte, conn.IdealBatchSize)
			for index := range packets {
				packets[index] = make([]byte, 2048)
			}
			sizes := make([]int, conn.IdealBatchSize)
			endpoints := make([]conn.Endpoint, conn.IdealBatchSize)
			for {
				count, err := read(packets, sizes, endpoints)
				if err != nil {
					return
				}
				for index := range count {
					payloads <- string(packets[index][:sizes[index]])
				}
			}
		}(read)
	}
	return payloads
}

func readOne(t *testing.T, payloads <-chan string) string {
	t.Helper()

	select {
	case payload := <-payloads:
		return payload
	case <-time.After(2 * time.Second):
		t.Fatal("nothing arrived at any receive position")
		return ""
	}
}

func TestASecondChannelDoesNotMoveTheFirst(t *testing.T) {
	bind := NewChannelBind(ChannelOptions{Binder: &acceptingBinder{}, Extra: 1})
	_, port, err := bind.Open(0)
	if err != nil {
		t.Fatalf("the bind did not open: %v", err)
	}
	t.Cleanup(func() { _ = bind.Close() })

	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)
	if err := bind.Send([][]byte{[]byte("first")}, endpoint); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}
	before := arrivals(t, peer, 500*time.Millisecond)
	if len(before) != 1 {
		t.Fatalf("the peer saw %d copies before the second channel, want 1", len(before))
	}

	if err := bind.Attach(cellular, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	if err := bind.Send([][]byte{[]byte("second")}, endpoint); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}
	after := arrivals(t, peer, 500*time.Millisecond)
	if len(after) != 2 {
		t.Fatalf("the peer saw %d copies with the second channel, want 2", len(after))
	}
	if after[0] != before[0] && after[1] != before[0] {
		t.Errorf("the first link moved from port %d to %v", before[0], after)
	}
	if int(port) != before[0] {
		t.Errorf("the bind reported port %d and sent from %d", port, before[0])
	}
}

func TestEachChannelCountsItsOwnVolume(t *testing.T) {
	bind, _ := openedBind(t, 1, &acceptingBinder{})
	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)

	if err := bind.Attach(cellular, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	payload := []byte("twelve bytes")
	for range 3 {
		if err := bind.Send([][]byte{payload}, endpoint); err != nil {
			t.Fatalf("the datagram was not sent: %v", err)
		}
	}

	primarySent := bind.Delivered(0).Sent
	secondSent := bind.Delivered(1).Sent
	want := uint64(3 * len(payload))
	if primarySent != want || secondSent != want {
		t.Errorf("the links carried %d and %d bytes, want %d each", primarySent, secondSent, want)
	}
	if nothing := bind.Delivered(7); nothing != (Delivery{}) {
		t.Errorf("a position that does not exist carried %+v", nothing)
	}
}

func TestAReplacedChannelKeepsWhatItCarried(t *testing.T) {
	bind, _ := openedBind(t, 1, &acceptingBinder{})
	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)
	payload := []byte("twelve bytes")

	if err := bind.Attach(cellular, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	if err := bind.Send([][]byte{payload}, endpoint); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}
	if err := bind.Attach(SystemChannel, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel would not go: %v", err)
	}
	if err := bind.Attach(cellular, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel did not come back: %v", err)
	}
	if err := bind.Send([][]byte{payload}, endpoint); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}

	if sent := bind.Delivered(1).Sent; sent != uint64(2*len(payload)) {
		t.Errorf("the position carried %d bytes, want both links' %d", sent, 2*len(payload))
	}
}

func TestTheMeteredVolumeIsCountedAtTheCostOfTheMoment(t *testing.T) {
	bind, _ := openedBind(t, 1, &acceptingBinder{})
	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)
	payload := []byte("twelve bytes")
	send := func() {
		t.Helper()
		if err := bind.Send([][]byte{payload}, endpoint); err != nil {
			t.Fatalf("the datagram was not sent: %v", err)
		}
	}

	if err := bind.Attach(cellular, true, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	send()
	if err := bind.Attach(wifi, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the free link was refused: %v", err)
	}
	send()
	if err := bind.Attach(wifi, true, NoMeteredCeiling); err != nil {
		t.Fatalf("the cost of the same link was refused: %v", err)
	}
	send()

	delivered := bind.Delivered(1)
	if want := uint64(2 * len(payload)); delivered.Metered != want {
		t.Errorf("%d bytes were charged as metered, want %d", delivered.Metered, want)
	}
	if want := uint64(3 * len(payload)); delivered.Sent != want {
		t.Errorf("the position carried %d bytes, want %d", delivered.Sent, want)
	}
	if primary := bind.Delivered(0).Metered; primary != 0 {
		t.Errorf("the first link was charged %d metered bytes", primary)
	}
}

func TestALinkBackAfterARestartKeepsItsCost(t *testing.T) {
	bind, _ := openedBind(t, 1, &acceptingBinder{})
	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)
	payload := []byte("twelve bytes")

	if err := bind.Attach(cellular, true, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	if err := bind.Close(); err != nil {
		t.Fatalf("the bind did not close: %v", err)
	}
	if _, _, err := bind.Open(0); err != nil {
		t.Fatalf("the bind did not open again: %v", err)
	}
	if err := bind.Send([][]byte{payload}, endpoint); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}

	if metered := bind.Delivered(1).Metered; metered != uint64(len(payload)) {
		t.Errorf("%d bytes were charged as metered, want %d", metered, len(payload))
	}
}

// budgetedBind is [openedBind] counting how often the ceiling was told.
func budgetedBind(t *testing.T) (*ChannelBind, *atomic.Int32) {
	t.Helper()

	told := &atomic.Int32{}
	bind := NewChannelBind(ChannelOptions{
		Binder:       &acceptingBinder{},
		Extra:        1,
		MeteredSpent: func() { told.Add(1) },
	})
	if _, _, err := bind.Open(0); err != nil {
		t.Fatalf("the bind did not open: %v", err)
	}
	t.Cleanup(func() { _ = bind.Close() })
	return bind, told
}

func TestAMeteredLinkStopsSendingAtTheCeiling(t *testing.T) {
	bind, told := budgetedBind(t)
	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)
	payload := []byte("twelve bytes")

	if err := bind.Attach(cellular, true, int64(2*len(payload))); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	for range 3 {
		if err := bind.Send([][]byte{payload}, endpoint); err != nil {
			t.Fatalf("the datagram was not sent: %v", err)
		}
	}

	if got := len(arrivals(t, peer, 200*time.Millisecond)); got != 5 {
		t.Errorf("%d datagrams arrived, want 5: two copies twice, then the first link alone", got)
	}
	delivered := bind.Delivered(1)
	if want := uint64(2 * len(payload)); delivered.Metered != want {
		t.Errorf("%d bytes were charged as metered, want %d", delivered.Metered, want)
	}
	if delivered.Failures != 0 || delivered.Rebuilds != 0 {
		t.Errorf("the link past its budget counted %d failures and %d rebuilds", delivered.Failures, delivered.Rebuilds)
	}
	eventually(t, "the ceiling to be told", func() bool { return told.Load() == 1 })
}

func TestTheCeilingIsToldOnce(t *testing.T) {
	bind, told := budgetedBind(t)
	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)
	payload := []byte("twelve bytes")
	ceiling := int64(len(payload))

	if err := bind.Attach(cellular, true, ceiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	for range 4 {
		_ = bind.Send([][]byte{payload}, endpoint)
	}
	if err := bind.Attach(cellular, true, ceiling); err != nil {
		t.Fatalf("the same link was refused: %v", err)
	}
	_ = bind.Send([][]byte{payload}, endpoint)

	eventually(t, "the ceiling to be told", func() bool { return told.Load() >= 1 })
	time.Sleep(50 * time.Millisecond)
	if got := told.Load(); got != 1 {
		t.Errorf("the ceiling was told %d times, want once", got)
	}
}

func TestACeilingAlreadyReachedIsToldAtOnce(t *testing.T) {
	bind, told := budgetedBind(t)
	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)
	payload := []byte("twelve bytes")

	if err := bind.Attach(cellular, true, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	_ = bind.Send([][]byte{payload}, endpoint)
	if err := bind.Attach(cellular, true, 1); err != nil {
		t.Fatalf("the ceiling was refused: %v", err)
	}

	eventually(t, "the ceiling to be told", func() bool { return told.Load() == 1 })
}

func TestALiftedCeilingLetsTheMeteredLinkCarryAgain(t *testing.T) {
	bind, _ := budgetedBind(t)
	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)
	payload := []byte("twelve bytes")

	if err := bind.Attach(cellular, true, 1); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	if err := bind.Attach(cellular, true, NoMeteredCeiling); err != nil {
		t.Fatalf("the lifted ceiling was refused: %v", err)
	}
	if err := bind.Send([][]byte{payload}, endpoint); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}

	if got := len(arrivals(t, peer, 200*time.Millisecond)); got != 2 {
		t.Errorf("%d datagrams arrived, want both copies", got)
	}
}

func TestAFreeLinkCarriesPastTheCeiling(t *testing.T) {
	bind, _ := budgetedBind(t)
	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)
	payload := []byte("twelve bytes")

	if err := bind.Attach(wifi, false, 0); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	if err := bind.Send([][]byte{payload}, endpoint); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}

	if got := len(arrivals(t, peer, 200*time.Millisecond)); got != 2 {
		t.Errorf("%d datagrams arrived, want both copies", got)
	}
}

func TestTheCeilingOutlivesARestart(t *testing.T) {
	bind, _ := budgetedBind(t)
	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)
	payload := []byte("twelve bytes")

	if err := bind.Attach(cellular, true, int64(len(payload))); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	_ = bind.Send([][]byte{payload}, endpoint)
	arrivals(t, peer, 100*time.Millisecond)
	if err := bind.Close(); err != nil {
		t.Fatalf("the bind did not close: %v", err)
	}
	if _, _, err := bind.Open(0); err != nil {
		t.Fatalf("the bind did not open again: %v", err)
	}
	if err := bind.Send([][]byte{payload}, endpoint); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}

	if got := len(arrivals(t, peer, 200*time.Millisecond)); got != 1 {
		t.Errorf("%d datagrams arrived after the restart, want the first link's alone", got)
	}
}

func TestASendOnlyAMeteredLinkCouldCarryIsRefusedForItsBudget(t *testing.T) {
	bind, _ := budgetedBind(t)
	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)

	if err := bind.Attach(cellular, true, 0); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	set := []*link{bind.channels[1]}
	bind.sending.Store(&set)

	if err := bind.Send([][]byte{[]byte("x")}, endpoint); !errors.Is(err, ErrMeteredBudgetSpent) {
		t.Errorf("the send answered %v, want %v", err, ErrMeteredBudgetSpent)
	}
	if failures := bind.Delivered(1).Failures; failures != 0 {
		t.Errorf("the link counted %d failures", failures)
	}
}

func TestARestartedBindKeepsWhatItCarried(t *testing.T) {
	bind, _ := openedBind(t, 1, &acceptingBinder{})
	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)
	payload := []byte("twelve bytes")

	if err := bind.Attach(cellular, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	if err := bind.Send([][]byte{payload}, endpoint); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}
	for range 2 {
		if err := bind.Close(); err != nil {
			t.Fatalf("the bind did not close: %v", err)
		}
	}
	if _, _, err := bind.Open(0); err != nil {
		t.Fatalf("the bind did not open again: %v", err)
	}
	if err := bind.Send([][]byte{payload}, endpoint); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}

	want := uint64(2 * len(payload))
	for position := range 2 {
		if sent := bind.Delivered(position).Sent; sent != want {
			t.Errorf("position %d carried %d bytes, want %d", position, sent, want)
		}
	}
}

func TestAChannelThatCannotBeTiedToItsNetworkIsRefused(t *testing.T) {
	bind, _ := openedBind(t, 1, refusingBinder{})

	err := bind.Attach(cellular, false, NoMeteredCeiling)
	if !errors.Is(err, ErrUnboundChannel) {
		t.Fatalf("the bind answered %v, want an unbound channel", err)
	}
	if bind.Channels() != 1 {
		t.Errorf("the session kept %d channels, want 1", bind.Channels())
	}

	peer := listener(t)
	if err := bind.Send([][]byte{[]byte("out")}, endpointOf(t, bind, peer)); err != nil {
		t.Fatalf("the session stopped sending: %v", err)
	}
	if ports := arrivals(t, peer, 500*time.Millisecond); len(ports) != 1 {
		t.Fatalf("the peer saw %d copies, want 1", len(ports))
	}
}

// networkBinder is a device whose networks come and go: a link marked gone
// cannot be tied to.
type networkBinder struct {
	mutex sync.Mutex
	gone  map[int64]bool
}

func (b *networkBinder) BindToChannel(_ int, channel int64) bool {
	b.mutex.Lock()
	defer b.mutex.Unlock()
	return !b.gone[channel]
}

func (b *networkBinder) set(channel int64, gone bool) {
	b.mutex.Lock()
	defer b.mutex.Unlock()
	if b.gone == nil {
		b.gone = map[int64]bool{}
	}
	b.gone[channel] = gone
}

// countedBind counts opens and closes to tell a link given up on from one leaked.
type countedBind struct {
	conn.Bind
	live   *atomic.Int64
	closed atomic.Bool
}

func (c *countedBind) Open(port uint16) ([]conn.ReceiveFunc, uint16, error) {
	reads, actual, err := c.Bind.Open(port)
	if err == nil {
		c.live.Add(1)
	}
	return reads, actual, err
}

func (c *countedBind) Close() error {
	if !c.closed.Swap(true) {
		c.live.Add(-1)
	}
	return c.Bind.Close()
}

func (c *countedBind) PeekLookAtSocketFd4() (int, error) {
	return c.Bind.(conn.PeekLookAtSocketFd).PeekLookAtSocketFd4()
}

func (c *countedBind) PeekLookAtSocketFd6() (int, error) {
	return c.Bind.(conn.PeekLookAtSocketFd).PeekLookAtSocketFd6()
}

func countedBinds(bind *ChannelBind) *atomic.Int64 {
	live := &atomic.Int64{}
	bind.newBind = func() conn.Bind { return &countedBind{Bind: DefaultBind(), live: live} }
	return live
}

func TestAReplacementThatFailsLeavesTheChannelInUse(t *testing.T) {
	binder := &networkBinder{}
	bind := NewChannelBind(ChannelOptions{Binder: binder, Extra: 1})
	live := countedBinds(bind)
	if _, _, err := bind.Open(0); err != nil {
		t.Fatalf("the bind did not open: %v", err)
	}
	t.Cleanup(func() { _ = bind.Close() })
	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)

	if err := bind.Attach(cellular, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	binder.set(wifi, true)
	if err := bind.Attach(wifi, false, NoMeteredCeiling); !errors.Is(err, ErrUnboundChannel) {
		t.Fatalf("the bind answered %v, want an unbound channel", err)
	}
	if bind.Channels() != 2 || bind.Channel() != cellular {
		t.Fatalf("the session kept %d channels on %d, want 2 on the cellular link", bind.Channels(), bind.Channel())
	}
	if err := bind.Send([][]byte{[]byte("out")}, endpoint); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}
	before := arrivals(t, peer, 500*time.Millisecond)
	if len(before) != 2 {
		t.Fatalf("the peer saw %d copies after the failed replacement, want 2", len(before))
	}
	if links := live.Load(); links != 2 {
		t.Errorf("%d links are open after the failed replacement, want 2", links)
	}

	binder.set(wifi, false)
	if err := bind.Attach(wifi, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the replacement was refused once its network was there: %v", err)
	}
	if state := bind.State(); state.Second != wifi || state.Channels != 2 || state.SecondChannel.NoPathTo != 0 {
		t.Fatalf("the session reads %+v, want two channels with the replacement second", state)
	}
	if err := bind.Send([][]byte{[]byte("out")}, endpoint); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}
	after := arrivals(t, peer, 500*time.Millisecond)
	if len(after) != 2 {
		t.Fatalf("the peer saw %d copies after the replacement, want 2", len(after))
	}
	if links := live.Load(); links != 2 {
		t.Errorf("%d links are open after the replacement, want 2", links)
	}
	if sent := bind.Delivered(1).Sent; sent != 2*uint64(len("out")) {
		t.Errorf("the position carried %d bytes, want both links' %d", sent, 2*len("out"))
	}

	if err := bind.Close(); err != nil {
		t.Fatalf("the bind did not close: %v", err)
	}
	if links := live.Load(); links != 0 {
		t.Errorf("%d links are open after the bind closed", links)
	}
}

func TestALinkWhoseNetworkIsGoneIsNotKeptForAFailedReplacement(t *testing.T) {
	binder := &networkBinder{}
	bind, _ := openedBind(t, 1, binder)

	if err := bind.Attach(cellular, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	binder.set(cellular, true)
	binder.set(wifi, true)
	if err := bind.Attach(wifi, false, NoMeteredCeiling); !errors.Is(err, ErrUnboundChannel) {
		t.Fatalf("the bind answered %v, want an unbound channel", err)
	}
	if bind.Channels() != 1 || bind.Channel() != SystemChannel {
		t.Errorf("the session kept %d channels on %d, want the gone link let go", bind.Channels(), bind.Channel())
	}
}

func TestAReplacementIsReadThroughTheSamePositions(t *testing.T) {
	bind, reads := openedBind(t, 1, &acceptingBinder{})
	payloads := drained(reads)
	peer := listener(t)
	endpoint := endpointOf(t, bind, peer)

	answer := func(port int, payload string) {
		t.Helper()
		to := &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: port}
		if _, err := peer.WriteToUDP([]byte(payload), to); err != nil {
			t.Fatalf("the peer could not answer: %v", err)
		}
	}
	secondPort := func(first int) int {
		t.Helper()
		if err := bind.Send([][]byte{[]byte("out")}, endpoint); err != nil {
			t.Fatalf("the datagram was not sent: %v", err)
		}
		ports := arrivals(t, peer, 500*time.Millisecond)
		for _, port := range ports {
			if port != first {
				return port
			}
		}
		t.Fatalf("no copy came from a second link: %v", ports)
		return 0
	}

	if err := bind.Send([][]byte{[]byte("out")}, endpoint); err != nil {
		t.Fatalf("the datagram was not sent: %v", err)
	}
	first := arrivals(t, peer, 500*time.Millisecond)[0]
	if err := bind.Attach(cellular, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	old := secondPort(first)
	answer(old, "before")
	if payload := readOne(t, payloads); payload != "before" {
		t.Fatalf("the first second link handed over %q", payload)
	}

	if err := bind.Attach(wifi, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the replacement was refused: %v", err)
	}
	replacement := secondPort(first)
	if replacement == old {
		t.Fatalf("the replacement sent from the old link's port %d", old)
	}
	answer(old, "stale")
	answer(replacement, "after")
	if payload := readOne(t, payloads); payload != "after" {
		t.Fatalf("the positions handed over %q after the replacement", payload)
	}
	select {
	case payload := <-payloads:
		t.Fatalf("the replaced link still handed over %q", payload)
	case <-time.After(300 * time.Millisecond):
	}
}

func TestASessionWithoutRoomRefusesASecondChannel(t *testing.T) {
	bind, reads := openedBind(t, 0, &acceptingBinder{})

	if len(reads) != familiesPerChannel {
		t.Errorf("the engine was given %d receive positions, want %d", len(reads), familiesPerChannel)
	}
	if err := bind.Attach(cellular, false, NoMeteredCeiling); !errors.Is(err, ErrNoRoom) {
		t.Fatalf("the bind answered %v, want no room", err)
	}
}

func TestASessionWithoutRoomTakesNoChannelAway(t *testing.T) {
	bind, _ := openedBind(t, 0, &acceptingBinder{})

	if err := bind.Attach(SystemChannel, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the bind answered %v, want the link taken away", err)
	}
}

func TestTheSecondChannelComesBackWithTheBind(t *testing.T) {
	binder := &acceptingBinder{}
	bind := NewChannelBind(ChannelOptions{Binder: binder, Extra: 1})
	if _, _, err := bind.Open(0); err != nil {
		t.Fatalf("the bind did not open: %v", err)
	}
	t.Cleanup(func() { _ = bind.Close() })

	if err := bind.Attach(cellular, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	if err := bind.Close(); err != nil {
		t.Fatalf("the bind did not close: %v", err)
	}
	if _, _, err := bind.Open(0); err != nil {
		t.Fatalf("the bind did not open again: %v", err)
	}

	if bind.Channels() != 2 {
		t.Fatalf("the session came back with %d channels, want 2", bind.Channels())
	}
	if bind.Channel() != cellular {
		t.Errorf("the session came back on channel %d", bind.Channel())
	}
}

func TestASendWithoutAChannelFails(t *testing.T) {
	bind := NewChannelBind(ChannelOptions{})
	peer := listener(t)

	endpoint, err := bind.ParseEndpoint(peer.LocalAddr().String())
	if err != nil {
		t.Fatalf("the peer address was not readable: %v", err)
	}
	if err := bind.Send([][]byte{[]byte("out")}, endpoint); !errors.Is(err, ErrNoChannel) {
		t.Fatalf("the bind answered %v, want no channel", err)
	}
}

// Against the stock engine, both copies reach the far end and only one is
// delivered above it: the copy that lost the race fails the replay filter.
func TestTheFarEndDeliversOneOfTheTwoCopies(t *testing.T) {
	seam := raiseSeam(t, 1)
	ctx, cancel := context.WithTimeout(context.Background(), seamDeadline)
	defer cancel()

	connection, err := seam.slow.DialDatagram(ctx, netip.AddrPortFrom(seam.far, datagramPort))
	if err != nil {
		t.Fatalf("the datagram association was not opened: %v", err)
	}
	defer connection.Close()

	buffer := make([]byte, 64)
	answered := func(said string) {
		t.Helper()
		if _, err := connection.Write([]byte(said)); err != nil {
			t.Fatalf("the datagram could not be written: %v", err)
		}
		_ = connection.SetReadDeadline(time.Now().Add(seamDeadline))
		count, err := connection.Read(buffer)
		if err != nil {
			t.Fatalf("the datagram was never answered: %v", err)
		}
		if string(buffer[:count]) != said {
			t.Fatalf("the far end answered %q", buffer[:count])
		}
	}

	// The stock engine may take both copies of an initiation, so the session is up first.
	answered("once")
	if err := seam.tunnel.UseChannel(cellular, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	answered("twice over")

	_ = connection.SetReadDeadline(time.Now().Add(time.Second))
	if count, err := connection.Read(buffer); err == nil {
		t.Fatalf("the far end answered a second time with %q", buffer[:count])
	}

	state := seam.tunnel.ChannelState()
	if state.Channels != 2 {
		t.Fatalf("the session carried %d channels", state.Channels)
	}
	if state.SecondChannel.Sent == 0 {
		t.Error("the second channel carried nothing")
	}

}

func TestTheSessionIsUndisturbedByTheSecondChannel(t *testing.T) {
	seam := raiseSeam(t, 1)

	exchange := func(payload string) {
		t.Helper()
		ctx, cancel := context.WithTimeout(context.Background(), seamDeadline)
		defer cancel()

		connection, err := seam.slow.DialDatagram(ctx, netip.AddrPortFrom(seam.far, datagramPort))
		if err != nil {
			t.Fatalf("the datagram association was not opened: %v", err)
		}
		defer connection.Close()

		if _, err := connection.Write([]byte(payload)); err != nil {
			t.Fatalf("the datagram could not be written: %v", err)
		}
		buffer := make([]byte, 64)
		_ = connection.SetReadDeadline(time.Now().Add(seamDeadline))
		count, err := connection.Read(buffer)
		if err != nil {
			t.Fatalf("%q was never answered: %v", payload, err)
		}
		if string(buffer[:count]) != payload {
			t.Fatalf("the far end answered %q to %q", buffer[:count], payload)
		}
	}

	exchange("before")
	_, _, opened := seam.tunnel.Statistics()
	entrance := entranceOf(t, seam.tunnel)

	if err := seam.tunnel.UseChannel(cellular, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel was refused: %v", err)
	}
	exchange("during")

	if err := seam.tunnel.UseChannel(SystemChannel, false, NoMeteredCeiling); err != nil {
		t.Fatalf("the second channel would not go away: %v", err)
	}
	exchange("after")

	if _, _, handshake := seam.tunnel.Statistics(); handshake != opened {
		t.Errorf("the session handshook again at %d, having opened at %d", handshake, opened)
	}
	if now := entranceOf(t, seam.tunnel); now != entrance {
		t.Errorf("the entrance moved from %s to %s", entrance, now)
	}
}

func entranceOf(t *testing.T, tunnel *Tunnel) string {
	t.Helper()

	configuration, err := tunnel.device.IpcGet()
	if err != nil {
		t.Fatalf("the session would not say where its entrance is: %v", err)
	}
	for line := range strings.SplitSeq(configuration, "\n") {
		if value, found := strings.CutPrefix(line, "endpoint="); found {
			return strings.TrimSpace(value)
		}
	}
	t.Fatal("the session named no entrance at all")
	return ""
}

// The engine's receive routine ends for good on a net.Error that is not
// temporary, so one refused read must not cost the position.
func TestAPositionSurvivesARefusedRead(t *testing.T) {
	closing := make(chan struct{})
	defer close(closing)

	var broken atomic.Int64
	position := newSlot(closing, readRetryDelay, func(*link) { broken.Add(1) })
	on := &link{}
	var attempts atomic.Int64
	position.install(func(packets [][]byte, sizes []int, _ []conn.Endpoint) (int, error) {
		if attempts.Add(1) == 1 {
			return 0, &net.OpError{Op: "read", Err: errors.New("network is unreachable")}
		}
		sizes[0] = copy(packets[0], "back")
		return 1, nil
	}, on)

	packets := [][]byte{make([]byte, 64)}
	sizes := make([]int, 1)
	endpoints := make([]conn.Endpoint, 1)
	count, err := position.read(packets, sizes, endpoints)
	if err != nil {
		t.Fatalf("the refusal reached the engine: %v", err)
	}
	if count != 1 || string(packets[0][:sizes[0]]) != "back" {
		t.Fatalf("the position handed over %d packets after the retry", count)
	}
	if failures := on.failures.Load(); failures != 1 {
		t.Fatalf("failures = %d, want the refused read counted once", failures)
	}
	if broken.Load() != 0 {
		t.Error("one refused read had the link raised again")
	}
}

// scriptedBind refuses every read while [refusing] is set and nothing has
// [healed] it, and otherwise waits for what [arrive] brings.
type scriptedBind struct {
	refusing      bool
	refusingSends bool
	healed        *atomic.Bool
	arrive        <-chan string
	live          *atomic.Int64
	closed        chan struct{}
	once          sync.Once
}

func (s *scriptedBind) Open(uint16) ([]conn.ReceiveFunc, uint16, error) {
	s.live.Add(1)
	return []conn.ReceiveFunc{s.receive, s.receive}, 51820, nil
}

func (s *scriptedBind) receive(packets [][]byte, sizes []int, _ []conn.Endpoint) (int, error) {
	select {
	case <-s.closed:
		return 0, net.ErrClosed
	default:
	}
	if s.refusing && !s.healed.Load() {
		return 0, &net.OpError{Op: "read", Err: errors.New("network is unreachable")}
	}
	select {
	case <-s.closed:
		return 0, net.ErrClosed
	case payload := <-s.arrive:
		sizes[0] = copy(packets[0], payload)
		return 1, nil
	}
}

func (s *scriptedBind) Close() error {
	s.once.Do(func() {
		close(s.closed)
		s.live.Add(-1)
	})
	return nil
}

func (s *scriptedBind) SetMark(uint32) error { return nil }
func (s *scriptedBind) Send([][]byte, conn.Endpoint) error {
	if s.refusingSends {
		return &net.OpError{Op: "write", Err: os.NewSyscallError("sendmsg", syscall.ENOBUFS)}
	}
	return nil
}

func (s *scriptedBind) ParseEndpoint(string) (conn.Endpoint, error) { return nil, nil }
func (s *scriptedBind) BatchSize() int                              { return 1 }

// scriptedLinks raises every link of the bind as a scripted one, the n-th
// refusing reads when [refusing] says so of n.
type scriptedLinks struct {
	raised atomic.Int64
	live   atomic.Int64
	healed atomic.Bool
	arrive chan string
}

func scripted(bind *ChannelBind, refusing func(raised int64) bool) *scriptedLinks {
	return scriptedWith(bind, refusing, func(int64) bool { return false })
}

// scriptedWith also refuses sends on the n-th link when [refusingSends] says so.
func scriptedWith(bind *ChannelBind, refusing, refusingSends func(raised int64) bool) *scriptedLinks {
	links := &scriptedLinks{arrive: make(chan string)}
	bind.retryDelay = time.Millisecond
	bind.rebuildDelay = time.Millisecond
	bind.refusalSpan = 0
	bind.newBind = func() conn.Bind {
		raised := links.raised.Add(1)
		return &scriptedBind{
			refusing:      refusing(raised),
			refusingSends: refusingSends(raised),
			healed:        &links.healed,
			arrive:        links.arrive,
			live:          &links.live,
			closed:        make(chan struct{}),
		}
	}
	return links
}

func eventually(t *testing.T, what string, done func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for !done() {
		if time.Now().After(deadline) {
			t.Fatalf("never: %s", what)
		}
		time.Sleep(5 * time.Millisecond)
	}
}

func TestALinkThatKeepsRefusingReadsIsRaisedAgain(t *testing.T) {
	bind := NewChannelBind(ChannelOptions{})
	links := scripted(bind, func(raised int64) bool { return raised == 1 })
	reads, _, err := bind.Open(0)
	if err != nil {
		t.Fatalf("the bind did not open: %v", err)
	}
	t.Cleanup(func() { _ = bind.Close() })
	payloads := drained(reads)

	eventually(t, "the link was raised again", func() bool { return bind.Delivered(0).Rebuilds == 1 })
	links.arrive <- "back"
	if payload := readOne(t, payloads); payload != "back" {
		t.Fatalf("the position handed over %q after the link was raised again", payload)
	}
	if raised, live := links.raised.Load(), links.live.Load(); raised != 2 || live != 1 {
		t.Errorf("%d links raised and %d open, want 2 and the broken one closed", raised, live)
	}
	delivered := bind.Delivered(0)
	if delivered.Failures < readFailuresBeforeRebuild || delivered.Broken {
		t.Errorf("the position reads %+v, want the refusals kept and nothing broken", delivered)
	}
}

func TestALinkThatKeepsRefusingSendsIsRaisedAgain(t *testing.T) {
	bind := NewChannelBind(ChannelOptions{})
	links := scriptedWith(bind,
		func(int64) bool { return false },
		func(raised int64) bool { return raised == 1 })
	reads, _, err := bind.Open(0)
	if err != nil {
		t.Fatalf("the bind did not open: %v", err)
	}
	t.Cleanup(func() { _ = bind.Close() })
	drained(reads)

	for range sendFailuresBeforeRebuild {
		if err := bind.Send([][]byte{[]byte("lost")}, nil); err == nil {
			t.Fatal("a refused send was taken for delivered")
		}
	}

	eventually(t, "the link was raised again", func() bool { return bind.Delivered(0).Rebuilds == 1 })
	if err := bind.Send([][]byte{[]byte("sent")}, nil); err != nil {
		t.Errorf("the link raised again refused a send: %v", err)
	}
	if raised, live := links.raised.Load(), links.live.Load(); raised != 2 || live != 1 {
		t.Errorf("%d links raised and %d open, want 2 and the refusing one closed", raised, live)
	}
}

func TestALinkWithNoPathToThePeersFamilySaysSoOnce(t *testing.T) {
	var logged []string
	var mutex sync.Mutex
	bind := NewChannelBind(ChannelOptions{Log: func(line string) {
		mutex.Lock()
		defer mutex.Unlock()
		logged = append(logged, line)
	}})
	routed := pathless(bind)
	routed.Store(false)
	reads, _, err := bind.Open(0)
	if err != nil {
		t.Fatalf("the bind did not open: %v", err)
	}
	t.Cleanup(func() { _ = bind.Close() })
	drained(reads)
	peer, err := bind.parser.ParseEndpoint("[2001:db8::1]:51820")
	if err != nil {
		t.Fatalf("the peer could not be named: %v", err)
	}

	for range 3 {
		_ = bind.Send([][]byte{[]byte("lost")}, peer)
	}

	mutex.Lock()
	defer mutex.Unlock()
	said := 0
	for _, line := range logged {
		if strings.Contains(line, "no path") {
			said++
			if !strings.Contains(line, "IPv6") || strings.Contains(line, "2001:db8") {
				t.Errorf("logged %q, want the family and not the address", line)
			}
		}
	}
	if said != 1 {
		t.Errorf("said %d times, want once: %q", said, logged)
	}
}

func TestALinkWithNoPathToThePeersFamilyIsNamedAndNotRaisedAgain(t *testing.T) {
	bind := NewChannelBind(ChannelOptions{})
	routed := pathless(bind)
	routed.Store(false)
	reads, _, err := bind.Open(0)
	if err != nil {
		t.Fatalf("the bind did not open: %v", err)
	}
	t.Cleanup(func() { _ = bind.Close() })
	drained(reads)
	peer, err := bind.parser.ParseEndpoint("192.0.2.1:51820")
	if err != nil {
		t.Fatalf("the peer could not be named: %v", err)
	}

	for range 4 * sendFailuresBeforeRebuild {
		_ = bind.Send([][]byte{[]byte("lost")}, peer)
	}

	time.Sleep(50 * time.Millisecond)
	delivered := bind.Delivered(0)
	if delivered.NoPathTo != 4 || delivered.Rebuilds != 0 || delivered.Broken {
		t.Errorf("the position reads %+v, want no path over IPv4 and nothing raised again", delivered)
	}

	routed.Store(true)
	if err := bind.Send([][]byte{[]byte("sent")}, peer); err != nil {
		t.Fatalf("a send with a route was refused: %v", err)
	}
	if delivered := bind.Delivered(0); delivered.NoPathTo != 0 {
		t.Errorf("the position still names no path over IPv%d after a send went out", delivered.NoPathTo)
	}
}

func TestASendRefusedNowAndThenRaisesNothing(t *testing.T) {
	bind := NewChannelBind(ChannelOptions{})
	refusing := &atomic.Bool{}
	links := scriptedWith(bind,
		func(int64) bool { return false },
		func(int64) bool { return false })
	inner := bind.newBind
	bind.newBind = func() conn.Bind {
		return &sometimesRefusing{Bind: inner(), refusing: refusing}
	}
	reads, _, err := bind.Open(0)
	if err != nil {
		t.Fatalf("the bind did not open: %v", err)
	}
	t.Cleanup(func() { _ = bind.Close() })
	drained(reads)

	for range 3 * sendFailuresBeforeRebuild {
		refusing.Store(!refusing.Load())
		_ = bind.Send([][]byte{[]byte("datagram")}, nil)
	}

	time.Sleep(50 * time.Millisecond)
	if rebuilds := bind.Delivered(0).Rebuilds; rebuilds != 0 || links.raised.Load() != 1 {
		t.Errorf("the link was raised again %d times, want none", rebuilds)
	}
}

func TestABurstOfRefusedSendsRaisesNothing(t *testing.T) {
	bind := NewChannelBind(ChannelOptions{})
	links := scriptedWith(bind,
		func(int64) bool { return false },
		func(int64) bool { return true })
	bind.refusalSpan = time.Hour
	reads, _, err := bind.Open(0)
	if err != nil {
		t.Fatalf("the bind did not open: %v", err)
	}
	t.Cleanup(func() { _ = bind.Close() })
	drained(reads)

	for range 4 * sendFailuresBeforeRebuild {
		_ = bind.Send([][]byte{[]byte("lost")}, nil)
	}

	time.Sleep(50 * time.Millisecond)
	if rebuilds := bind.Delivered(0).Rebuilds; rebuilds != 0 || links.raised.Load() != 1 {
		t.Errorf("the link was raised again %d times, want none", rebuilds)
	}
}

// pathless makes every link refuse sends for want of a route while the returned
// flag is false.
func pathless(bind *ChannelBind) *atomic.Bool {
	routed := &atomic.Bool{}
	routed.Store(true)
	scripted(bind, func(int64) bool { return false })
	inner := bind.newBind
	bind.newBind = func() conn.Bind {
		return &unroutable{Bind: inner(), routed: routed}
	}
	return routed
}

type unroutable struct {
	conn.Bind
	routed *atomic.Bool
}

func (u *unroutable) Send(buffers [][]byte, endpoint conn.Endpoint) error {
	if !u.routed.Load() {
		return &net.OpError{Op: "write", Err: os.NewSyscallError("sendmsg", syscall.ENETUNREACH)}
	}
	return u.Bind.Send(buffers, endpoint)
}

type sometimesRefusing struct {
	conn.Bind
	refusing *atomic.Bool
}

func (s *sometimesRefusing) Send(buffers [][]byte, endpoint conn.Endpoint) error {
	if s.refusing.Load() {
		return &net.OpError{Op: "write", Err: errors.New("no buffer space available")}
	}
	return s.Bind.Send(buffers, endpoint)
}

func TestALinkThatNeverStopsRefusingIsGivenUpOn(t *testing.T) {
	bind := NewChannelBind(ChannelOptions{})
	links := scripted(bind, func(int64) bool { return true })
	reads, _, err := bind.Open(0)
	if err != nil {
		t.Fatalf("the bind did not open: %v", err)
	}
	payloads := drained(reads)

	eventually(t, "the link was given up on", func() bool { return bind.Delivered(0).Broken })
	time.Sleep(50 * time.Millisecond)
	if rebuilds := bind.Delivered(0).Rebuilds; rebuilds != rebuildAttempts {
		t.Errorf("the link was raised again %d times, want %d", rebuilds, rebuildAttempts)
	}
	select {
	case payload := <-payloads:
		t.Fatalf("a refusing link handed over %q", payload)
	default:
	}

	if err := bind.Close(); err != nil {
		t.Fatalf("the bind did not close: %v", err)
	}
	if live := links.live.Load(); live != 0 {
		t.Errorf("%d links are open after the bind closed", live)
	}
}

func TestASilentLinkIsLeftAlone(t *testing.T) {
	bind := NewChannelBind(ChannelOptions{})
	links := scripted(bind, func(int64) bool { return false })
	reads, _, err := bind.Open(0)
	if err != nil {
		t.Fatalf("the bind did not open: %v", err)
	}
	t.Cleanup(func() { _ = bind.Close() })
	drained(reads)

	time.Sleep(200 * time.Millisecond)
	if raised := links.raised.Load(); raised != 1 {
		t.Errorf("a silent link was raised %d times", raised)
	}
	if delivered := bind.Delivered(0); delivered.Rebuilds != 0 || delivered.Failures != 0 {
		t.Errorf("a silent link reads %+v", delivered)
	}
}

func TestALinkThatRecoversDuringTheWaitIsKept(t *testing.T) {
	bind := NewChannelBind(ChannelOptions{})
	links := scripted(bind, func(int64) bool { return true })
	bind.rebuildDelay = 100 * time.Millisecond
	reads, _, err := bind.Open(0)
	if err != nil {
		t.Fatalf("the bind did not open: %v", err)
	}
	t.Cleanup(func() { _ = bind.Close() })
	payloads := drained(reads)

	eventually(t, "the link was set to be raised again", func() bool {
		bind.mutex.Lock()
		defer bind.mutex.Unlock()
		return bind.channels[0].rebuilding.Load()
	})
	links.healed.Store(true)
	links.arrive <- "back"
	if payload := readOne(t, payloads); payload != "back" {
		t.Fatalf("the position handed over %q after the link recovered", payload)
	}

	time.Sleep(400 * time.Millisecond)
	if raised, live := links.raised.Load(), links.live.Load(); raised != 1 || live != 1 {
		t.Errorf("%d links raised and %d open, want the recovered one alone", raised, live)
	}
	if delivered := bind.Delivered(0); delivered.Rebuilds != 0 || delivered.Broken {
		t.Errorf("the position reads %+v, want nothing raised and nothing broken", delivered)
	}
}

func TestAStopDuringTheWaitRaisesNothing(t *testing.T) {
	bind := NewChannelBind(ChannelOptions{})
	links := scripted(bind, func(int64) bool { return true })
	bind.rebuildDelay = time.Hour
	reads, _, err := bind.Open(0)
	if err != nil {
		t.Fatalf("the bind did not open: %v", err)
	}
	drained(reads)

	eventually(t, "the link was found broken", func() bool {
		return bind.Delivered(0).Failures >= readFailuresBeforeRebuild
	})
	if err := bind.Close(); err != nil {
		t.Fatalf("the bind did not close: %v", err)
	}
	time.Sleep(50 * time.Millisecond)
	if raised, live := links.raised.Load(), links.live.Load(); raised != 1 || live != 0 {
		t.Errorf("%d links raised and %d open after the stop, want 1 and none", raised, live)
	}
}

func TestAPositionRemembersWhenItLastHeardAnything(t *testing.T) {
	held := &link{}
	held.count([]int{0})
	if held.lastReceived.Load() != 0 {
		t.Error("an empty read was dated")
	}

	held.count([]int{40, 60})
	carried := Delivery{}.plus(held)

	if carried.Received != 100 || carried.LastReceived == 0 {
		t.Errorf("carried %+v, want 100 bytes and a date", carried)
	}
	if again := carried.plus(nil); again != carried {
		t.Errorf("a position without a link changed to %+v", again)
	}
}
