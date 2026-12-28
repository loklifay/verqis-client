package direct

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"testing/synctest"
	"time"

	"golang.org/x/net/dns/dnsmessage"
	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/stack"

	"verqis-awg-router/classify"
	"verqis-awg-router/router"
	"verqis.local/dpi"
	"verqis.local/netkit/relay"
)

// The stack is promiscuous, so the local address of the flow is the address the
// application was trying to reach.
func TestTheDestinationIsTheLocalHalfOfTheTerminatedFlow(t *testing.T) {
	for name, id := range map[string]stack.TransportEndpointID{
		"IPv4": {
			LocalAddress:  tcpip.AddrFrom4([4]byte{198, 51, 100, 7}),
			LocalPort:     443,
			RemoteAddress: tcpip.AddrFrom4([4]byte{10, 8, 1, 2}),
			RemotePort:    51234,
		},
		"IPv6": {
			LocalAddress:  tcpip.AddrFrom16(netip.MustParseAddr("2001:db8::a").As16()),
			LocalPort:     443,
			RemoteAddress: tcpip.AddrFrom16(netip.MustParseAddr("fd00::2").As16()),
			RemotePort:    51234,
		},
	} {
		destination := destinationOf(id)
		if !destination.IsValid() || destination.Port() != 443 {
			t.Errorf("%s: destination = %v", name, destination)
		}
	}

	if destination := destinationOf(stack.TransportEndpointID{}); destination.IsValid() {
		t.Errorf("a flow with no address produced %v", destination)
	}
}

// The two ways out fail for unrelated reasons, so the message names the one that failed.
func TestARefusalNamesTheWayOutThatFailed(t *testing.T) {
	for name, refusal := range map[string]struct {
		tunnelled bool
		err       error
		says      string
	}{
		"past the tunnel": {false, errors.New("no route to host"), "past the tunnel"},
		"no such family":  {true, ErrNoAddress, "no address of that family"},
		"timed out": {
			true,
			fmt.Errorf("dial inside the tunnel: %w", context.DeadlineExceeded),
			"timed out",
		},
		"refused inside": {true, errors.New("connection reset by peer"), "into the tunnel"},
	} {
		_, message := refusalOf(refusal.tunnelled, refusal.err)
		if !strings.Contains(message, refusal.says) {
			t.Errorf("%s: %q does not say %q", name, message, refusal.says)
		}
		if refusal.tunnelled && strings.Contains(message, "past the tunnel") {
			t.Errorf("%s: a refusal inside the tunnel reads as one past it", name)
		}
	}

	_, unexplained := refusalOf(true, errors.New("connection reset by peer"))
	if !strings.Contains(unexplained, "connection reset by peer") {
		t.Errorf("a refusal with no reason of its own dropped its cause: %q", unexplained)
	}
}

// An IPv4-mapped address is the same address as the plain one.
func TestAMappedDestinationIsUnmapped(t *testing.T) {
	mapped := netip.MustParseAddr("::ffff:198.51.100.7")
	destination := destinationOf(stack.TransportEndpointID{
		LocalAddress: tcpip.AddrFrom16(mapped.As16()),
		LocalPort:    443,
	})

	if destination.Addr() != netip.MustParseAddr("198.51.100.7") {
		t.Errorf("destination = %v", destination)
	}
}

// A flow a censor cut shows only in the relay counts: bytes went out, none came back.
func TestTheRelayAnswersWithWhatCrossedIt(t *testing.T) {
	for name, answered := range map[string]bool{
		"a flow that was answered":  true,
		"a flow that heard nothing": false,
	} {
		application, local := net.Pipe()
		far, remote := net.Pipe()
		handler := NewHandler(nil, nil, nil, nil, dpi.Strategy{}, nil)

		go func() {
			_, _ = application.Write([]byte("handshake"))
			if answered {
				answer := make([]byte, 16)
				_, _ = application.Read(answer)
			}
			_ = application.Close()
		}()
		go func() {
			request := make([]byte, 16)
			_, _ = far.Read(request)
			if answered {
				_, _ = far.Write([]byte("hello"))
			}
			_ = far.Close()
		}()

		received, sent := handler.relay(local, remote, false)
		if sent != int64(len("handshake")) {
			t.Errorf("%s: %d bytes left, wanted %d", name, sent, len("handshake"))
		}
		switch {
		case answered && received != int64(len("hello")):
			t.Errorf("%s: %d bytes came back, wanted %d", name, received, len("hello"))
		case !answered && received != 0:
			t.Errorf("%s: %d bytes came back where none should have", name, received)
		}
	}
}

// watchedAddress is where a watched flow went.
var watchedAddress = netip.MustParseAddrPort("198.51.100.7:443")

// noting is a classifier that remembers what it was told was unreachable or answered.
type noting struct {
	mutex    sync.Mutex
	names    []string
	answered []string
	// frozen is the part of [names] reported as a freeze.
	frozen []string
	heard  []string
	cut    []string
}

func (n *noting) KnownName(netip.AddrPort, uint8) (string, bool) { return "", false }

func (n *noting) ForName(string, netip.AddrPort) router.Direction {
	return router.DirectionDirect
}

func (n *noting) DirectionFor(string, netip.AddrPort, uint8) router.Direction {
	return router.DirectionDirect
}

func (n *noting) Default() router.Direction { return router.DirectionDirect }

func (n *noting) Undecided(netip.AddrPort, uint8) router.Direction { return router.DirectionDirect }

func (n *noting) NameOnTheWire(_ netip.Addr, named string) (string, bool) { return named, true }

func (n *noting) Claimed(router.Flow) (classify.Claim, bool) { return classify.Claim{}, false }

func (n *noting) ObserveDNS([]byte) {}

func (n *noting) MarkedStrategyFor(string, netip.AddrPort, uint8) (dpi.Strategy, string) {
	return dpi.Strategy{}, classify.MarkPolicy
}

func (n *noting) MatchContent([]byte) (dpi.Strategy, bool) { return dpi.Strategy{}, false }

func (n *noting) Doubted(string, netip.Addr) bool { return false }

func (n *noting) Alternative(string, netip.AddrPort) (classify.Attempt, bool) {
	return classify.Attempt{}, false
}

func (n *noting) Raced(classify.Attempt, classify.RaceAnswer) {}

func (n *noting) Epoch() uint64 { return 0 }

func (n *noting) Answered(name string, _ netip.Addr, _ uint64) {
	n.mutex.Lock()
	defer n.mutex.Unlock()
	n.answered = append(n.answered, name)
}

func (n *noting) NoteUnreachable(name string, _ netip.AddrPort, _ uint64) {
	n.mutex.Lock()
	defer n.mutex.Unlock()
	n.names = append(n.names, name)
}

func (n *noting) NoteFrozen(name string, _ netip.AddrPort, _ uint64) {
	n.mutex.Lock()
	defer n.mutex.Unlock()
	n.names = append(n.names, name)
	n.frozen = append(n.frozen, name)
}

func (n *noting) Heard(name string) {
	n.mutex.Lock()
	defer n.mutex.Unlock()
	n.heard = append(n.heard, name)
}

func (n *noting) NoteCut(name string, _ netip.AddrPort, _ uint64) {
	n.mutex.Lock()
	defer n.mutex.Unlock()
	n.cut = append(n.cut, name)
}

func (n *noting) notedFrozen() []string {
	n.mutex.Lock()
	defer n.mutex.Unlock()
	return append([]string(nil), n.frozen...)
}

func (n *noting) noted() []string {
	n.mutex.Lock()
	defer n.mutex.Unlock()
	return append([]string(nil), n.names...)
}

// A censor that drops leaves the flow open and silent for a minute, so the name
// is noted before the flow ends.
func TestAFlowThatGoesSilentIsNotedWhileItIsStillOpen(t *testing.T) {
	decider := &noting{}
	handler := NewHandler(decider, nil, nil, nil, dpi.Strategy{}, nil)
	handler.silence = 20 * time.Millisecond

	far, remote := net.Pipe()
	defer far.Close()
	go func() { _, _ = io.Copy(io.Discard, far) }()

	watched, settled := handler.watchForSilence(remote, nil, nil, "blocked.example", watchedAddress, 0, true, nil)
	defer watched.Close()
	if _, err := watched.Write([]byte("hello")); err != nil {
		t.Fatalf("writing the request: %v", err)
	}

	waitUntilNoted(t, decider)
	if noted := decider.noted(); noted[0] != "blocked.example" {
		t.Errorf("noted %q", noted)
	}

	// The flow ending afterwards is the same silence, not a second one.
	settled(0, 512, 0)
	if noted := decider.noted(); len(noted) != 1 {
		t.Errorf("one flow was noted %d times", len(noted))
	}
	if frozen := decider.notedFrozen(); len(frozen) != 0 {
		t.Errorf("a silent flow was reported as frozen: %q", frozen)
	}
	if failures := handler.Failures(); failures != (Failures{Silent: 1}) {
		t.Errorf("failures = %+v, want one silent flow", failures)
	}
}

func waitUntilNoted(t *testing.T, decider *noting) {
	t.Helper()
	deadline := time.After(2 * time.Second)
	for len(decider.noted()) == 0 {
		select {
		case <-deadline:
			t.Fatal("a flow that answered nothing was never noted")
		default:
			time.Sleep(time.Millisecond)
		}
	}
}

// A connection opened ahead of use has asked nothing, so the silence is counted
// from the first byte it sends.
func TestAFlowThatSentNothingIsNotNotedForItsSilence(t *testing.T) {
	decider := &noting{}
	handler := NewHandler(decider, nil, nil, nil, dpi.Strategy{}, nil)
	handler.silence = 20 * time.Millisecond

	far, remote := net.Pipe()
	defer far.Close()
	go func() { _, _ = io.Copy(io.Discard, far) }()

	watched, settled := handler.watchForSilence(remote, nil, nil, "preopened.example", watchedAddress, 0, true, nil)
	defer watched.Close()

	time.Sleep(80 * time.Millisecond)
	if noted := decider.noted(); len(noted) != 0 {
		t.Fatalf("a flow that sent nothing was noted: %q", noted)
	}

	if _, err := watched.Write([]byte("hello")); err != nil {
		t.Fatalf("writing the request: %v", err)
	}
	waitUntilNoted(t, decider)

	settled(0, 5, 0)
	if failures := handler.Failures(); failures != (Failures{Silent: 1}) {
		t.Errorf("failures = %+v, want one silent flow", failures)
	}
}

// A flow that ends without having sent anything was never refused anything.
func TestAFlowThatEndedWithoutSendingIsNotNoted(t *testing.T) {
	decider := &noting{}
	handler := NewHandler(decider, nil, nil, nil, dpi.Strategy{}, nil)
	handler.silence = 20 * time.Millisecond

	far, remote := net.Pipe()
	defer far.Close()

	_, settled := handler.watchForSilence(remote, nil, nil, "preopened.example", watchedAddress, 0, true, nil)
	settled(0, 0, 0)
	time.Sleep(60 * time.Millisecond)

	if noted := decider.noted(); len(noted) != 0 {
		t.Errorf("noted %q", noted)
	}
	if failures := handler.Failures(); failures != (Failures{}) {
		t.Errorf("failures = %+v, want none", failures)
	}
}

// The payload read to find the name was already sent, so the silence counts from then.
func TestASentPrefixStartsTheSilence(t *testing.T) {
	decider := &noting{}
	handler := NewHandler(decider, nil, nil, nil, dpi.Strategy{}, nil)
	handler.silence = 20 * time.Millisecond

	far, remote := net.Pipe()
	defer far.Close()

	watched, _ := handler.watchForSilence(remote, nil, []byte("hello"), "blocked.example", watchedAddress, 0, true, nil)
	defer watched.Close()

	waitUntilNoted(t, decider)
	if failures := handler.Failures(); failures != (Failures{Silent: 1}) {
		t.Errorf("failures = %+v, want one silent flow", failures)
	}
}

func TestAFlowThatDiedUnansweredIsNotedAtOnce(t *testing.T) {
	decider := &noting{}
	handler := NewHandler(decider, nil, nil, nil, dpi.Strategy{}, nil)
	handler.silence = time.Hour

	far, remote := net.Pipe()
	defer far.Close()

	_, settled := handler.watchForSilence(remote, nil, nil, "blocked.example", watchedAddress, 0, true, nil)
	settled(0, 512, 0)

	if noted := decider.noted(); len(noted) != 1 || noted[0] != "blocked.example" {
		t.Errorf("noted %q", noted)
	}
	if failures := handler.Failures(); failures != (Failures{Reset: 1}) {
		t.Errorf("failures = %+v, want one flow closed unanswered", failures)
	}
}

// A flow already written with the bypass, one inside the tunnel and one nobody
// could name have nothing to learn.
func TestAFlowWithNothingToLearnIsNotWatched(t *testing.T) {
	decider := &noting{}
	handler := NewHandler(decider, nil, nil, nil, dpi.Strategy{}, nil)
	handler.silence = 20 * time.Millisecond

	far, remote := net.Pipe()
	defer far.Close()

	untouched, settled := handler.watchForSilence(remote, nil, nil, "", watchedAddress, 0, true, nil)
	if untouched != remote {
		t.Error("a flow nobody could name was wrapped anyway")
	}
	settled(0, 512, 0)

	_, notWatched := handler.watchForSilence(remote, nil, nil, "written.example", watchedAddress, 0, false, nil)
	notWatched(0, 512, 0)

	time.Sleep(60 * time.Millisecond)
	if noted := decider.noted(); len(noted) != 0 {
		t.Errorf("noted %q", noted)
	}
}

// An answer of one byte is an answer.
func TestAFlowThatWasAnsweredIsNotNoted(t *testing.T) {
	decider := &noting{}
	handler := NewHandler(decider, nil, nil, nil, dpi.Strategy{}, nil)
	handler.silence = 40 * time.Millisecond

	far, remote := net.Pipe()
	defer far.Close()

	watched, settled := handler.watchForSilence(remote, nil, nil, "answered.example", watchedAddress, 0, true, nil)
	go func() { _, _ = far.Write([]byte("o")) }()

	buffer := make([]byte, 1)
	if _, err := watched.Read(buffer); err != nil {
		t.Fatalf("reading the answer: %v", err)
	}
	time.Sleep(80 * time.Millisecond)
	settled(1, 512, 0)

	if noted := decider.noted(); len(noted) != 0 {
		t.Errorf("a flow that answered was noted as unreachable: %q", noted)
	}
	if failures := handler.Failures(); failures != (Failures{}) {
		t.Errorf("a flow that answered was counted as failed: %+v", failures)
	}
}

// A hello never answered is closed so the application retries soon. A plain
// request may be slow to answer and is left alone.
func TestAnUnansweredHelloIsClosed(t *testing.T) {
	for name, test := range map[string]struct {
		request []byte
		answer  bool
		closed  bool
	}{
		"a silent hello":    {request: hello(0x01, nil), closed: true},
		"a silent request":  {request: []byte(plainRequest)},
		"an answered hello": {request: hello(0x01, nil), answer: true},
	} {
		t.Run(name, func(t *testing.T) {
			handler := NewHandler(&noting{}, nil, nil, nil, dpi.Strategy{}, nil)
			handler.silence = time.Hour
			handler.quiet = 20 * time.Millisecond

			far, remote := net.Pipe()
			defer far.Close()
			go func() {
				_, _ = far.Read(make([]byte, 512))
				if test.answer {
					_, _ = far.Write([]byte("o"))
				}
			}()

			watched, settled := handler.watchForSilence(remote, nil, nil, "quiet.example", watchedAddress, 0, true, nil)
			defer watched.Close()
			if _, err := watched.Write(test.request); err != nil {
				t.Fatalf("writing the request: %v", err)
			}
			read := make(chan error, 1)
			go func() {
				buffer := make([]byte, 1)
				_, err := watched.Read(buffer)
				if err == nil {
					_, err = watched.Read(buffer)
				}
				read <- err
			}()

			select {
			case err := <-read:
				if !test.closed {
					t.Errorf("the flow ended: %v", err)
				}
			case <-time.After(200 * time.Millisecond):
				if test.closed {
					t.Error("an unanswered hello was left open")
				}
			}
			settled(0, int64(len(test.request)), 0)
		})
	}
}

// A bypassed body that stalls below the ceiling is a block that freezes evasion,
// which the silence timer misses because the first byte already answered.
func TestABypassedFlowThatFreezesMidBodyIsNoted(t *testing.T) {
	decider := &noting{}
	handler := NewHandler(decider, nil, nil, nil, dpi.Strategy{}, nil)
	handler.silence = time.Hour
	handler.freezeStall = 20 * time.Millisecond

	far, remote := net.Pipe()
	defer far.Close()

	watched, settled := handler.watchForSilence(remote, nil, nil, "frozen.example", watchedAddress, 0, true, &dpi.Stage{})
	defer watched.Close()
	go func() { _, _ = far.Write([]byte("some bytes then nothing more")) }()

	buffer := make([]byte, 64)
	if _, err := watched.Read(buffer); err != nil {
		t.Fatalf("reading the first bytes: %v", err)
	}

	deadline := time.After(2 * time.Second)
	for len(decider.noted()) == 0 {
		select {
		case <-deadline:
			t.Fatal("a bypassed flow that froze mid-body was never noted")
		default:
			time.Sleep(time.Millisecond)
		}
	}
	if noted := decider.noted(); noted[0] != "frozen.example" {
		t.Errorf("noted %q", noted)
	}
	if frozen := decider.notedFrozen(); len(frozen) != 1 {
		t.Errorf("the freeze was reported as a freeze %d times", len(frozen))
	}

	// The received bytes must not also fire the zero-byte path.
	settled(28, 512, 0)
	if noted := decider.noted(); len(noted) != 1 {
		t.Errorf("one frozen flow was noted %d times", len(noted))
	}
	if failures := handler.Failures(); failures != (Failures{Frozen: 1}) {
		t.Errorf("failures = %+v, want one frozen flow", failures)
	}
}

// A body that flowed past the ceiling is moving, so a later pause is not a failing set.
func TestABypassedFlowPastTheCeilingIsNotNoted(t *testing.T) {
	decider := &noting{}
	handler := NewHandler(decider, nil, nil, nil, dpi.Strategy{}, nil)
	handler.silence = time.Hour
	handler.freezeStall = 20 * time.Millisecond

	far, remote := net.Pipe()
	defer far.Close()

	watched, settled := handler.watchForSilence(remote, nil, nil, "moving.example", watchedAddress, 0, true, &dpi.Stage{})
	defer watched.Close()

	body := make([]byte, freezeCeiling+1024)
	go func() { _, _ = far.Write(body) }()

	buffer := make([]byte, 32*1024)
	read := 0
	for read <= freezeCeiling {
		count, err := watched.Read(buffer)
		read += count
		if err != nil {
			t.Fatalf("reading the body: %v", err)
		}
	}

	time.Sleep(60 * time.Millisecond)
	settled(int64(read), 512, 0)
	if noted := decider.noted(); len(noted) != 0 {
		t.Errorf("a flow that moved past the ceiling was noted: %q", noted)
	}
	decider.mutex.Lock()
	defer decider.mutex.Unlock()
	if len(decider.answered) != 1 || decider.answered[0] != "moving.example" {
		t.Errorf("a flow that moved past the ceiling was reported answered as %q", decider.answered)
	}
}

// tlsRecords is application data the way a server writes it: whole records of
// [size] bytes each.
func tlsRecords(count int, size int) []byte {
	var out []byte
	for range count {
		out = append(out, 0x17, 0x03, 0x03, byte(size>>8), byte(size))
		out = append(out, make([]byte, size)...)
	}
	return out
}

// stallAfter writes [answer] down a watched flow, reads it all, waits out the
// stall and returns what was noted. The connection stays open.
func stallAfter(t *testing.T, answer []byte, bypassed bool) []string {
	t.Helper()

	decider := &noting{}
	handler := NewHandler(decider, nil, nil, nil, dpi.Strategy{}, nil)
	handler.silence = time.Hour
	handler.freezeStall = 20 * time.Millisecond

	far, remote := net.Pipe()
	defer far.Close()

	var stage *dpi.Stage
	if bypassed {
		stage = &dpi.Stage{}
	}
	watched, settled := handler.watchForSilence(remote, nil, nil, "frozen.example", watchedAddress, 0, true, stage)
	defer watched.Close()
	go func() { _, _ = far.Write(answer) }()

	buffer := make([]byte, 32*1024)
	for read := 0; read < len(answer); {
		count, err := watched.Read(buffer)
		if err != nil {
			t.Fatalf("reading the answer: %v", err)
		}
		read += count
	}
	time.Sleep(80 * time.Millisecond)
	settled(int64(len(answer)), 512, 0)
	return decider.noted()
}

// A filter that limits a destination network freezes the answer inside a record.
func TestAPlainFlowFrozenInsideATLSRecordIsNoted(t *testing.T) {
	answer := tlsRecords(1, 16*1024)
	answer = append(answer, tlsRecords(1, 16*1024)[:4000]...)

	if noted := stallAfter(t, answer, false); len(noted) != 1 || noted[0] != "frozen.example" {
		t.Errorf("noted %q", noted)
	}
}

// A box that resets a body it let start leaves the record unfinished.
func TestAnAnswerResetInsideATLSRecordIsNotedAsCut(t *testing.T) {
	whole := tlsRecords(1, 4000)
	for _, test := range []struct {
		answer []byte
		err    error
		want   int
	}{
		{append(tlsRecords(1, 4000), whole[:900]...), syscall.ECONNRESET, 1},
		{whole, syscall.ECONNRESET, 0},
		{append(tlsRecords(1, 4000), whole[:900]...), io.EOF, 0},
		{append(tlsRecords(4, 16*1024), whole[:900]...), syscall.ECONNRESET, 0},
	} {
		decider := &noting{}
		handler := NewHandler(decider, nil, nil, nil, dpi.Strategy{}, nil)
		remote := &endingWith{answer: bytes.NewReader(test.answer), err: test.err}
		watched, settled := handler.watchForSilence(remote, nil, nil, "cut.example", watchedAddress, 0, true, nil)
		received, _ := io.Copy(io.Discard, watched)
		settled(received, 512, 0)

		if len(decider.cut) != test.want {
			t.Errorf("%d bytes ending with %v were noted %q, want %d", len(test.answer), test.err, decider.cut, test.want)
		}
		if len(decider.heard) != 1 {
			t.Errorf("heard %q, want the flow once", decider.heard)
		}
	}
}

// endingWith is a far end that says [answer] and then fails with [err].
type endingWith struct {
	net.Conn
	answer *bytes.Reader
	err    error
}

func (e *endingWith) Read(buffer []byte) (int, error) {
	if e.answer.Len() > 0 {
		return e.answer.Read(buffer)
	}
	return 0, e.err
}

// A response that finished stops at a record boundary: a small page, not a block.
func TestATLSAnswerStoppedAtARecordBoundaryIsNotNoted(t *testing.T) {
	for _, bypassed := range []bool{false, true} {
		if noted := stallAfter(t, tlsRecords(2, 4000), bypassed); len(noted) != 0 {
			t.Errorf("bypassed %v: a finished answer was noted: %q", bypassed, noted)
		}
	}
}

// An answer that is not TLS has no records, so a stall is as likely a finished page.
func TestAPlainFlowOfAnotherShapeIsNotNotedForAStall(t *testing.T) {
	if noted := stallAfter(t, []byte("some bytes then nothing more"), false); len(noted) != 0 {
		t.Errorf("noted %q", noted)
	}
}

// A handshake larger than one segment reaches the stack in pieces, and positions
// measured from the end need the whole payload.
func TestTheBypassIsHandedTheWholePayloadAndNotItsFirstPiece(t *testing.T) {
	handler := NewHandler(nil, nil, nil, nil, dpi.Strategy{}, nil)

	near, far := net.Pipe()
	defer near.Close()
	defer far.Close()

	request := "GET / HTTP/1.1\r\nHost: www.example.com\r\n\r\n"
	go func() {
		_, _ = far.Write([]byte(request[:20]))
		_, _ = far.Write([]byte(request[20:]))
	}()

	if got, _ := handler.firstPayload(near); string(got) != request {
		t.Errorf("the bypass would have been written against %q", got)
	}
}

// refusingDecider answers with one direction and remembers whether the name of
// the destination was ever asked for.
type refusingDecider struct {
	direction router.Direction
}

func (d refusingDecider) KnownName(netip.AddrPort, uint8) (string, bool) {
	return "blocked.example.com", true
}
func (d refusingDecider) ForName(string, netip.AddrPort) router.Direction { return d.direction }
func (d refusingDecider) DirectionFor(string, netip.AddrPort, uint8) router.Direction {
	return d.direction
}
func (d refusingDecider) Default() router.Direction { return router.DirectionDirect }
func (d refusingDecider) Undecided(netip.AddrPort, uint8) router.Direction {
	return router.DirectionDirect
}
func (d refusingDecider) ObserveDNS([]byte)                              {}
func (d refusingDecider) NoteUnreachable(string, netip.AddrPort, uint64) {}
func (d refusingDecider) NoteFrozen(string, netip.AddrPort, uint64)      {}
func (d refusingDecider) Epoch() uint64                                  { return 0 }
func (d refusingDecider) Answered(string, netip.Addr, uint64)            {}
func (d refusingDecider) Heard(string)                                   {}
func (d refusingDecider) NoteCut(string, netip.AddrPort, uint64)         {}
func (d refusingDecider) Doubted(string, netip.Addr) bool                { return false }
func (d refusingDecider) MarkedStrategyFor(string, netip.AddrPort, uint8) (dpi.Strategy, string) {
	return dpi.Strategy{}, classify.MarkPolicy
}

func (d refusingDecider) MatchContent([]byte) (dpi.Strategy, bool) {
	return dpi.Strategy{}, false
}

func (d refusingDecider) Alternative(string, netip.AddrPort) (classify.Attempt, bool) {
	return classify.Attempt{}, false
}

func (d refusingDecider) Raced(classify.Attempt, classify.RaceAnswer) {}

func (d refusingDecider) NameOnTheWire(netip.Addr, string) (string, bool) {
	return "blocked.example.com", true
}

func (d refusingDecider) Claimed(router.Flow) (classify.Claim, bool) {
	return classify.Claim{}, false
}

// terminated stands in for the connection the stack hands over: a pipe with the
// endpoint identifier of the flow the application opened.
type terminated struct {
	net.Conn
	id stack.TransportEndpointID
}

func (t terminated) ID() stack.TransportEndpointID { return t.id }

// A refused flow is closed so the stack sends a reset. The handler has no
// dialler, so dialling would panic.
func TestARefusedStreamIsClosedWithoutBeingDialled(t *testing.T) {
	handler := NewHandler(
		refusingDecider{direction: router.DirectionBlock},
		nil, nil, nil, dpi.Strategy{}, nil,
	)

	application, terminating := net.Pipe()
	defer application.Close()

	done := make(chan struct{})
	go func() {
		defer close(done)
		handler.serveTCP(terminated{Conn: terminating, id: stack.TransportEndpointID{
			LocalAddress:  tcpip.AddrFrom4([4]byte{198, 51, 100, 7}),
			LocalPort:     443,
			RemoteAddress: tcpip.AddrFrom4([4]byte{10, 8, 1, 2}),
			RemotePort:    51234,
		}})
	}()

	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("a refused flow was not closed")
	}

	if handler.Blocked() != 1 {
		t.Errorf("the handler counted %d refusals", handler.Blocked())
	}
	if _, err := application.Read(make([]byte, 1)); err == nil {
		t.Error("the application side of a refused flow was left open")
	}
}

// fakeDelivery answers reachability by family alone, as a session would read it
// off a protected socket.
type fakeDelivery struct {
	canTunnel bool
	canBypass bool
}

func (d fakeDelivery) CanTunnel(netip.Addr) bool { return d.canTunnel }
func (d fakeDelivery) CanBypass(netip.Addr) bool { return d.canBypass }

// A bypass flow of a family the protected socket cannot reach is reset, since a
// finished handshake would show the application that family works. The handler
// has no dialler, so dialling would panic.
func TestABypassStreamTheDeviceCannotReachIsClosedWithoutBeingDialled(t *testing.T) {
	handler := NewHandler(
		refusingDecider{direction: router.DirectionDirect},
		nil, nil, nil, dpi.Strategy{}, nil,
	)
	handler.delivery = fakeDelivery{canTunnel: true, canBypass: false}

	application, terminating := net.Pipe()
	defer application.Close()

	destination := netip.MustParseAddr("2001:db8::1")
	source := netip.MustParseAddr("fd12:3456:789a::a08:102")
	done := make(chan struct{})
	go func() {
		defer close(done)
		handler.serveTCP(terminated{Conn: terminating, id: stack.TransportEndpointID{
			LocalAddress:  tcpip.AddrFrom16(destination.As16()),
			LocalPort:     443,
			RemoteAddress: tcpip.AddrFrom16(source.As16()),
			RemotePort:    51234,
		}})
	}()

	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("an unreachable bypass flow was not closed")
	}

	if handler.Refused() != 1 {
		t.Errorf("the handler counted %d refusals", handler.Refused())
	}
	if failures := handler.Failures(); failures != (Failures{}) {
		t.Errorf("a family the device lacks was counted as the network failing: %+v", failures)
	}
	if _, err := application.Read(make([]byte, 1)); err == nil {
		t.Error("the application side of an unreachable flow was left open")
	}
}

// A connection that never opened is counted apart from failures after a handshake.
func TestAConnectionPastTheTunnelThatNeverOpenedIsCounted(t *testing.T) {
	handler := NewHandler(
		refusingDecider{direction: router.DirectionDirect},
		NewDialer(&scriptedProtector{allow: false}),
		nil, nil, dpi.Strategy{}, nil,
	)

	application, terminating := net.Pipe()
	defer application.Close()

	done := make(chan struct{})
	go func() {
		defer close(done)
		handler.serveTCP(terminated{Conn: terminating, id: stack.TransportEndpointID{
			LocalAddress:  tcpip.AddrFrom4([4]byte{127, 0, 0, 1}),
			LocalPort:     9,
			RemoteAddress: tcpip.AddrFrom4([4]byte{10, 8, 1, 2}),
			RemotePort:    51234,
		}})
	}()

	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("a flow whose connection failed was not closed")
	}

	if failures := handler.Failures(); failures != (Failures{Unopened: 1}) {
		t.Errorf("failures = %+v, want one connection that never opened", failures)
	}
}

// readingDecider knows the name of every destination and counts the names it
// was told had been read out of a stream.
type readingDecider struct {
	refusingDecider
	read atomic.Int64
}

func (d *readingDecider) ForName(string, netip.AddrPort) router.Direction {
	d.read.Add(1)
	return d.direction
}

func TestAKnownNameIsNotCountedAsRead(t *testing.T) {
	decider := &readingDecider{refusingDecider: refusingDecider{direction: router.DirectionBlock}}
	handler := NewHandler(decider, nil, nil, nil, dpi.Strategy{}, nil)

	application, terminating := net.Pipe()
	defer application.Close()
	handler.serveTCP(terminated{Conn: terminating, id: stack.TransportEndpointID{
		LocalAddress:  tcpip.AddrFrom4([4]byte{198, 51, 100, 7}),
		LocalPort:     443,
		RemoteAddress: tcpip.AddrFrom4([4]byte{10, 8, 1, 2}),
		RemotePort:    51234,
	}})

	if read := decider.read.Load(); read != 0 {
		t.Errorf("a known name was counted as read %d times", read)
	}
	if handler.Read() != 0 {
		t.Errorf("the handler read %d streams for a name it knew", handler.Read())
	}
}

// A set that writes no stream acts on datagrams or the socket alone, so the flow is dialled without a read.
func TestABypassThatWritesNoStreamIsNotRead(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	accepted := make(chan net.Conn, 1)
	go func() {
		connection, err := listener.Accept()
		if err == nil {
			accepted <- connection
		}
	}()

	handler := NewHandler(
		refusingDecider{direction: router.DirectionDirectDPI},
		NewDialer(&scriptedProtector{allow: true}),
		nil, nil, dpi.Strategy{}, nil,
	)
	application, terminating := net.Pipe()
	defer application.Close()
	port := uint16(listener.Addr().(*net.TCPAddr).Port)
	go handler.serveTCP(terminated{Conn: terminating, id: stack.TransportEndpointID{
		LocalAddress:  tcpip.AddrFrom4([4]byte{127, 0, 0, 1}),
		LocalPort:     port,
		RemoteAddress: tcpip.AddrFrom4([4]byte{10, 8, 1, 2}),
		RemotePort:    51234,
	}})

	select {
	case connection := <-accepted:
		_ = connection.Close()
	case <-time.After(sniffTimeout / 2):
		t.Fatal("a flow with no stream to write was held for a read")
	}
}

// watchingDecider remembers every payload it was handed as a resolver answer.
type watchingDecider struct {
	noting

	mutex sync.Mutex
	seen  [][]byte
}

func (w *watchingDecider) ObserveDNS(payload []byte) {
	w.mutex.Lock()
	defer w.mutex.Unlock()
	w.seen = append(w.seen, append([]byte(nil), payload...))
}

func (w *watchingDecider) observed() int {
	w.mutex.Lock()
	defer w.mutex.Unlock()
	return len(w.seen)
}

// The socket outside the tunnel is unconnected, so a datagram from anywhere lands
// on it and must not reach the application or the classifier.
func TestADatagramFromAnywhereElseIsNotAnAnswer(t *testing.T) {
	far, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("the far end would not listen: %v", err)
	}
	defer far.Close()
	stranger, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("the stranger would not listen: %v", err)
	}
	defer stranger.Close()

	outside, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("the association would not open: %v", err)
	}
	defer outside.Close()
	application, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("the application end would not open: %v", err)
	}
	defer application.Close()

	decider := &watchingDecider{}
	handler := NewHandler(decider, nil, nil, nil, dpi.Strategy{}, nil)
	expected := far.LocalAddr().(*net.UDPAddr).AddrPort()

	done := make(chan struct{})
	go func() {
		defer close(done)
		handler.copyDatagrams(
			application, outside, application.LocalAddr(), expected, func() {}, true, &association{timeout: time.Minute})
	}()

	to := outside.LocalAddr()
	if _, err = stranger.WriteTo([]byte("spoofed"), to); err != nil {
		t.Fatalf("the stranger could not send: %v", err)
	}
	if _, err = far.WriteTo([]byte("answer"), to); err != nil {
		t.Fatalf("the far end could not send: %v", err)
	}

	_ = application.SetReadDeadline(time.Now().Add(2 * time.Second))
	buffer := make([]byte, 64)
	count, _, err := application.ReadFrom(buffer)
	if err != nil {
		t.Fatalf("nothing reached the application: %v", err)
	}
	if got := string(buffer[:count]); got != "answer" {
		t.Errorf("the application was handed %q, want the answer of the far end", got)
	}
	if observed := decider.observed(); observed != 1 {
		t.Errorf("the classifier was shown %d payloads, want the answer alone", observed)
	}

	_ = outside.Close()
	<-done
}

// An association that only sends past the idle timeout still gets its first answer.
func TestADatagramAssociationIsQuietOnlyWhenBothDirectionsAre(t *testing.T) {
	const timeout = 100 * time.Millisecond
	open := func(name string) net.PacketConn {
		socket, err := net.ListenPacket("udp", "127.0.0.1:0")
		if err != nil {
			t.Fatalf("the %s would not open: %v", name, err)
		}
		t.Cleanup(func() { _ = socket.Close() })
		return socket
	}
	client, application, outside, far := open("client"), open("application end"), open("association"), open("far end")
	go func() {
		buffer := make([]byte, 64)
		for {
			if _, _, err := far.ReadFrom(buffer); err != nil {
				return
			}
		}
	}()

	handler := NewHandler(&watchingDecider{}, nil, nil, nil, dpi.Strategy{}, nil)
	both := &association{timeout: timeout}
	both.carried()
	done := make(chan struct{}, 2)
	go func() {
		_ = handler.copyDatagrams(outside, application, far.LocalAddr(), netip.AddrPort{}, nil, false, both)
		done <- struct{}{}
	}()
	go func() {
		_ = handler.copyDatagrams(
			application, outside, client.LocalAddr(), far.LocalAddr().(*net.UDPAddr).AddrPort(), func() {}, false, both)
		done <- struct{}{}
	}()

	for range 10 {
		if _, err := client.WriteTo([]byte("request"), application.LocalAddr()); err != nil {
			t.Fatalf("the client could not send: %v", err)
		}
		time.Sleep(timeout / 2)
	}
	if _, err := far.WriteTo([]byte("answer"), outside.LocalAddr()); err != nil {
		t.Fatalf("the far end could not send: %v", err)
	}
	_ = client.SetReadDeadline(time.Now().Add(time.Second))
	buffer := make([]byte, 64)
	count, _, err := client.ReadFrom(buffer)
	if err != nil || string(buffer[:count]) != "answer" {
		t.Fatalf("the client got %q, %v; want the answer after a long send", buffer[:count], err)
	}

	for range 2 {
		select {
		case <-done:
		case <-time.After(10 * timeout):
			t.Fatal("a direction outlived an association quiet both ways")
		}
	}
}

func dnsMessage(t *testing.T, response bool, questions ...string) []byte {
	t.Helper()
	builder := dnsmessage.NewBuilder(nil, dnsmessage.Header{ID: 0x1234, Response: response, RecursionDesired: true})
	if err := builder.StartQuestions(); err != nil {
		t.Fatalf("the questions would not start: %v", err)
	}
	for _, name := range questions {
		question := dnsmessage.Question{
			Name: dnsmessage.MustNewName(name), Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET,
		}
		if err := builder.Question(question); err != nil {
			t.Fatalf("the question %s would not fit: %v", name, err)
		}
	}
	message, err := builder.Finish()
	if err != nil {
		t.Fatalf("the message would not finish: %v", err)
	}
	return message
}

func TestOnlyAMessageAboutOneQuestionReadsAsDNS(t *testing.T) {
	handshake := make([]byte, 148)
	handshake[0] = 1
	for name, want := range map[string]struct {
		datagram []byte
		dns      bool
	}{
		"query":                   {dnsMessage(t, false, "example.com."), true},
		"answer":                  {dnsMessage(t, true, "example.com."), true},
		"two questions":           {dnsMessage(t, false, "example.com.", "example.org."), false},
		"no question":             {dnsMessage(t, false), false},
		"a WireGuard handshake":   {handshake, false},
		"shorter than its header": {[]byte{0x12, 0x34, 0x01}, false},
		"text":                    {[]byte("GET / HTTP/1.1\r\n\r\n"), false},
	} {
		t.Run(name, func(t *testing.T) {
			if got := isDNSMessage(want.datagram); got != want.dns {
				t.Errorf("isDNSMessage = %v, want %v", got, want.dns)
			}
		})
	}
}

// relayAssociation copies both directions of [both] between a client and a far
// end that answers nothing, and reports each direction as it ends.
func relayAssociation(t *testing.T, both *association) (client, application net.PacketConn, done <-chan struct{}) {
	t.Helper()
	open := func(name string) net.PacketConn {
		socket, err := net.ListenPacket("udp", "127.0.0.1:0")
		if err != nil {
			t.Fatalf("the %s would not open: %v", name, err)
		}
		t.Cleanup(func() { _ = socket.Close() })
		return socket
	}
	client, application = open("client"), open("application end")
	outside, far := open("association"), open("far end")
	go func() {
		buffer := make([]byte, 512)
		for {
			if _, _, err := far.ReadFrom(buffer); err != nil {
				return
			}
		}
	}()

	handler := NewHandler(&watchingDecider{}, nil, nil, nil, dpi.Strategy{}, nil)
	both.carried()
	ended := make(chan struct{}, 2)
	go func() {
		_ = handler.copyDatagrams(outside, application, far.LocalAddr(), netip.AddrPort{}, nil, false, both)
		ended <- struct{}{}
	}()
	go func() {
		_ = handler.copyDatagrams(
			application, outside, client.LocalAddr(), far.LocalAddr().(*net.UDPAddr).AddrPort(), func() {}, true, both)
		ended <- struct{}{}
	}()
	return client, application, ended
}

func TestADNSAssociationEndsAtItsBriefTimeout(t *testing.T) {
	const brief = 100 * time.Millisecond
	client, application, ended := relayAssociation(t, &association{timeout: time.Minute, brief: brief})

	if _, err := client.WriteTo(dnsMessage(t, false, "example.com."), application.LocalAddr()); err != nil {
		t.Fatalf("the client could not send: %v", err)
	}
	for range 2 {
		select {
		case <-ended:
		case <-time.After(20 * brief):
			t.Fatal("an association that carried only DNS outlived its brief timeout")
		}
	}
}

// Another protocol may run on port 53 and stay quiet between packets for longer.
func TestADatagramThatIsNotDNSKeepsTheAssociationForItsFullTimeout(t *testing.T) {
	const brief = 50 * time.Millisecond
	both := &association{timeout: time.Minute, brief: brief}
	client, application, ended := relayAssociation(t, both)

	if _, err := client.WriteTo([]byte("not a resolver"), application.LocalAddr()); err != nil {
		t.Fatalf("the client could not send: %v", err)
	}
	select {
	case <-ended:
		t.Fatal("an association carrying another protocol ended at the brief timeout")
	case <-time.After(10 * brief):
	}
	if !both.lengthened.Load() {
		t.Error("the association still holds the brief timeout after a datagram that is not DNS")
	}
}

// servingTelegram claims every address as a datacenter and counts the flows it
// was handed, handing each back with [unclaimed] where that is set.
type servingTelegram struct {
	served    atomic.Int64
	unclaimed []byte
}

func (s *servingTelegram) Match(netip.Addr) (int, bool) { return 2, true }

func (s *servingTelegram) Serve(context.Context, int, netip.AddrPort, net.Conn) (int64, int64, []byte) {
	s.served.Add(1)
	return 0, 0, s.unclaimed
}

// dialingTunnel refuses every flow and counts the ones it was asked to carry.
type dialingTunnel struct{ dialled atomic.Int64 }

func (d *dialingTunnel) DialTunnel(context.Context, netip.AddrPort) (net.Conn, error) {
	d.dialled.Add(1)
	return nil, errors.New("refused")
}

// A Telegram flow that belongs to the tunnel is not bridged past it.
func TestTheTelegramRelayTakesOnlyFlowsPastTheTunnel(t *testing.T) {
	for _, direction := range []router.Direction{router.DirectionTunnel, router.DirectionDirect} {
		relay := &servingTelegram{}
		tunnel := &dialingTunnel{}
		handler := NewHandler(refusingDecider{direction: direction}, nil, tunnel, nil, dpi.Strategy{}, nil)
		handler.telegram = relay

		application, terminating := net.Pipe()
		handler.serveTCP(terminated{Conn: terminating, id: stack.TransportEndpointID{
			LocalAddress:  tcpip.AddrFrom4([4]byte{149, 154, 167, 51}),
			LocalPort:     443,
			RemoteAddress: tcpip.AddrFrom4([4]byte{10, 8, 1, 2}),
			RemotePort:    51234,
		}})
		application.Close()

		bridged := direction.PastTheTunnel()
		if got := relay.served.Load() == 1; got != bridged {
			t.Errorf("%v: bridged = %v", direction, got)
		}
		if got := tunnel.dialled.Load() == 1; got == bridged {
			t.Errorf("%v: dialled inside the tunnel = %v", direction, got)
		}
	}
}

// The carried flow begins with the bytes the relay read to tell it apart.
func TestAFlowTheTelegramRelayHandsBackIsCarriedWhole(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	arrived := make(chan string, 1)
	go func() {
		connection, err := listener.Accept()
		if err != nil {
			return
		}
		defer connection.Close()
		_ = connection.SetReadDeadline(time.Now().Add(3 * time.Second))
		request, _ := io.ReadAll(connection)
		arrived <- string(request)
	}()

	handler := NewHandler(
		refusingDecider{direction: router.DirectionDirect},
		NewDialer(&scriptedProtector{allow: true}),
		nil, nil, dpi.Strategy{}, nil,
	)
	handler.telegram = &servingTelegram{unclaimed: []byte("GET / HTTP/1.1\r\n")}

	application, terminating := net.Pipe()
	port := uint16(listener.Addr().(*net.TCPAddr).Port)
	done := make(chan struct{})
	go func() {
		defer close(done)
		handler.serveTCP(terminated{Conn: terminating, id: stack.TransportEndpointID{
			LocalAddress:  tcpip.AddrFrom4([4]byte{127, 0, 0, 1}),
			LocalPort:     port,
			RemoteAddress: tcpip.AddrFrom4([4]byte{10, 8, 1, 2}),
			RemotePort:    51234,
		}})
	}()
	if _, err := application.Write([]byte("Host: example\r\n\r\n")); err != nil {
		t.Fatal(err)
	}
	_ = application.Close()

	select {
	case request := <-arrived:
		if want := "GET / HTTP/1.1\r\nHost: example\r\n\r\n"; request != want {
			t.Errorf("the far end was sent %q, want %q", request, want)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("the flow was not carried")
	}
	<-done
}

// answering is the far end of one way of writing a flow: it reads the
// handshake and, after [after], answers with [reply], or never where [reply]
// is empty.
func answering(t *testing.T, reply string, after time.Duration) net.Conn {
	t.Helper()
	near, far := net.Pipe()
	go func() {
		_, _ = far.Read(make([]byte, 64))
		if reply == "" {
			return
		}
		time.Sleep(after)
		_, _ = far.Write([]byte(reply))
	}()
	t.Cleanup(func() { _ = far.Close() })
	return near
}

// serverHello is the head of a server's answer to a ClientHello, ending in
// [tag] so that the test can tell whose answer it replayed.
func serverHello(tag string) string { return "\x16\x03\x03\x00\x40\x02" + tag }

// dialled is a second way that has already connected.
func dialled(connection net.Conn) func(context.Context) (net.Conn, error) {
	return func(context.Context) (net.Conn, error) { return connection, nil }
}

// The retry after a dead flow is sent two ways and the way that answers first is kept.
func TestARaceKeepsTheWayThatAnsweredFirst(t *testing.T) {
	for name, test := range map[string]struct {
		firstAfter, secondAfter time.Duration
		firstReply, secondReply string
		secondWins              bool
	}{
		"the stated way":        {firstReply: serverHello("stated"), secondReply: serverHello("other"), secondAfter: 200 * time.Millisecond},
		"the other way":         {firstReply: "", secondReply: serverHello("other"), secondWins: true},
		"the faster of the two": {firstReply: serverHello("stated"), firstAfter: 200 * time.Millisecond, secondReply: serverHello("other"), secondWins: true},
	} {
		t.Run(name, func(t *testing.T) {
			first := answering(t, test.firstReply, test.firstAfter)
			second := answering(t, test.secondReply, test.secondAfter)

			winner, outcome := raceFirstAnswer(first, dialled(second), []byte("hello"), time.Second)
			want := raceFirst
			if test.secondWins {
				want = raceSecond
			}
			if outcome != want {
				t.Fatalf("the race ended %v, want %v", outcome, want)
			}
			replay := test.firstReply
			if test.secondWins {
				replay = test.secondReply
			}
			heard := make([]byte, 16)
			count, _ := winner.Read(heard)
			if string(heard[:count]) != replay {
				t.Errorf("the winner replayed %q, want %q", heard[:count], replay)
			}
		})
	}
}

// With neither way answering the stated connection goes on and the other is closed.
func TestARaceNobodyAnsweredKeepsTheStatedWay(t *testing.T) {
	first := answering(t, "", 0)
	second := answering(t, "", 0)

	winner, outcome := raceFirstAnswer(first, dialled(second), []byte("hello"), 50*time.Millisecond)

	if outcome != raceSilent {
		t.Errorf("the race ended %v", outcome)
	}
	if winner != first {
		t.Error("the stated connection was not handed back")
	}
	if _, err := second.Write([]byte("x")); err == nil {
		t.Error("the connection that lost was left open")
	}
}

// A SYN lost on the other way must not hold the stated way up for the whole dial.
func TestAStatedWayAnswersWhileTheOtherIsStillDialling(t *testing.T) {
	first := answering(t, serverHello("stated"), 0)
	late := answering(t, serverHello("other"), 0)
	release := make(chan struct{})
	// Connects after the race is decided, as a dial past its cancellation may.
	dialling := func(context.Context) (net.Conn, error) {
		<-release
		return late, nil
	}

	raced := make(chan bool, 1)
	go func() {
		_, outcome := raceFirstAnswer(first, dialling, []byte("hello"), 5*time.Second)
		raced <- outcome == raceFirst
	}()

	select {
	case won := <-raced:
		if !won {
			t.Error("the stated way did not win the race it answered first")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("the stated way waited for the other to connect")
	}
	close(release)
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if _, err := late.Write([]byte("x")); err != nil {
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Error("the way that connected after the race was left open")
}

// The handshake bound is lifted at the first byte of an answer and never again:
// a live flow that stalls later must not be cut by it.
func TestTheFirstAnswerIsHeardOnce(t *testing.T) {
	near, far := net.Pipe()
	defer far.Close()
	heard := newListener(near)
	calls := 0
	heard.onHeard = func() { calls++ }

	go func() {
		_, _ = far.Write([]byte("a"))
		_, _ = far.Write([]byte("b"))
	}()
	buffer := make([]byte, 1)
	for range 2 {
		if _, err := heard.Read(buffer); err != nil {
			t.Fatal(err)
		}
	}

	if calls != 1 {
		t.Errorf("the first answer was heard %d times", calls)
	}
}

// associated stands in for the datagram flow the stack hands over, written back
// to without an address.
type associated struct {
	*net.UDPConn
	id stack.TransportEndpointID
}

func (a associated) ID() stack.TransportEndpointID { return a.id }

func (a associated) WriteTo(payload []byte, _ net.Addr) (int, error) { return a.Write(payload) }

// A datagram association has no half-close, so it must not wait out the idle
// timeout once the application's side is gone.
func TestAnAssociationEndsWithTheApplicationSide(t *testing.T) {
	far, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("the far end would not listen: %v", err)
	}
	defer far.Close()
	application, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatalf("the application would not listen: %v", err)
	}
	defer application.Close()
	near, err := net.DialUDP("udp4", nil, application.LocalAddr().(*net.UDPAddr))
	if err != nil {
		t.Fatalf("the application side would not open: %v", err)
	}

	handler := NewHandler(
		refusingDecider{direction: router.DirectionDirect},
		NewDialer(&scriptedProtector{allow: true}), nil, nil, dpi.Strategy{}, nil)
	destination := far.LocalAddr().(*net.UDPAddr).AddrPort()
	if _, err = application.WriteTo([]byte("question"), near.LocalAddr()); err != nil {
		t.Fatalf("the application could not send: %v", err)
	}

	done := make(chan struct{})
	go func() {
		defer close(done)
		handler.serveUDP(associated{UDPConn: near, id: stack.TransportEndpointID{
			LocalAddress:  tcpip.AddrFrom4(destination.Addr().As4()),
			LocalPort:     destination.Port(),
			RemoteAddress: tcpip.AddrFrom4([4]byte{10, 8, 1, 2}),
			RemotePort:    51234,
		}})
	}()

	_ = far.SetReadDeadline(time.Now().Add(2 * time.Second))
	if _, _, err = far.ReadFrom(make([]byte, 64)); err != nil {
		t.Fatalf("the first datagram never left: %v", err)
	}
	_ = near.Close()

	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Error("the association outlived the application's side")
		_ = far.Close()
	}
}

// An alert a box sent first must not beat the handshake that came later.
func TestARaceIsNotWonByAnAnswerThatIsNoServerHello(t *testing.T) {
	first := answering(t, "\x15\x03\x03\x00\x02\x02\x28", 0)
	second := answering(t, serverHello("other"), 100*time.Millisecond)

	winner, outcome := raceFirstAnswer(first, dialled(second), []byte("hello"), time.Second)
	if outcome != raceSecond {
		t.Fatalf("the race ended %v", outcome)
	}
	heard := make([]byte, 16)
	if count, _ := winner.Read(heard); string(heard[:count]) != serverHello("other") {
		t.Errorf("the winner replayed %q", heard[:count])
	}
}

// An alert from the stated way is the server's to send, not silence to be noted.
func TestAStatedWayThatRefusedIsKeptWithWhatItSaid(t *testing.T) {
	const alert = "\x15\x03\x03\x00\x02\x02\x28"
	first := answering(t, alert, 0)
	second := answering(t, "", 0)

	winner, outcome := raceFirstAnswer(first, dialled(second), []byte("hello"), 50*time.Millisecond)
	if outcome != raceRefused {
		t.Fatalf("the race ended %v", outcome)
	}
	heard := make([]byte, 16)
	if count, _ := winner.Read(heard); string(heard[:count]) != alert {
		t.Errorf("the stated way replayed %q", heard[:count])
	}
	if _, err := second.Write([]byte("x")); err == nil {
		t.Error("the connection that lost was left open")
	}
}

// clientHello is one TLS record holding a whole ClientHello with
// [extensions].
func clientHello(extensions []byte) []byte {
	body := append([]byte{3, 3}, make([]byte, 32)...)
	body = append(body, 0, 0, 2, 0x13, 0x01, 1, 0)
	body = append(body, byte(len(extensions)>>8), byte(len(extensions)))
	body = append(body, extensions...)
	message := append([]byte{0x01, 0, byte(len(body) >> 8), byte(len(body))}, body...)
	return append([]byte{0x16, 3, 1, byte(len(message) >> 8), byte(len(message))}, message...)
}

// pieces hands out one piece a read, and then the end of the stream.
type pieces [][]byte

func (p *pieces) Read(buffer []byte) (int, error) {
	if len(*p) == 0 {
		return 0, io.EOF
	}
	count := copy(buffer, (*p)[0])
	if count < len((*p)[0]) {
		(*p)[0] = (*p)[0][count:]
	} else {
		*p = (*p)[1:]
	}
	return count, nil
}

func (*pieces) SetReadDeadline(time.Time) error { return nil }

// A hello in pieces is named and every byte read comes back. A stream that never
// finishes its record is given up on near the limit.
func TestTheNameIsReadAcrossPiecesAndNothingReadIsLost(t *testing.T) {
	name := []byte("example.com")
	entry := append([]byte{0, byte(len(name) + 3), 0, 0, byte(len(name))}, name...)
	extensions := append([]byte{0, 0, 0, byte(len(entry))}, entry...)
	extensions = append(extensions, 0, 21, 0x0b, 0xb8)
	extensions = append(extensions, make([]byte, 3000)...)
	whole := append(clientHello(extensions), "\x17\x03\x03\x00\x01x"...)
	stream := pieces{whole[:100], whole[100:2500], whole[2500:]}

	read, got := readName(&stream)
	if got != "example.com" || !bytes.Equal(read, whole) {
		t.Errorf("named %q from %d bytes, want %d bytes read whole", got, len(read), len(whole))
	}

	unending := []byte{0x16, 3, 1, 0xff, 0xff, 0x01, 0, 0xff, 0xfb}
	endless := pieces{unending}
	for range 64 {
		endless = append(endless, make([]byte, 1000))
	}
	read, got = readName(&endless)
	if got != "" || len(read) < sniffLimit || len(read) >= sniffLimit+2048 {
		t.Errorf("named %q after %d bytes, want nothing near the limit of %d", got, len(read), sniffLimit)
	}
}

// What follows a hello is cut off it, and anything that is not a whole hello is all hello.
func TestWhatFollowsAHelloIsCutOffIt(t *testing.T) {
	whole := clientHello(nil)
	data := []byte("\x17\x03\x03\x00\x01x")

	if hello, tail := splitHello(append(append([]byte(nil), whole...), data...)); !bytes.Equal(hello, whole) || !bytes.Equal(tail, data) {
		t.Errorf("cut into %d and %q", len(hello), tail)
	}
	for name, prefix := range map[string][]byte{
		"a hello alone":   whole,
		"half a hello":    whole[:len(whole)/2],
		"a plain request": []byte(plainRequest),
	} {
		if hello, tail := splitHello(prefix); !bytes.Equal(hello, prefix) || len(tail) != 0 {
			t.Errorf("%s: cut into %d and %q", name, len(hello), tail)
		}
	}
}

// doubting is a classifier with every name in doubt, which counts how often it
// was asked for the other way.
type doubting struct {
	noting
	asked atomic.Int32
}

func (d *doubting) Alternative(string, netip.AddrPort) (classify.Attempt, bool) {
	d.asked.Add(1)
	return classify.Attempt{Direction: router.DirectionDirectDPI}, true
}

// Early data may be acted on before the handshake ends, and two ways would act on it twice.
func TestAHelloOfferingEarlyDataIsNotRaced(t *testing.T) {
	destination := netip.MustParseAddrPort("127.0.0.1:9")
	for name, test := range map[string]struct {
		extensions []byte
		raced      bool
	}{
		"early data offered": {[]byte{0x00, 0x2a, 0x00, 0x00}, false},
		"nothing offered":    {nil, true},
	} {
		decider := &doubting{}
		handler := NewHandler(decider, NewDialer(&scriptedProtector{allow: false}), nil, nil, dpi.Strategy{}, nil)
		handler.silence = 200 * time.Millisecond

		_, outcome, _, _ := handler.raceIfDoubted(
			answering(t, serverHello("stated"), 0), true, destination, "blocked.example", clientHello(test.extensions),
		)
		if raced := outcome != raceSkipped; raced != test.raced || (decider.asked.Load() > 0) != test.raced {
			t.Errorf("%s: raced %v (%v), asked %d times", name, raced, outcome, decider.asked.Load())
		}
	}
}

// A flow bound for the tunnel in a session without one is refused, not sent past it.
func TestAFlowForTheTunnelIsNotOpenedPastIt(t *testing.T) {
	open, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("the open network would not listen: %v", err)
	}
	defer open.Close()
	handler := NewHandler(&noting{}, NewDialer(&scriptedProtector{allow: true}), nil, nil, dpi.Strategy{}, nil)

	connection, tunnelled, err := handler.dialTCP(
		context.Background(), router.DirectionTunnel, open.Addr().(*net.TCPAddr).AddrPort(), dpi.Strategy{},
	)
	if !errors.Is(err, errNoTunnel) {
		_ = connection.Close()
		t.Fatal("a flow for the tunnel was opened without one")
	}
	if !tunnelled {
		t.Error("the refusal was counted as one past the tunnel")
	}
}

// claiming answers DNS with one way and hands the socket another, decided
// from the Initial.
type claiming struct {
	refusingDecider
	claim classify.Claim
}

func (c claiming) Claimed(router.Flow) (classify.Claim, bool) { return c.claim, true }

// The socket of a QUIC flow takes the decision its Initial made.
func TestAnAssociationGoesTheWayItsInitialDecided(t *testing.T) {
	application, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatalf("the application would not listen: %v", err)
	}
	defer application.Close()
	near, err := net.DialUDP("udp4", nil, application.LocalAddr().(*net.UDPAddr))
	if err != nil {
		t.Fatalf("the application side would not open: %v", err)
	}
	defer near.Close()
	if _, err = application.WriteTo([]byte("initial"), near.LocalAddr()); err != nil {
		t.Fatalf("the application could not send: %v", err)
	}

	handler := NewHandler(
		claiming{
			refusingDecider: refusingDecider{direction: router.DirectionDirect},
			claim:           classify.Claim{Name: "example.com", Direction: router.DirectionBlock},
		},
		NewDialer(&scriptedProtector{allow: true}), nil, nil, dpi.Strategy{}, nil)
	handler.serveUDP(associated{UDPConn: near, id: stack.TransportEndpointID{
		LocalAddress:  tcpip.AddrFrom4([4]byte{198, 51, 100, 7}),
		LocalPort:     443,
		RemoteAddress: tcpip.AddrFrom4([4]byte{10, 8, 1, 2}),
		RemotePort:    51234,
	}})

	if handler.Blocked() != 1 {
		t.Errorf("blocked = %d: the association went the way DNS said", handler.Blocked())
	}
}

// A bypassed flow is counted once on the stage of its path, by how the far end took it.
func TestTheOutcomeOfABypassedFlowIsCountedOnItsStage(t *testing.T) {
	for name, test := range map[string]struct {
		drive func(far net.Conn, watched net.Conn, settled func(int64, int64, int64))
		want  dpi.StageReport
	}{
		"silent": {
			drive: func(far net.Conn, watched net.Conn, settled func(int64, int64, int64)) {
				go func() { _, _ = io.Copy(io.Discard, far) }()
				_, _ = watched.Write([]byte("hello"))
				time.Sleep(80 * time.Millisecond)
				settled(0, 5, 0)
			},
			want: dpi.StageReport{Silent: 1},
		},
		"reset": {
			drive: func(_ net.Conn, _ net.Conn, settled func(int64, int64, int64)) {
				settled(0, 512, 0)
			},
			want: dpi.StageReport{Reset: 1},
		},
		"answered": {
			drive: func(far net.Conn, watched net.Conn, settled func(int64, int64, int64)) {
				go func() { _, _ = far.Write([]byte("o")) }()
				_, _ = watched.Read(make([]byte, 1))
				settled(1, 512, 0)
			},
			want: dpi.StageReport{Answered: 1},
		},
		"frozen": {
			drive: func(far net.Conn, watched net.Conn, settled func(int64, int64, int64)) {
				go func() { _, _ = far.Write([]byte("some bytes then nothing more")) }()
				_, _ = watched.Read(make([]byte, 64))
				time.Sleep(80 * time.Millisecond)
				settled(28, 512, 0)
			},
			want: dpi.StageReport{Frozen: 1},
		},
	} {
		t.Run(name, func(t *testing.T) {
			handler := NewHandler(&noting{}, nil, nil, nil, dpi.Strategy{}, nil)
			handler.silence = 20 * time.Millisecond
			handler.freezeStall = 20 * time.Millisecond

			far, remote := net.Pipe()
			defer far.Close()
			stage := handler.stages.For("4t", "a1b2c3d4e5f6")
			watched, settled := handler.watchForSilence(remote, nil, nil, "blocked.example", watchedAddress, 0, true, stage)
			defer watched.Close()
			test.drive(far, watched, settled)

			report := handler.Stages()
			if len(report) != 1 {
				t.Fatalf("reported %d stages, want one", len(report))
			}
			got := report[0]
			if got.Answered != test.want.Answered || got.Silent != test.want.Silent ||
				got.Reset != test.want.Reset || got.Frozen != test.want.Frozen || got.Injected != 0 {
				t.Errorf("the stage reads %+v, want %+v", got, test.want)
			}
		})
	}
}

// The decision is counted before the dial, so an unopened bypass still shows on its stage.
func TestABypassedFlowThatNeverOpenedIsCountedOnItsStage(t *testing.T) {
	handler := NewHandler(
		refusingDecider{direction: router.DirectionDirectDPI},
		NewDialer(&scriptedProtector{allow: false}),
		nil, nil, dpi.Strategy{}, nil,
	)

	application, terminating := net.Pipe()
	defer application.Close()
	done := make(chan struct{})
	go func() {
		defer close(done)
		handler.serveTCP(terminated{Conn: terminating, id: stack.TransportEndpointID{
			LocalAddress:  tcpip.AddrFrom4([4]byte{127, 0, 0, 1}),
			LocalPort:     9,
			RemoteAddress: tcpip.AddrFrom4([4]byte{10, 8, 1, 2}),
			RemotePort:    51234,
		}})
	}()
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("a flow whose connection failed was not closed")
	}

	report := handler.Stages()
	if len(report) != 1 {
		t.Fatalf("reported %d stages, want one", len(report))
	}
	if got := report[0]; got.Path != "4t" || got.Mark != classify.MarkPolicy || got.Decided != 1 || got.Unopened != 1 {
		t.Errorf("the stage reads %+v, want one flow of 4t under the policy decided and unopened", got)
	}
}

// A datagram flow has no handshake to watch, only whether anything came back.
func TestABypassedAssociationIsCountedByWhetherItWasAnswered(t *testing.T) {
	for name, answers := range map[string]bool{"answered": true, "silent": false} {
		t.Run(name, func(t *testing.T) {
			far, err := net.ListenPacket("udp4", "127.0.0.1:0")
			if err != nil {
				t.Fatalf("the far end would not listen: %v", err)
			}
			defer far.Close()
			application, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
			if err != nil {
				t.Fatalf("the application would not listen: %v", err)
			}
			defer application.Close()
			near, err := net.DialUDP("udp4", nil, application.LocalAddr().(*net.UDPAddr))
			if err != nil {
				t.Fatalf("the application side would not open: %v", err)
			}
			if _, err = application.WriteTo([]byte("initial"), near.LocalAddr()); err != nil {
				t.Fatalf("the application could not send: %v", err)
			}

			handler := NewHandler(
				claiming{
					refusingDecider: refusingDecider{direction: router.DirectionDirect},
					claim:           classify.Claim{Name: "example.com", Direction: router.DirectionDirectDPI, Mark: "a1b2c3d4e5f6"},
				},
				NewDialer(&scriptedProtector{allow: true}), nil, nil, dpi.Strategy{}, nil)
			destination := far.LocalAddr().(*net.UDPAddr).AddrPort()
			done := make(chan struct{})
			go func() {
				defer close(done)
				handler.serveUDP(associated{UDPConn: near, id: stack.TransportEndpointID{
					LocalAddress:  tcpip.AddrFrom4(destination.Addr().As4()),
					LocalPort:     destination.Port(),
					RemoteAddress: tcpip.AddrFrom4([4]byte{10, 8, 1, 2}),
					RemotePort:    51234,
				}})
			}()

			_ = far.SetReadDeadline(time.Now().Add(2 * time.Second))
			_, from, err := far.ReadFrom(make([]byte, 64))
			if err != nil {
				t.Fatalf("the first datagram never left: %v", err)
			}
			if answers {
				if _, err = far.WriteTo([]byte("answer"), from); err != nil {
					t.Fatalf("the far end could not answer: %v", err)
				}
				_ = application.SetReadDeadline(time.Now().Add(2 * time.Second))
				if _, _, err = application.ReadFrom(make([]byte, 64)); err != nil {
					t.Fatalf("the answer never reached the application: %v", err)
				}
			}
			_ = near.Close()
			select {
			case <-done:
			case <-time.After(2 * time.Second):
				t.Fatal("the association outlived the application's side")
			}

			report := handler.Stages()
			if len(report) != 1 {
				t.Fatalf("reported %d stages, want one", len(report))
			}
			got := report[0]
			if got.Path != "4u" || got.Mark != "a1b2c3d4e5f6" || got.Decided != 1 {
				t.Errorf("the stage reads %+v, want one flow of 4u under its claim's mark", got)
			}
			if answers && (got.Answered != 1 || got.Silent != 0) || !answers && (got.Answered != 0 || got.Silent != 1) {
				t.Errorf("the stage reads %+v for an association that was %s", got, name)
			}
		})
	}
}

func TestAHalfCloseReachesTheSocketUnderEveryWrapper(t *testing.T) {
	server, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer server.Close()
	go func() {
		connection, err := server.Accept()
		if err != nil {
			return
		}
		defer connection.Close()
		request, _ := io.ReadAll(connection)
		_, _ = connection.Write(append([]byte("answer to "), request...))
	}()
	socket, err := net.Dial("tcp", server.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer socket.Close()
	_ = socket.SetDeadline(time.Now().Add(5 * time.Second))
	wrapped := &replayed{
		halfClosing: halfClosing{newListener(&ending{halfClosing: halfClosing{socket}})},
		pending:     []byte("the "),
	}

	if _, err := wrapped.Write([]byte("a request")); err != nil {
		t.Fatal(err)
	}
	if !relay.CloseWrite(wrapped) {
		t.Fatal("the wrappers hide the half-close")
	}

	if got, err := io.ReadAll(wrapped); err != nil || string(got) != "the answer to a request" {
		t.Errorf("read %q, %v after the half-close", got, err)
	}
}

func TestAHalfCloseOfAConnectionWithoutOneLeavesItOpen(t *testing.T) {
	near, far := net.Pipe()
	defer near.Close()
	defer far.Close()
	wrapped := &ending{halfClosing: halfClosing{near}}

	if !relay.CloseWrite(wrapped) || !relay.CloseRead(wrapped) {
		t.Fatal("the wrapper hides the half-close")
	}

	go func() { _, _ = far.Write([]byte("still here")) }()
	buffer := make([]byte, 32)
	if count, err := wrapped.Read(buffer); err != nil || string(buffer[:count]) != "still here" {
		t.Errorf("read %q, %v", buffer[:count], err)
	}
}

type crowding struct {
	noting
	moved netip.AddrPort
}

func (c *crowding) Undecided(target netip.AddrPort, protocol uint8) router.Direction {
	if target == c.moved && protocol == router.ProtocolTCP {
		return router.DirectionTunnel
	}
	return router.DirectionDirect
}

func TestAFlowThereWasNoRoomToReadGoesTheWayOfItsAddress(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		handler := NewHandler(&crowding{moved: watchedAddress}, nil, nil, nil, dpi.Strategy{}, nil)
		for range sniffConcurrency {
			handler.sniffing <- struct{}{}
		}

		direction, _, _, _ := handler.directionOfStream(nil, watchedAddress)

		if direction != router.DirectionTunnel {
			t.Errorf("an unread flow goes %s, want the way of its address", direction)
		}
	})
}

// The name of a stream is read here, after the demultiplexer let the flow past the tunnel by its address.
func TestAConfinedStreamIsNeitherTunnelledNorBridged(t *testing.T) {
	for _, direction := range []router.Direction{router.DirectionTunnel, router.DirectionDirect} {
		tunnel, relay := &dialingTunnel{}, &servingTelegram{}
		handler := NewHandler(
			refusingDecider{direction: direction},
			NewDialer(&scriptedProtector{allow: false}),
			tunnel, nil, dpi.Strategy{}, nil,
		)
		handler.telegram = relay
		var asked netip.AddrPort
		handler.confined = func(source, _ netip.AddrPort) bool {
			asked = source
			return true
		}

		application, terminating := net.Pipe()
		handler.serveTCP(terminated{Conn: terminating, id: stack.TransportEndpointID{
			LocalAddress:  tcpip.AddrFrom4([4]byte{192, 168, 1, 1}),
			LocalPort:     443,
			RemoteAddress: tcpip.AddrFrom4([4]byte{10, 8, 1, 2}),
			RemotePort:    51234,
		}})
		_ = application.Close()

		if tunnel.dialled.Load() != 0 || relay.served.Load() != 0 {
			t.Errorf("a confined stream bound %v was tunnelled or bridged", direction)
		}
		if asked != netip.MustParseAddrPort("10.8.1.2:51234") {
			t.Errorf("the flow was looked up from %v", asked)
		}
	}
}
