package proxyport

import (
	"context"
	"io"
	"net"
	"net/http"
	"net/netip"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"verqis.local/netkit/proxyport/porttest"
	"verqis.local/netkit/socks5"
)

// recordingDial sends every flow to one address and remembers what it was
// asked for, which is how a test reads the decision without a second network.
type recordingDial struct {
	to    netip.AddrPort
	fails error

	mutex sync.Mutex
	asked []socks5.Target
}

func (r *recordingDial) dial(ctx context.Context, where socks5.Target) (net.Conn, error) {
	r.mutex.Lock()
	r.asked = append(r.asked, where)
	r.mutex.Unlock()
	if r.fails != nil {
		return nil, r.fails
	}
	return (&net.Dialer{}).DialContext(ctx, "tcp", r.to.String())
}

func (r *recordingDial) targets() []socks5.Target {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	return append([]socks5.Target(nil), r.asked...)
}

func portOn(t *testing.T, dial func(context.Context, socks5.Target) (net.Conn, error)) *Port {
	t.Helper()
	port := &Port{
		Listen:   netip.MustParseAddrPort("127.0.0.1:0"),
		User:     "user",
		Password: "secret",
		Dial:     dial,
	}
	if err := port.Start(); err != nil {
		t.Fatalf("the port would not open: %v", err)
	}
	t.Cleanup(port.Close)
	return port
}

// loopbackPair returns one end of a loopback TCP connection. Its peer is handed
// to [keep] so the test decides what the far side does.
func loopbackPair(t *testing.T, keep func(peer net.Conn)) net.Conn {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("could not open a loopback listener: %v", err)
	}
	defer listener.Close()
	dialed, err := net.Dial("tcp", listener.Addr().String())
	if err != nil {
		t.Fatalf("could not dial the loopback listener: %v", err)
	}
	accepted, err := listener.Accept()
	if err != nil {
		t.Fatalf("could not accept the loopback connection: %v", err)
	}
	t.Cleanup(func() { _ = dialed.Close() })
	keep(accepted)
	return dialed
}

// A reset on one side must take the other down, not half-close it: the silent
// far side would otherwise hold a goroutine and a socket on a read that never
// returns.
func TestRelayTakesBothSidesDownWhenOneResets(t *testing.T) {
	var farPeer net.Conn
	far := loopbackPair(t, func(peer net.Conn) { farPeer = peer })
	t.Cleanup(func() { _ = farPeer.Close() })

	var callerPeer net.Conn
	caller := loopbackPair(t, func(peer net.Conn) { callerPeer = peer })

	port := &Port{}
	done := make(chan struct{})
	go func() {
		port.relay(caller, far)
		close(done)
	}()

	// A linger of zero makes the close an RST, which the relay reads as an error.
	_ = callerPeer.(*net.TCPConn).SetLinger(0)
	_ = callerPeer.Close()

	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("the relay hung with one side reset and the other silent")
	}
}

// The name is handed to the dial whole, which is the difference between
// `socks5h` and `socks5`: only the first lets a rule about a name act.
func TestANamedFlowReachesTheDialAsANameAndIsCounted(t *testing.T) {
	dial := &recordingDial{to: porttest.EchoServer(t)}
	port := portOn(t, dial.dial)

	connection, code := porttest.Speak(t, port.Address(), "user", "secret", socks5.Target{Name: "example.com", Port: 443})
	if code != socks5.ReplySucceeded {
		t.Fatalf("the flow was answered %d, want success", code)
	}
	asked := dial.targets()
	if len(asked) != 1 || asked[0].Name != "example.com" || asked[0].Port != 443 {
		t.Fatalf("the dial was asked for %v, want example.com:443", asked)
	}

	if _, err := connection.Write([]byte("hello")); err != nil {
		t.Fatalf("nothing was sent: %v", err)
	}
	if _, err := io.ReadFull(connection, make([]byte, 5)); err != nil {
		t.Fatalf("nothing came back: %v", err)
	}
	if volume := port.Volume(); volume.Sent != 5 || volume.Received != 5 {
		t.Errorf("volume = %d out, %d in, want five each way", volume.Sent, volume.Received)
	}
}

// Without this the session is an open proxy for every application on the
// device — including the one somebody installed a VPN because of.
func TestTheWrongPasswordGetsNowhere(t *testing.T) {
	dial := &recordingDial{to: porttest.EchoServer(t)}
	port := portOn(t, dial.dial)

	if _, code := porttest.Speak(t, port.Address(), "user", "guess", socks5.Target{Name: "example.com", Port: 80}); code != socks5.ReplyNotAllowed {
		t.Errorf("a wrong password was answered %d, want a refusal", code)
	}
	if len(dial.targets()) != 0 {
		t.Error("a refused caller still reached the dial")
	}
}

func TestAListenerWithoutAPasswordDoesNotOpen(t *testing.T) {
	port := &Port{Listen: netip.MustParseAddrPort("127.0.0.1:0"), User: "user"}

	if err := port.Start(); err != ErrNoPassword {
		t.Errorf("the port opened with no password: %v", err)
	}
}

func TestEachFailureOfTheDialIsWordedAsSuch(t *testing.T) {
	for _, c := range []struct {
		fails error
		want  byte
	}{
		{ErrRefused, socks5.ReplyNotAllowed},
		{ErrNoWay, socks5.ReplyGeneralFailure},
		{io.ErrUnexpectedEOF, socks5.ReplyHostUnreachable},
	} {
		dial := &recordingDial{fails: c.fails}
		port := portOn(t, dial.dial)
		if _, code := porttest.Speak(t, port.Address(), "user", "secret", socks5.Target{Name: "example.com", Port: 443}); code != c.want {
			t.Errorf("%v was answered %d, want %d", c.fails, code, c.want)
		}
	}
}

// A caller that offers no password at all is turned away at the greeting: the
// method is not on offer, so there is nothing to fall back to.
func TestACallerOfferingNoPasswordIsTurnedAway(t *testing.T) {
	port := portOn(t, (&recordingDial{}).dial)

	connection := porttest.Dial(t, port.Address())
	if _, err := connection.Write([]byte{socks5.Version5, 1, 0x00}); err != nil {
		t.Fatalf("the greeting was not sent: %v", err)
	}
	answer := make([]byte, 2)
	if _, err := io.ReadFull(connection, answer); err != nil {
		t.Fatalf("no answer to the greeting: %v", err)
	}
	if answer[1] != socks5.MethodNotAcceptable {
		t.Errorf("the greeting was answered %d, want «no acceptable method»", answer[1])
	}
}

func TestAnAssociationNobodyCarriesIsAnUnknownCommand(t *testing.T) {
	port := portOn(t, (&recordingDial{}).dial)

	_, code, _ := porttest.Associate(t, port.Address(), "user", "secret", socks5.Target{Address: netip.IPv4Unspecified()})
	if code != socks5.ReplyCommandUnknown {
		t.Errorf("the association was answered %d, want an unknown command", code)
	}
}

func TestClosingThePortEndsAFlowThatIsStillOpen(t *testing.T) {
	silent, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("could not open the far side: %v", err)
	}
	defer silent.Close()
	go func() {
		for {
			connection, err := silent.Accept()
			if err != nil {
				return
			}
			defer connection.Close()
		}
	}()
	far := silent.Addr().(*net.TCPAddr).AddrPort()
	port := portOn(t, (&recordingDial{to: far}).dial)
	if _, code := porttest.Speak(t, port.Address(), "user", "secret", socks5.Target{Address: far.Addr(), Port: far.Port()}); code != socks5.ReplySucceeded {
		t.Fatalf("the flow was refused with %d", code)
	}

	porttest.ClosesPromptly(t, port.Close)
}

// hangingDial answers nothing until the flow's context ends, as a blackholed
// destination would.
type hangingDial struct{ asked chan struct{} }

func (h *hangingDial) dial(ctx context.Context, _ socks5.Target) (net.Conn, error) {
	h.asked <- struct{}{}
	<-ctx.Done()
	return nil, ctx.Err()
}

func TestClosingThePortEndsADialInFlight(t *testing.T) {
	dial := &hangingDial{asked: make(chan struct{}, 1)}
	port := portOn(t, dial.dial)
	connection, code := porttest.Knock(t, port.Address(), "user", "secret")
	if code != socks5.ReplySucceeded {
		t.Fatalf("the credentials were refused: %d", code)
	}
	if _, err := connection.Write(porttest.Request(socks5.CommandConnect, socks5.Target{Name: "example.com", Port: 80})); err != nil {
		t.Fatalf("the request was not sent: %v", err)
	}
	<-dial.asked

	porttest.ClosesPromptly(t, port.Close)
}

// A scan that opens connections and never speaks holds handshakes, not flows:
// past the bound it is closed at the door, and a caller after it gets in once a
// handshake times out or ends.
func TestHandshakesPastTheBoundAreClosedUnanswered(t *testing.T) {
	dial := &recordingDial{to: porttest.EchoServer(t)}
	port := &Port{
		Listen:     netip.MustParseAddrPort("127.0.0.1:0"),
		User:       "user",
		Password:   "secret",
		Dial:       dial.dial,
		Handshakes: 2,
	}
	if err := port.Start(); err != nil {
		t.Fatalf("the port would not open: %v", err)
	}
	t.Cleanup(port.Close)

	silent := []net.Conn{porttest.Dial(t, port.Address()), porttest.Dial(t, port.Address())}
	waitFor(t, func() bool { return port.handshakes.used.Load() == 2 })

	turnedAway := porttest.Dial(t, port.Address())
	if _, err := turnedAway.Read(make([]byte, 1)); err == nil {
		t.Error("a handshake past the bound was answered")
	}

	_ = silent[0].Close()
	waitFor(t, func() bool { return port.handshakes.used.Load() == 1 })
	if _, code := porttest.Speak(t, port.Address(), "user", "secret", socks5.Target{Name: "example.com", Port: 80}); code != socks5.ReplySucceeded {
		t.Errorf("a caller after the scan was answered %d, want success", code)
	}
}

func TestAFlowPastTheBoundIsAnsweredWithAFailure(t *testing.T) {
	dial := &recordingDial{to: porttest.EchoServer(t)}
	port := &Port{
		Listen:   netip.MustParseAddrPort("127.0.0.1:0"),
		User:     "user",
		Password: "secret",
		Dial:     dial.dial,
		Flows:    1,
	}
	if err := port.Start(); err != nil {
		t.Fatalf("the port would not open: %v", err)
	}
	t.Cleanup(port.Close)

	first, code := porttest.Speak(t, port.Address(), "user", "secret", socks5.Target{Name: "one.example", Port: 80})
	if code != socks5.ReplySucceeded {
		t.Fatalf("the first flow was answered %d", code)
	}
	if _, code = porttest.Speak(t, port.Address(), "user", "secret", socks5.Target{Name: "two.example", Port: 80}); code != socks5.ReplyGeneralFailure {
		t.Errorf("a flow past the bound was answered %d, want a failure", code)
	}
	if len(dial.targets()) != 1 {
		t.Errorf("a flow past the bound was dialled: %v", dial.targets())
	}

	_ = first.Close()
	waitFor(t, func() bool { return port.flows.used.Load() == 0 })
	if _, code = porttest.Speak(t, port.Address(), "user", "secret", socks5.Target{Name: "three.example", Port: 80}); code != socks5.ReplySucceeded {
		t.Errorf("a flow after the first ended was answered %d, want success", code)
	}
}

func TestFlowsPastTheBoundAreNotedOnceWithoutAnAddress(t *testing.T) {
	dial := &recordingDial{to: porttest.EchoServer(t)}
	noted := make(chan string, 8)
	port := &Port{
		Listen:   netip.MustParseAddrPort("127.0.0.1:0"),
		User:     "user",
		Password: "secret",
		Dial:     dial.dial,
		Log:      func(message string) { noted <- message },
		Flows:    1,
	}
	if err := port.Start(); err != nil {
		t.Fatalf("the port would not open: %v", err)
	}
	t.Cleanup(port.Close)

	porttest.Speak(t, port.Address(), "user", "secret", socks5.Target{Name: "one.example", Port: 80})
	porttest.Speak(t, port.Address(), "user", "secret", socks5.Target{Name: "two.example", Port: 80})
	response, _, _ := porttest.HTTP(t, port.Address(), "CONNECT three.example:443 HTTP/1.1\r\nProxy-Authorization: "+
		porttest.Basic("user", "secret")+"\r\n\r\n")

	if response.StatusCode != http.StatusServiceUnavailable {
		t.Errorf("a flow past the bound was answered %d over HTTP", response.StatusCode)
	}
	if len(noted) != 1 {
		t.Fatalf("%d lines about two flows past the bound, want one", len(noted))
	}
	if line := <-noted; line != "the proxy port refused flows: too many are open at once" {
		t.Errorf("the line reads %q", line)
	}
}

// Every way out of a connection gives back what it held: a wrong password, a
// refusal, a malformed request, an HTTP challenge and a finished flow.
func TestTheBudgetsComeBackOnEveryWayOut(t *testing.T) {
	refusing := &recordingDial{fails: ErrRefused}
	port := portOn(t, refusing.dial)

	porttest.Speak(t, port.Address(), "user", "guess", socks5.Target{Name: "a.example", Port: 80})
	porttest.Speak(t, port.Address(), "user", "secret", socks5.Target{Name: "b.example", Port: 80})
	porttest.HTTP(t, port.Address(), "CONNECT c.example:443 HTTP/1.1\r\n\r\n")
	porttest.HTTP(t, port.Address(), "CONNECT d.example:443 HTTP/1.1\r\nProxy-Authorization: "+porttest.Basic("user", "secret")+"\r\n\r\n")
	malformed := porttest.Dial(t, port.Address())
	_, _ = malformed.Write([]byte{socks5.Version5, 0})
	_, _ = malformed.Read(make([]byte, 1))

	waitFor(t, func() bool {
		return port.handshakes.used.Load() == 0 && port.flows.used.Load() == 0
	})
}

func waitFor(t *testing.T, condition func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for !condition() {
		if time.Now().After(deadline) {
			t.Fatal("the port never got there")
		}
		time.Sleep(5 * time.Millisecond)
	}
}

func TestClientsCountsAddressesWithAFlowOpenAndLetsThemGo(t *testing.T) {
	far := porttest.EchoServer(t)
	port := portOn(t, (&recordingDial{to: far}).dial)
	where := socks5.Target{Address: far.Addr(), Port: far.Port()}

	first, code := porttest.Speak(t, port.Address(), "user", "secret", where)
	if code != socks5.ReplySucceeded {
		t.Fatalf("the flow was refused with %d", code)
	}
	second, code := porttest.Speak(t, port.Address(), "user", "secret", where)
	if code != socks5.ReplySucceeded {
		t.Fatalf("the flow was refused with %d", code)
	}
	porttest.Speak(t, port.Address(), "user", "guess", where)
	waitFor(t, func() bool { return port.Clients() == 1 })

	_ = first.Close()
	_ = second.Close()
	waitFor(t, func() bool { return port.Clients() == 0 })
}

// faltering fails its first Accepts the way a process out of descriptors does,
// then takes callers as usual.
type faltering struct {
	net.Listener
	failures atomic.Int32
}

func (f *faltering) Accept() (net.Conn, error) {
	if f.failures.Add(-1) >= 0 {
		return nil, syscall.EMFILE
	}
	return f.Listener.Accept()
}

func TestTheDoorStaysOpenAfterAcceptFails(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("could not open a loopback listener: %v", err)
	}
	door := &faltering{Listener: listener}
	door.failures.Store(3)
	port := &Port{User: "user", Password: "secret", Dial: (&recordingDial{to: porttest.EchoServer(t)}).dial}
	port.startOn(door)
	t.Cleanup(port.Close)

	if _, code := porttest.Speak(t, port.Address(), "user", "secret", socks5.Target{Name: "example.com", Port: 80}); code != socks5.ReplySucceeded {
		t.Errorf("a caller after the failures was answered %d, want success", code)
	}
}

func TestClosingThePortEndsTheWaitAfterAFailedAccept(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("could not open a loopback listener: %v", err)
	}
	door := &faltering{Listener: listener}
	door.failures.Store(1 << 30)
	port := &Port{User: "user", Password: "secret"}
	port.startOn(door)
	waitFor(t, func() bool { return door.failures.Load() < 1<<30-8 })

	porttest.ClosesPromptly(t, port.Close)
}
