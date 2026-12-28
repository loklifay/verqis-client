package dpi

import (
	"bytes"
	"encoding/hex"
	"errors"
	"net"
	"slices"
	"testing"
	"testing/synctest"
	"time"
)

func TestTheThreeShapesAreToldApart(t *testing.T) {
	for name, payload := range map[string][]byte{
		"a handshake":   hello("www.example.com"),
		"a request":     []byte(request),
		"an initial":    quicInitial(),
		"anything else": []byte("SSH-2.0-OpenSSH_9.6\r\n"),
	} {
		want := map[string]Payload{
			"a handshake":   PayloadTLS,
			"a request":     PayloadHTTP,
			"an initial":    PayloadQUIC,
			"anything else": PayloadUnknown,
		}[name]
		if got := Detect(payload); got != want {
			t.Errorf("%s was read as %d, wanted %d", name, got, want)
		}
	}
}

// quicInitial is the head of one: a long header with the fixed bit set, the
// type bits of an initial and a version. What follows is not decrypted by
// anything here, so it is only length.
func quicInitial() []byte {
	datagram := append([]byte{0xc3, 0x00, 0x00, 0x00, 0x01}, make([]byte, 1195)...)
	return datagram
}

// A connection nobody asked anything of is handed back as it is, so that a
// session with no bypass carries no wrapper and no first-write branch.
func TestAConnectionIsNotWrappedForAnEmptyStrategy(t *testing.T) {
	inner, _ := net.Pipe()
	defer inner.Close()

	if wrapped := NewConn(inner, Strategy{}, "example.com", nil, nil); wrapped != inner {
		t.Error("an empty strategy wrapped the connection anyway")
	}
}

// A socket whose descriptor cannot be reached keeps the half of the strategy
// that does not need it, and says so once rather than failing every write.
func TestASocketWithoutControlKeepsCuttingAndSaysWhatItLost(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		inner, far := net.Pipe()
		defer inner.Close()
		defer far.Close()

		said := ""
		counts := &Counts{}
		wrapped := NewConn(
			inner,
			Strategy{TLS: Stream{Split: markers(t, "midsld"), Disorder: true}},
			"www.example.com",
			func(message string) { said = message },
			counts,
		)
		if said == "" {
			t.Error("nothing was said about a strategy that could not be carried out whole")
		}

		payload := hello("www.example.com")
		received := make(chan []byte, 4)
		go func() {
			for {
				buffer := make([]byte, 512)
				count, err := far.Read(buffer)
				if count > 0 {
					received <- buffer[:count]
				}
				if err != nil {
					return
				}
			}
		}()

		count, err := wrapped.Write(payload)
		if err != nil {
			t.Fatal(err)
		}
		if count != len(payload) {
			t.Errorf("wrote %d bytes of %d", count, len(payload))
		}
		// Two segments: the cut survived, the hop limit did not.
		for pieces := 0; pieces < 2; pieces++ {
			select {
			case <-received:
			case <-time.After(time.Second):
				t.Fatalf("only %d of two segments arrived", pieces)
			}
		}
		if tally := counts.Read(); tally.Treated != 1 || tally.Short != 1 || tally.LastShort != ShortSocket {
			t.Errorf("counted %+v, want one handshake short of the socket", tally)
		}
	})
}

// A handshake larger than one read reaches the wrapper in pieces and is held
// until whole, which the reframing into two records shows.
func TestAFragmentedHandshakeIsHeldUntilItIsWhole(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		inner, far := net.Pipe()
		defer inner.Close()
		defer far.Close()

		payload := hello("www.example.com")
		wrapped := NewConn(
			inner,
			Strategy{TLS: Stream{Records: markers(t, "midsld")}},
			"www.example.com",
			nil,
			nil,
		)

		received := make(chan []byte, 8)
		go readInto(far, received)

		head := payload[:recordHeader+4]
		count, err := wrapped.Write(head)
		if err != nil {
			t.Fatal(err)
		}
		if count != len(head) {
			t.Fatalf("a held fragment was acknowledged as %d of %d bytes", count, len(head))
		}
		select {
		case stray := <-received:
			t.Fatalf("a fragment of %d bytes went out before the handshake was whole", len(stray))
		case <-time.After(50 * time.Millisecond):
		}

		if _, err := wrapped.Write(payload[recordHeader+4:]); err != nil {
			t.Fatal(err)
		}
		if written := collect(received, 200*time.Millisecond); len(written) != len(payload)+recordHeader {
			t.Fatalf("the whole handshake came out %d bytes, not the %d of a reframed one", len(written), len(payload)+recordHeader)
		}
	})
}

func TestAHandshakeInTwoRecordsIsHeldUntilTheSecondArrives(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		inner, far := net.Pipe()
		defer inner.Close()
		defer far.Close()

		payload := inRecords(hello("www.example.com"), 6)
		wrapped := NewConn(
			inner,
			Strategy{TLS: Stream{Records: markers(t, "midsld")}},
			"www.example.com",
			nil,
			nil,
		)

		received := make(chan []byte, 8)
		go readInto(far, received)

		first := recordHeader + 6
		if _, err := wrapped.Write(payload[:first]); err != nil {
			t.Fatal(err)
		}
		select {
		case stray := <-received:
			t.Fatalf("the first record of %d bytes went out before the hello was whole", len(stray))
		case <-time.After(50 * time.Millisecond):
		}

		if _, err := wrapped.Write(payload[first:]); err != nil {
			t.Fatal(err)
		}
		if written := collect(received, 200*time.Millisecond); len(written) != len(payload)+recordHeader {
			t.Fatalf("the handshake came out %d bytes, not the %d of one cut where the name lies",
				len(written), len(payload)+recordHeader)
		}
	})
}

// A caller that half-closes after a fragment that never grew whole must not
// strand it: the held bytes go out before the write side is closed.
func TestAHeldFragmentIsFlushedOnHalfClose(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		inner, far := net.Pipe()
		defer inner.Close()
		defer far.Close()

		head := hello("www.example.com")[:recordHeader+4]
		wrapped := NewConn(
			inner,
			Strategy{TLS: Stream{Records: markers(t, "midsld")}},
			"www.example.com",
			nil,
			nil,
		)

		received := make(chan []byte, 8)
		go readInto(far, received)

		if _, err := wrapped.Write(head); err != nil {
			t.Fatal(err)
		}
		halfCloser, ok := wrapped.(interface{ CloseWrite() error })
		if !ok {
			t.Fatal("the wrapper does not pass a half-close on")
		}
		go func() {
			if err := halfCloser.CloseWrite(); err != nil {
				t.Error(err)
			}
		}()

		if written := collect(received, 200*time.Millisecond); len(written) != len(head) {
			t.Fatalf("the stranded fragment came out %d bytes, not %d", len(written), len(head))
		}
	})
}

// A fragment goes out when its budget runs out, not with a write that never comes.
func TestAHeldFragmentGoesOutWhenItsBudgetRunsOut(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		inner, far := net.Pipe()
		defer inner.Close()
		defer far.Close()

		head := hello("www.example.com")[:recordHeader+4]
		wrapped := NewConn(
			inner,
			Strategy{TLS: Stream{Records: markers(t, "midsld")}},
			"www.example.com",
			nil,
			nil,
		)
		wrapped.(*Conn).budget = 30 * time.Millisecond

		received := make(chan []byte, 8)
		go readInto(far, received)

		if _, err := wrapped.Write(head); err != nil {
			t.Fatal(err)
		}
		if written := collect(received, 300*time.Millisecond); len(written) != len(head) {
			t.Fatalf("the waiting fragment came out %d bytes, not %d", len(written), len(head))
		}
	})
}

// A watch for an answer counts from when the start leaves, which for a held
// fragment is when its budget runs out rather than when it was written.
func TestAHeldStartIsReportedWhenItLeaves(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		inner, far := net.Pipe()
		defer inner.Close()
		defer far.Close()

		head := hello("www.example.com")[:recordHeader+4]
		wrapped := NewConn(
			inner,
			Strategy{TLS: Stream{Records: markers(t, "midsld")}},
			"www.example.com",
			nil,
			nil,
		)
		wrapped.(*Conn).budget = 100 * time.Millisecond
		left := make(chan []byte, 1)
		wrapped.(*Conn).OnReleased(func(first []byte) { left <- first })

		go readInto(far, make(chan []byte, 8))
		written := time.Now()
		if _, err := wrapped.Write(head); err != nil {
			t.Fatal(err)
		}
		select {
		case first := <-left:
			if waited := time.Since(written); waited < 100*time.Millisecond {
				t.Errorf("the start was reported %v after the write, before its budget ran out", waited)
			}
			if !bytes.Equal(first, head) {
				t.Errorf("reported %d bytes, not the %d held", len(first), len(head))
			}
		case <-time.After(time.Second):
			t.Fatal("the start was never reported")
		}
	})
}

// One more whole hello past the first payload is written the way the first
// was: the second a HelloRetryRequest asks for, or the one after a plaintext
// upgrade. Only one: a third goes out as it is.
func TestOneLaterHelloIsTreatedToo(t *testing.T) {
	for name, test := range map[string]struct{ before, lead []byte }{
		"after a HelloRetryRequest": {before: hello("www.example.com")},
		"behind a ChangeCipherSpec": {before: hello("www.example.com"), lead: []byte{0x14, 0x03, 0x03, 0x00, 0x01, 0x01}},
		"after STARTTLS":            {before: []byte("EHLO client.example\r\n")},
	} {
		t.Run(name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				inner, far := net.Pipe()
				defer inner.Close()
				defer far.Close()
				wrapped := NewConn(
					inner,
					Strategy{TLS: Stream{Records: markers(t, "midsld")}},
					"www.example.com",
					nil,
					nil,
				)
				received := make(chan []byte, 16)
				go readInto(far, received)

				if _, err := wrapped.Write(test.before); err != nil {
					t.Fatal(err)
				}
				collect(received, 100*time.Millisecond)
				later := hello("www.example.com")
				if _, err := wrapped.Write(append(slices.Clone(test.lead), later...)); err != nil {
					t.Fatal(err)
				}
				want := len(test.lead) + len(later) + recordHeader
				if written := collect(received, 200*time.Millisecond); len(written) != want {
					t.Errorf("the later hello came out %d bytes, not the %d of a reframed one", len(written), want)
				}
				if _, err := wrapped.Write(later); err != nil {
					t.Fatal(err)
				}
				if written := collect(received, 200*time.Millisecond); len(written) != len(later) {
					t.Errorf("a third hello came out %d bytes, not as it was written", len(written))
				}
			})
		})
	}
}

// A position counted from the end is counted from the end of the hello, and the
// bytes written behind it go out as they were.
func TestWhatFollowsTheHandshakeIsWrittenAsItIs(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		inner, far := net.Pipe()
		defer inner.Close()
		defer far.Close()

		handshake := hello("www.example.com")
		following := []byte("\x17\x03\x03\x00\x04data")
		wrapped := NewConn(
			inner,
			Strategy{TLS: Stream{Records: markers(t, "-1")}},
			"www.example.com",
			nil,
			nil,
		)

		received := make(chan []byte, 8)
		go readInto(far, received)

		if _, err := wrapped.Write(append(append([]byte(nil), handshake...), following...)); err != nil {
			t.Fatal(err)
		}
		written := collect(received, 200*time.Millisecond)
		if len(written) != len(handshake)+recordHeader+len(following) {
			t.Fatalf("came out %d bytes, not the %d of a hello cut once and what followed it",
				len(written), len(handshake)+recordHeader+len(following))
		}
		if !bytes.HasSuffix(written, following) {
			t.Errorf("what followed the hello came out as %q", written[len(written)-len(following):])
		}
	})
}

// A start that could not be written fails the half-close.
func TestAHalfCloseFailsWithTheStartItCouldNotWrite(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		inner, far := net.Pipe()
		defer inner.Close()

		wrapped := NewConn(
			inner,
			Strategy{TLS: Stream{Records: markers(t, "midsld")}},
			"www.example.com",
			nil,
			nil,
		)
		if _, err := wrapped.Write(hello("www.example.com")[:recordHeader+4]); err != nil {
			t.Fatal(err)
		}
		_ = far.Close()

		if err := wrapped.(interface{ CloseWrite() error }).CloseWrite(); err == nil {
			t.Error("a half-close after a start that could not be written succeeded")
		}
	})
}

func readInto(connection net.Conn, into chan<- []byte) {
	for {
		buffer := make([]byte, 2048)
		count, err := connection.Read(buffer)
		if count > 0 {
			into <- append([]byte(nil), buffer[:count]...)
		}
		if err != nil {
			return
		}
	}
}

// collect drains pieces until none arrives for [quiet], and returns them joined.
func collect(received <-chan []byte, quiet time.Duration) []byte {
	var all []byte
	timer := time.NewTimer(quiet)
	defer timer.Stop()
	for {
		select {
		case piece := <-received:
			all = append(all, piece...)
			timer.Reset(quiet)
		case <-timer.C:
			return all
		}
	}
}

// A flow closed while its handshake waits between two segments stops waiting.
func TestClosingCutsAPauseBetweenSegmentsShort(t *testing.T) {
	inner, far := net.Pipe()
	defer far.Close()
	wrapped := NewConn(
		inner,
		Strategy{TLS: Stream{Split: markers(t, "midsld"), DelayMillis: 900}},
		"www.example.com",
		nil,
		nil,
	)
	received := make(chan []byte, 8)
	go readInto(far, received)

	written := make(chan error, 1)
	go func() {
		_, err := wrapped.Write(hello("www.example.com"))
		written <- err
	}()
	select {
	case <-received:
	case <-time.After(time.Second):
		t.Fatal("the first segment did not go out")
	}

	closed := time.Now()
	if err := wrapped.Close(); err != nil {
		t.Fatal(err)
	}
	if err := <-written; err == nil {
		t.Error("a handshake cut short by the close was reported written")
	}
	if waited := time.Since(closed); waited > 300*time.Millisecond {
		t.Errorf("the close waited %v for the pause", waited)
	}
}

// The relay finds a half-close by asserting the type of its connection, so the
// wrapper must forward it.
func TestAHalfCloseIsPassedThrough(t *testing.T) {
	closer := &halfCloser{Conn: nil}
	wrapped := &Conn{Conn: closer}

	if err := wrapped.CloseWrite(); err != nil {
		t.Fatal(err)
	}
	if !closer.wrote {
		t.Error("the half-close did not reach the connection underneath")
	}
}

type halfCloser struct {
	net.Conn
	wrote bool
}

func (h *halfCloser) CloseWrite() error {
	h.wrote = true
	return nil
}

func TestTheFakesGoOutBeforeTheDatagramAndDieOnTheWay(t *testing.T) {
	out := &hopRecorder{}
	plan := Datagram{Fake: &Fake{Payload: "zero", Repeats: 3, Hops: 4, Length: 700}}

	if err := plan.Before(out, quicInitial()); err != nil {
		t.Fatal(err)
	}
	if len(out.calls) != 3 {
		t.Fatalf("%d fakes went out", len(out.calls))
	}
	for _, made := range out.calls {
		if made.hops != 4 || len(made.payload) != 700 {
			t.Errorf("a fake of %d bytes went out with a hop limit of %d", len(made.payload), made.hops)
		}
	}
}

func TestAFakeIsWhateverTheStrategyNamed(t *testing.T) {
	real := quicInitial()

	for name, fake := range map[string]Fake{
		"random": {Payload: "random"},
		"zero":   {Payload: "zero"},
		"copy":   {Payload: "copy"},
		"given":  {Payload: hex.EncodeToString([]byte("donor"))},
		"quic":   {Payload: "quic"},
	} {
		payload := fake.bytes(real)
		switch name {
		case "given":
			if string(payload) != "donor" {
				t.Errorf("the given fake came out as %q", payload)
			}
		case "quic":
			// A named blob keeps its own length.
			if !bytes.Equal(payload, quicGoogleInitial) {
				t.Error("the named QUIC blob is not the one shipped")
			}
		case "copy":
			if string(payload) != string(real) {
				t.Error("the copy is not the datagram it copies")
			}
		default:
			// Generated fakes take the real datagram's length, as an initial is padded to a fixed size.
			if len(payload) != len(real) {
				t.Errorf("%s came out %d bytes against %d", name, len(payload), len(real))
			}
		}
	}
}

func TestAnUnreadableFakeIsNotSentAtAll(t *testing.T) {
	out := &hopRecorder{}
	plan := Datagram{Fake: &Fake{Payload: "not hex at all"}}

	if err := plan.Before(out, quicInitial()); err != nil {
		t.Fatal(err)
	}
	if len(out.calls) != 0 {
		t.Errorf("%d fakes went out for a payload that could not be read", len(out.calls))
	}
}

type hopRecorder struct{ calls []call }

func (h *hopRecorder) WriteWithHops(payload []byte, hops int) (int, error) {
	h.calls = append(h.calls, call{payload: append([]byte(nil), payload...), hops: hops})
	return len(payload), nil
}

// The first datagram of an association gets a fake whatever it is, as a voice
// call opens with a STUN binding request read by the same boxes.
func TestTheFirstDatagramIsWorthAFakeWhateverItIs(t *testing.T) {
	said := ""
	inner := &packetRecorder{}
	wrapped := NewPacketConn(
		inner,
		Strategy{Datagram: Datagram{Fake: &Fake{Payload: "zero"}}},
		func(message string) { said = message },
		nil,
	)

	if _, err := wrapped.WriteTo(stunRequest(), voiceAddress()); err != nil {
		t.Fatal(err)
	}
	if len(inner.written) != 1 {
		t.Errorf("%d datagrams went out", len(inner.written))
	}
	if said == "" {
		t.Error("nothing was put in front of the first datagram of an association")
	}
}

// Only the first datagram gets one, whatever its shape.
func TestOnlyTheFirstDatagramOfAnAssociationIsFaked(t *testing.T) {
	said := 0
	inner := &packetRecorder{}
	wrapped := NewPacketConn(
		inner,
		Strategy{Datagram: Datagram{Fake: &Fake{Payload: "zero"}}},
		func(string) { said++ },
		nil,
	)

	for range 3 {
		if _, err := wrapped.WriteTo(stunRequest(), voiceAddress()); err != nil {
			t.Fatal(err)
		}
	}
	if said != 1 {
		t.Errorf("a fake was put in front of the association %d times", said)
	}
}

// A fake that names a shape waits for it: a STUN binding ahead of the QUIC
// Initial on the same association does not spend it, and the Initial gets it.
func TestAFakeWaitsForTheShapeItNames(t *testing.T) {
	said := 0
	inner := &packetRecorder{}
	wrapped := NewPacketConn(
		inner,
		Strategy{Datagram: Datagram{Fake: &Fake{Payload: "zero", On: ShapeQUIC}}},
		func(string) { said++ },
		nil,
	)
	address := &net.UDPAddr{IP: net.IPv4(192, 0, 2, 1), Port: 443}

	if _, err := wrapped.WriteTo(stunRequest(), address); err != nil {
		t.Fatal(err)
	}
	if said != 0 {
		t.Fatal("the fake was spent on a datagram of another shape")
	}
	for range 2 {
		if _, err := wrapped.WriteTo(quicInitial(), address); err != nil {
			t.Fatal(err)
		}
	}
	if said != 1 {
		t.Errorf("a fake was put in front of the Initial %d times", said)
	}
	if len(inner.written) != 3 {
		t.Errorf("%d datagrams went out", len(inner.written))
	}
}

// A fake in front of a datagram is a treated datagram on the stage's counts,
// short of the socket where it could not go out.
func TestAFakeDatagramIsCounted(t *testing.T) {
	var counts Counts
	wrapped := NewPacketConn(
		&packetRecorder{},
		Strategy{Datagram: Datagram{Fake: &Fake{Payload: "zero"}}},
		nil,
		&counts,
	)

	for range 2 {
		if _, err := wrapped.WriteTo(quicInitial(), voiceAddress()); err != nil {
			t.Fatal(err)
		}
	}
	if tally := counts.Read(); tally.Treated != 1 || tally.Reasons[ShortSocket] != 1 {
		t.Errorf("counted %+v, want one datagram short of the socket", tally)
	}
}

// stunRequest is the head of a binding request, standing in for a first
// datagram that is not a QUIC initial.
func stunRequest() []byte {
	return append(
		[]byte{0x00, 0x01, 0x00, 0x00, 0x21, 0x12, 0xa4, 0x42},
		make([]byte, 12)...,
	)
}

func voiceAddress() *net.UDPAddr {
	return &net.UDPAddr{IP: net.IPv4(192, 0, 2, 1), Port: 50001}
}

// The real datagram goes out even when the fake in front of it could not.
func TestTheRealDatagramSurvivesAFakeThatCouldNotBeSent(t *testing.T) {
	said := ""
	inner := &packetRecorder{}
	wrapped := NewPacketConn(
		inner,
		Strategy{Datagram: Datagram{Fake: &Fake{Payload: "zero"}}},
		func(message string) { said = message },
		nil,
	)

	if _, err := wrapped.WriteTo(quicInitial(), &net.UDPAddr{IP: net.IPv4(192, 0, 2, 1), Port: 443}); err != nil {
		t.Fatal(err)
	}
	if len(inner.written) != 1 {
		t.Errorf("%d datagrams went out", len(inner.written))
	}
	if said == "" {
		t.Error("nothing was said about a fake that could not be sent")
	}
}

type packetRecorder struct {
	net.PacketConn
	written [][]byte
}

func (p *packetRecorder) WriteTo(payload []byte, _ net.Addr) (int, error) {
	p.written = append(p.written, append([]byte(nil), payload...))
	return len(payload), nil
}

// connectedPair is a connected datagram socket and the far end it writes to.
func connectedPair(t *testing.T) (net.Conn, *net.UDPConn) {
	t.Helper()
	far, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { far.Close() })
	near, err := net.DialUDP("udp4", nil, far.LocalAddr().(*net.UDPAddr))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { near.Close() })
	_ = far.SetReadDeadline(time.Now().Add(2 * time.Second))
	return near, far
}

// A flow the strategy refuses — QUIC under blockQuic — writes nothing at all,
// so the application gives up on it and opens TCP.
func TestARefusedDatagramFlowWritesNothing(t *testing.T) {
	near, far := connectedPair(t)
	wrapped := NewDatagramConn(near, Strategy{BlockQUIC: true}, func([]byte) bool { return true }, nil, nil)

	for range 2 {
		if _, err := wrapped.Write([]byte("initial")); !errors.Is(err, ErrRefused) {
			t.Errorf("a refused datagram was written: %v", err)
		}
	}
	_ = far.SetReadDeadline(time.Now().Add(50 * time.Millisecond))
	if count, err := far.Read(make([]byte, 64)); err == nil {
		t.Errorf("%d bytes of a refused flow arrived", count)
	}
}
