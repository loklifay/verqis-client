package telegram

import (
	"bufio"
	"bytes"
	"context"
	"crypto/cipher"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"encoding/binary"
	"errors"
	"io"
	"math/big"
	"net"
	"net/netip"
	"slices"
	"strings"
	"testing"
	"testing/synctest"
	"time"
)

// testClientHandshake builds a header the way a client opens a direct connection
// with, and returns the keystreams it then reads and writes data with.
func testClientHandshake(t *testing.T, tag [4]byte) (header []byte, encrypt, decrypt cipher.Stream) {
	t.Helper()
	header = make([]byte, headerLen)
	for {
		if _, err := rand.Read(header); err != nil {
			t.Fatal(err)
		}
		if acceptableFirstBytes(header) {
			break
		}
	}
	copy(header[tagOffset:tagOffset+4], tag[:])

	enc, err := newStream(header[keyOffset:keyOffset+keyLen], header[keyOffset+keyLen:keyIVEnd])
	if err != nil {
		t.Fatal(err)
	}
	// Only the last eight bytes go out encrypted, the keys come from the rest.
	scratch := make([]byte, headerLen)
	enc.XORKeyStream(scratch, header)
	copy(header[tagOffset:], scratch[tagOffset:])

	dec, err := newStream(reverseKeyMaterial(header)[:keyLen], reverseKeyMaterial(header)[keyLen:])
	if err != nil {
		t.Fatal(err)
	}
	advancePastHeader(dec)
	return header, enc, dec
}

// endpointStreams stands in for `kwsN.web.telegram.org`: it reads the datacenter
// and tag out of the relay handshake and answers the keystreams to read the
// relay with and write back to it.
func endpointStreams(t *testing.T, relayHeader []byte) (dc int, tag [4]byte, decrypt, encrypt cipher.Stream) {
	t.Helper()
	reader, err := newStream(relayHeader[keyOffset:keyOffset+keyLen], relayHeader[keyOffset+keyLen:keyIVEnd])
	if err != nil {
		t.Fatal(err)
	}
	plain := make([]byte, headerLen)
	reader.XORKeyStream(plain, relayHeader)
	copy(tag[:], plain[tagOffset:tagOffset+4])
	dc = int(int16(binary.LittleEndian.Uint16(plain[dcOffset : dcOffset+2])))

	decrypt, err = newStream(relayHeader[keyOffset:keyOffset+keyLen], relayHeader[keyOffset+keyLen:keyIVEnd])
	if err != nil {
		t.Fatal(err)
	}
	advancePastHeader(decrypt)
	encrypt, err = newStream(reverseKeyMaterial(relayHeader)[:keyLen], reverseKeyMaterial(relayHeader)[keyLen:])
	if err != nil {
		t.Fatal(err)
	}
	advancePastHeader(encrypt)
	return dc, tag, decrypt, encrypt
}

// The handshake a client sends is read back as the tag it wrote, and the data
// after it decrypts to what the client encrypted.
func TestAClientHandshakeIsReadAndItsDataDecrypts(t *testing.T) {
	header, clientEnc, _ := testClientHandshake(t, tagAbridged)

	tag, ctx, err := clientContext(header)
	if err != nil {
		t.Fatal(err)
	}
	if tag != tagAbridged {
		t.Errorf("the tag came out %v", tag)
	}

	message := []byte("the inner MTProto is opaque to everything here")
	onWire := make([]byte, len(message))
	clientEnc.XORKeyStream(onWire, message)

	got := make([]byte, len(onWire))
	ctx.decrypt.XORKeyStream(got, onWire)
	if !bytes.Equal(got, message) {
		t.Errorf("the client's data decrypted to %q", got)
	}
}

// A header that is not an obfuscated handshake is refused, so a flow that merely
// dialled a datacenter address is relayed untouched rather than mangled.
func TestANonHandshakeIsRefused(t *testing.T) {
	header := make([]byte, headerLen)
	copy(header, []byte("GET / HTTP/1.1\r\nHost: example\r\n"))
	if _, _, err := clientContext(header); err == nil {
		t.Error("a plain request was taken for an obfuscated handshake")
	}
}

// The relay handshake carries the datacenter and the tag the endpoint reads out
// of it, at the same length as any other handshake.
func TestTheRelayHandshakeCarriesTheDatacenter(t *testing.T) {
	relayHeader, _, err := relayContext(tagAbridged, 4)
	if err != nil {
		t.Fatal(err)
	}
	if len(relayHeader) != headerLen {
		t.Fatalf("the handshake is %d bytes", len(relayHeader))
	}
	dc, tag, _, _ := endpointStreams(t, relayHeader)
	if dc != 4 || tag != tagAbridged {
		t.Errorf("the endpoint read datacenter %d, tag %v", dc, tag)
	}
}

// The whole bridge over a pipe: a client writes obfuscated MTProto, a stand-in
// endpoint reads exactly one packet per WebSocket frame, and what the client
// wrote comes back re-obfuscated under its own keys.
func TestTheBridgeReObfuscatesInBothDirections(t *testing.T) {
	tag := tagIntermediate
	header, clientEnc, clientDec := testClientHandshake(t, tag)

	relayHeader, datacenterCtx, err := relayContext(tag, 2)
	if err != nil {
		t.Fatal(err)
	}
	clientTag, clientCtx, err := clientContext(header)
	if err != nil || clientTag != tag {
		t.Fatalf("the client handshake did not read back: %v", err)
	}
	split, err := newSplitter(tag, relayHeader)
	if err != nil {
		t.Fatal(err)
	}

	relaySide, endpointSide := net.Pipe()
	ws := &webSocket{connection: relaySide, reader: bufio.NewReader(relaySide)}

	// The intermediate framing is a four-byte little endian length and a body.
	packets := [][]byte{bytes.Repeat([]byte{0xa1}, 24), bytes.Repeat([]byte{0xb2}, 40)}
	var plain []byte
	for _, packet := range packets {
		plain = binary.LittleEndian.AppendUint32(plain, uint32(len(packet)))
		plain = append(plain, packet...)
	}

	framesSeen := make(chan int, 1)
	go fakeEndpoint(t, endpointSide, relayHeader, framesSeen)

	client, application := net.Pipe()
	go r().bridge(t.Context(), client, ws, relayHeader, clientCtx, datacenterCtx, split)

	// The application writes its two packets obfuscated with the client keys.
	onWire := make([]byte, len(plain))
	clientEnc.XORKeyStream(onWire, plain)
	go func() {
		_ = application.SetWriteDeadline(time.Now().Add(2 * time.Second))
		_, _ = application.Write(onWire)
	}()

	// The endpoint echoes each packet, re-obfuscated under the application's keys.
	_ = application.SetReadDeadline(time.Now().Add(3 * time.Second))
	got := make([]byte, len(plain))
	if _, err := io.ReadFull(application, got); err != nil {
		t.Fatalf("the answer did not come back: %v", err)
	}
	back := make([]byte, len(got))
	clientDec.XORKeyStream(back, got)
	if !bytes.Equal(back, plain) {
		t.Errorf("what came back was not what went up")
	}

	// The endpoint reports its frames once the WebSocket closes after the application.
	application.Close()

	select {
	case frames := <-framesSeen:
		if frames != len(packets) {
			t.Errorf("the endpoint saw %d frames for %d packets", frames, len(packets))
		}
	case <-time.After(2 * time.Second):
		t.Error("the endpoint reported no frame count")
	}
}

func r() *Relay { return New(nil, Endpoints{}, nil) }

// loopbackPair is both ends of one TCP connection, which unlike a pipe can be
// half-closed.
func loopbackPair(t *testing.T) (net.Conn, net.Conn) {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	accepted := make(chan net.Conn, 1)
	go func() {
		connection, _ := listener.Accept()
		accepted <- connection
	}()
	dialled, err := net.Dial("tcp", listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	return dialled, <-accepted
}

// A flow that is not Telegram is handed back open with the bytes read off it,
// a short one included, so that the caller carries it like any other flow
// rather than the relay opening a socket of its own past the bypass.
func TestAFlowThatIsNotTelegramIsHandedBack(t *testing.T) {
	full := make([]byte, headerLen)
	copy(full, "GET / HTTP/1.1\r\nHost: example\r\n")
	for name, request := range map[string][]byte{
		"a whole header": full,
		"a short one":    []byte("GET / HTTP/1.0\r\n\r\n"),
	} {
		t.Run(name, func(t *testing.T) {
			application, client := loopbackPair(t)
			defer application.Close()
			defer client.Close()

			if _, err := application.Write(request); err != nil {
				t.Fatal(err)
			}
			if len(request) < headerLen {
				if err := application.(*net.TCPConn).CloseWrite(); err != nil {
					t.Fatal(err)
				}
			}
			received, sent, unclaimed := r().Serve(
				context.Background(), 2, netip.MustParseAddrPort("149.154.167.51:443"), client,
			)
			if !bytes.Equal(unclaimed, request) {
				t.Errorf("handed back %q, want %q", unclaimed, request)
			}
			if received != 0 || sent != 0 {
				t.Errorf("counted %d received and %d sent for a flow not carried", received, sent)
			}

			if _, err := client.Write([]byte("answer")); err != nil {
				t.Fatalf("the flow handed back was closed: %v", err)
			}
		})
	}
}

// The fronted endpoints are tried before the direct one, so where the direct
// name is poisoned the WebSocket still reaches a Cloudflare edge.
func TestFrontedEndpointsComeBeforeTheDirectOne(t *testing.T) {
	relay := New(nil, Endpoints{Fronting: []string{"front.example", "second.example"}}, nil)
	got, _ := relay.candidates(2)
	want := []string{
		"kws2.front.example",
		"kws2.second.example",
		"kws2.web.telegram.org",
	}
	if len(got) != len(want) {
		t.Fatalf("candidates were %v", got)
	}
	for index := range want {
		if got[index] != want[index] {
			t.Errorf("candidate %d was %q, wanted %q", index, got[index], want[index])
		}
	}
}

// A fronting endpoint that carried nothing is skipped, and the direct one, which
// is never retired, stays the floor.
func TestADeadFrontingEndpointIsSkipped(t *testing.T) {
	relay := New(nil, Endpoints{Fronting: []string{"front.example", "second.example"}}, nil)
	relay.markDead(relay.order.Generation(), "kws2.front.example", 2)

	want := []string{"kws2.second.example", "kws2.web.telegram.org"}
	got, _ := relay.candidates(2)
	if len(got) != len(want) {
		t.Fatalf("candidates were %v", got)
	}
	for index := range want {
		if got[index] != want[index] {
			t.Errorf("candidate %d was %q, wanted %q", index, got[index], want[index])
		}
	}

	// Another datacenter is untouched: the retirement is by exact endpoint.
	if got, _ := relay.candidates(3); got[0] != "kws3.front.example" {
		t.Errorf("datacenter 3 lost its fronting: %v", got)
	}

	// The direct endpoint is never dropped, even when marked.
	relay.markDead(relay.order.Generation(), "kws2.web.telegram.org", 2)
	if got, _ := relay.candidates(2); got[len(got)-1] != "kws2.web.telegram.org" {
		t.Errorf("the direct endpoint was dropped: %v", got)
	}
}

// The line about an endpoint set aside names it by kind and place: a zone or a
// Worker of the person's own is not written down.
func TestAnEndpointSetAsideIsLoggedWithoutItsHost(t *testing.T) {
	var lines []string
	relay := New(nil, Endpoints{
		Fronting: []string{"own.example", "second.example"},
		Workers:  []string{"relay.someone.workers.dev"},
	}, func(line string) { lines = append(lines, line) })

	relay.markDead(relay.order.Generation(), "kws2.second.example", 2)
	relay.markDead(relay.order.Generation(), "relay.someone.workers.dev", 4)

	want := []string{
		"the telegram relay is setting aside fronting endpoint 2 for datacenter 2, which carried nothing",
		"the telegram relay is setting aside worker endpoint 1 for datacenter 4, which carried nothing",
	}
	if !slices.Equal(lines, want) {
		t.Errorf("logged %q, wanted %q", lines, want)
	}
}

// An endpoint set aside is asked again once its time is out or the network
// changes, and a Worker that carried nothing for one datacenter is still asked
// for the others.
func TestAnEndpointSetAsideComesBack(t *testing.T) {
	now := time.Unix(1_800_000_000, 0)
	relay := New(nil, Endpoints{Workers: []string{"worker.example"}}, nil)
	relay.now = func() time.Time { return now }

	relay.markDead(relay.order.Generation(), "worker.example", 2)
	if got, _ := relay.candidates(2); slices.Contains(got, "worker.example") {
		t.Fatalf("an endpoint that carried nothing was asked: %v", got)
	}
	if got, _ := relay.candidates(4); !slices.Contains(got, "worker.example") {
		t.Errorf("datacenter 4 lost the Worker that failed datacenter 2: %v", got)
	}

	now = now.Add(deadFor)
	if got, _ := relay.candidates(2); !slices.Contains(got, "worker.example") {
		t.Errorf("an endpoint was still set aside past its time: %v", got)
	}

	relay.markDead(relay.order.Generation(), "worker.example", 2)
	relay.NetworkChanged()
	if got, _ := relay.candidates(2); !slices.Contains(got, "worker.example") {
		t.Errorf("an endpoint was still set aside on a new network: %v", got)
	}
}

// scriptedDialer refuses every endpoint, recording which were asked, and gives
// up on the flow itself when it reaches [giveUpAt].
type scriptedDialer struct {
	asked    []string
	giveUpAt string
	cancel   context.CancelFunc
}

func (d *scriptedDialer) Dial(_ context.Context, hostport string) (net.Conn, error) {
	host, _, _ := net.SplitHostPort(hostport)
	d.asked = append(d.asked, host)
	if host == d.giveUpAt {
		d.cancel()
	}
	return nil, errors.New("refused")
}

// A front that did not connect is asked last for the next flows, so they stop
// paying its timeout first. A flow given up on blames no endpoint, and a new
// network gives the configured order back.
func TestAFrontThatDidNotConnectIsAskedLast(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	dialer := &scriptedDialer{giveUpAt: "kws2.second.example", cancel: cancel}
	relay := New(dialer, Endpoints{Fronting: []string{"front.example", "second.example"}}, nil)

	if _, err := relay.connect(ctx, 2, netip.MustParseAddr("149.154.167.51")); !errors.Is(err, context.Canceled) {
		t.Fatalf("a flow given up on answered %v", err)
	}
	if want := []string{"kws2.front.example", "kws2.second.example"}; !slices.Equal(dialer.asked, want) {
		t.Fatalf("asked %v, wanted %v", dialer.asked, want)
	}

	want := []string{"kws2.second.example", "kws2.web.telegram.org", "kws2.front.example"}
	if got, _ := relay.candidates(2); !slices.Equal(got, want) {
		t.Errorf("candidates were %v, wanted %v", got, want)
	}

	relay.NetworkChanged()
	want = []string{"kws2.front.example", "kws2.second.example", "kws2.web.telegram.org"}
	if got, _ := relay.candidates(2); !slices.Equal(got, want) {
		t.Errorf("after a network change candidates were %v, wanted %v", got, want)
	}
}

// The person's own zone and Worker come before a community's zone, which sees
// when Telegram is used. The direct endpoint stays the floor. A host given
// twice is asked once.
func TestOwnEndpointsComeBeforeTheCommunityOnes(t *testing.T) {
	relay := New(nil, Endpoints{
		Fronting:  []string{"own.example"},
		Workers:   []string{"relay.someone.workers.dev"},
		Community: []string{"shared.example", "own.example"},
	}, nil)
	want := []string{
		"kws4.own.example",
		"relay.someone.workers.dev",
		"kws4.shared.example",
		"kws4.web.telegram.org",
	}
	if got, _ := relay.candidates(4); !slices.Equal(got, want) {
		t.Errorf("candidates were %v, wanted %v", got, want)
	}
}

// A Worker is told which datacenter to open, a fronted zone already is one.
func TestAWorkerIsToldTheDatacenterAddress(t *testing.T) {
	relay := New(nil, Endpoints{
		Fronting: []string{"own.example"},
		Workers:  []string{"relay.someone.workers.dev"},
	}, nil)
	address := netip.MustParseAddr("::ffff:149.154.167.51")

	if got := relay.pathTo("relay.someone.workers.dev", 2, address); got != "/apiws?dc=2&dst=149.154.167.51" {
		t.Errorf("the worker path was %q", got)
	}
	if got := relay.pathTo("kws2.own.example", 2, address); got != "/apiws" {
		t.Errorf("the fronted path was %q", got)
	}

	ipv6 := netip.MustParseAddr("2001:b28:f23f:f005::a")
	if got := relay.pathTo("relay.someone.workers.dev", 5, ipv6); got != "/apiws?dc=5&dst=149.154.171.5" {
		t.Errorf("over IPv6 the worker path was %q", got)
	}
}

// With none configured, only the direct endpoint is tried.
func TestWithoutFrontingOnlyTheDirectEndpoint(t *testing.T) {
	got, _ := New(nil, Endpoints{}, nil).candidates(5)
	if len(got) != 1 || got[0] != "kws5.web.telegram.org" {
		t.Errorf("candidates were %v", got)
	}
}

// fakeEndpoint upgrades, reads the relay handshake, then reads one packet per
// frame, decrypts it, and echoes it back re-encrypted. It reports how many
// frames it saw so a test can assert one packet went to one frame.
func fakeEndpoint(t *testing.T, connection net.Conn, wantHeader []byte, frames chan<- int) {
	reader := bufio.NewReader(connection)

	_, first, err := readMaskedFrame(reader)
	if err != nil || !bytes.Equal(first, wantHeader) {
		t.Errorf("the endpoint did not receive the relay handshake first")
		return
	}
	_, _, decrypt, encrypt := endpointStreams(t, first)

	count := 0
	for {
		opcode, frame, err := readMaskedFrame(reader)
		if err != nil || opcode == opClose {
			frames <- count
			return
		}
		if opcode != opBinary {
			continue
		}
		count++
		plain := make([]byte, len(frame))
		decrypt.XORKeyStream(plain, frame)
		echo := make([]byte, len(plain))
		encrypt.XORKeyStream(echo, plain)
		if _, err := connection.Write(serverFrame(echo)); err != nil {
			frames <- count
			return
		}
	}
}

func readMaskedFrame(reader *bufio.Reader) (byte, []byte, error) {
	header := make([]byte, 2)
	if _, err := io.ReadFull(reader, header); err != nil {
		return 0, nil, err
	}
	length := int(header[1] & 0x7f)
	switch length {
	case 126:
		extended := make([]byte, 2)
		if _, err := io.ReadFull(reader, extended); err != nil {
			return 0, nil, err
		}
		length = int(binary.BigEndian.Uint16(extended))
	case 127:
		extended := make([]byte, 8)
		if _, err := io.ReadFull(reader, extended); err != nil {
			return 0, nil, err
		}
		length = int(binary.BigEndian.Uint64(extended))
	}
	mask := make([]byte, 4)
	if _, err := io.ReadFull(reader, mask); err != nil {
		return 0, nil, err
	}
	payload := make([]byte, length)
	if _, err := io.ReadFull(reader, payload); err != nil {
		return 0, nil, err
	}
	for index := range payload {
		payload[index] ^= mask[index%4]
	}
	return header[0] & 0x0f, payload, nil
}

func serverFrame(payload []byte) []byte {
	frame := []byte{0x80 | opBinary}
	if len(payload) < 126 {
		frame = append(frame, byte(len(payload)))
	} else {
		frame = append(frame, 126, byte(len(payload)>>8), byte(len(payload)))
	}
	return append(frame, payload...)
}

// A WebSocket the far end closed still releases its socket when closed here,
// rather than leaving it half-closed for the rest of the session.
func TestAWebSocketClosedByThePeerReleasesItsSocket(t *testing.T) {
	near, far := net.Pipe()
	ws := &webSocket{connection: near, reader: bufio.NewReader(near)}

	released := make(chan struct{})
	go func() {
		defer close(released)
		_, _ = far.Write([]byte{0x80 | opClose, 0x00})
		_, _ = io.Copy(io.Discard, far)
	}()

	if message, err := ws.receive(); message != nil || err != nil {
		t.Fatalf("a Close frame read as %q, %v", message, err)
	}
	ws.close()

	select {
	case <-released:
	case <-time.After(2 * time.Second):
		t.Fatal("the socket of a WebSocket the peer closed was kept")
	}
}

var request = append([]byte{4}, make([]byte, 16)...)

func bridged(
	t *testing.T, ctx context.Context, wrap func(net.Conn) net.Conn, endpoint func(net.Conn),
) (application net.Conn, send func(packet []byte), ended <-chan passage) {
	t.Helper()
	header, encrypt, _ := testClientHandshake(t, tagAbridged)
	tag, clientCtx, err := clientContext(header)
	if err != nil {
		t.Fatal(err)
	}
	relayHeader, datacenterCtx, err := relayContext(tag, 2)
	if err != nil {
		t.Fatal(err)
	}
	split, err := newSplitter(tag, relayHeader)
	if err != nil {
		t.Fatal(err)
	}
	near, far := net.Pipe()
	if wrap != nil {
		near = wrap(near)
	}
	go endpoint(far)
	client, application := net.Pipe()
	ws := &webSocket{connection: near, reader: bufio.NewReader(near)}
	carried := make(chan passage, 1)
	go func() {
		carried <- r().bridge(ctx, client, ws, relayHeader, clientCtx, datacenterCtx, split)
	}()
	return application, func(packet []byte) {
		onWire := make([]byte, len(packet))
		encrypt.XORKeyStream(onWire, packet)
		_, _ = application.Write(onWire)
	}, carried
}

func readFrames(connection net.Conn, count int) *bufio.Reader {
	reader := bufio.NewReader(connection)
	for range count {
		_, _, _ = readMaskedFrame(reader)
	}
	return reader
}

func TestOnlyAnEndpointThatHadItsChanceIsSilent(t *testing.T) {
	stays := func(far net.Conn) { _, _ = io.Copy(io.Discard, far) }
	for name, c := range map[string]struct {
		endpoint func(net.Conn)
		asks     bool
		waits    time.Duration
		silent   bool
	}{
		"closed on a request": {
			endpoint: func(far net.Conn) { readFrames(far, 2); _ = far.Close() }, asks: true, waits: time.Second, silent: true,
		},
		"a client gone at once":       {endpoint: stays, asks: true},
		"a client that waited":        {endpoint: stays, asks: true, waits: patience, silent: true},
		"a client that asked nothing": {endpoint: stays, waits: patience},
		"an answer the client missed": {
			endpoint: func(far net.Conn) {
				readFrames(far, 2)
				_, _ = far.Write(serverFrame([]byte("late")))
				stays(far)
			}, asks: true, waits: patience,
		},
	} {
		t.Run(name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				started := time.Now()
				application, send, ended := bridged(t, t.Context(), nil, c.endpoint)
				if c.asks {
					send(request)
				}
				time.Sleep(c.waits)
				synctest.Wait()
				_ = application.Close()

				if got := (<-ended).silent(time.Since(started)); got != c.silent {
					t.Errorf("silent = %v", got)
				}
			})
		})
	}
}

type brokenWrites struct {
	net.Conn
	written int
}

func (b *brokenWrites) Write(data []byte) (int, error) {
	if b.written++; b.written > 1 {
		return 0, errors.New("broken")
	}
	return b.Conn.Write(data)
}

func TestAFlowEndsWithItsLifetimeOrAFailedWrite(t *testing.T) {
	for name, c := range map[string]struct {
		wrap   func(net.Conn) net.Conn
		frames int
		sends  []byte
		leaves bool
		closes bool
		limit  time.Duration
	}{
		"called off before the handshake went":     {limit: closeTimeout, leaves: true},
		"called off with the endpoint reading all": {frames: 2, leaves: true},
		"called off with a request under way":      {frames: 1, sends: request, leaves: true, limit: 2 * closeTimeout},
		"an endpoint that closes":                  {frames: 1, closes: true, limit: closeTimeout},
		"a failed write": {
			wrap: func(near net.Conn) net.Conn { return &brokenWrites{Conn: near} }, frames: 1, sends: request,
		},
		"a packet declared past the limit": {frames: 2, sends: []byte{0x7f, 0xff, 0xff, 0xff}},
	} {
		t.Run(name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				ctx, leave := context.WithCancel(t.Context())
				defer leave()
				application, send, ended := bridged(t, ctx, c.wrap, func(far net.Conn) {
					readFrames(far, c.frames)
					if c.closes {
						_, _ = far.Write([]byte{0x80 | opClose, 0})
					}
				})
				defer application.Close()
				if c.sends != nil {
					send(c.sends)
				}
				synctest.Wait()
				if c.leaves {
					leave()
				}

				select {
				case <-ended:
				case <-time.After(c.limit + time.Millisecond):
					t.Error("the flow outlived its end")
					leave()
				}
			})
		})
	}
}

type frontDialer struct {
	certificate tls.Certificate
	carry       func(*bufio.Reader)
	// serve takes the whole connection in place of carry.
	serve func(net.Conn)
}

func newFrontDialer(t *testing.T, host string) (*frontDialer, *x509.CertPool) {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	template := &x509.Certificate{
		SerialNumber: big.NewInt(1), DNSNames: []string{host}, IsCA: true, BasicConstraintsValid: true,
		NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(time.Hour),
	}
	encoded, err := x509.CreateCertificate(rand.Reader, template, template, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	parsed, err := x509.ParseCertificate(encoded)
	if err != nil {
		t.Fatal(err)
	}
	roots := x509.NewCertPool()
	roots.AddCert(parsed)
	return &frontDialer{certificate: tls.Certificate{Certificate: [][]byte{encoded}, PrivateKey: key}}, roots
}

func (d *frontDialer) Dial(context.Context, string) (net.Conn, error) {
	near, far := net.Pipe()
	go func() {
		defer far.Close()
		secured := tls.Server(far, &tls.Config{Certificates: []tls.Certificate{d.certificate}})
		reader := bufio.NewReader(secured)
		for {
			line, err := reader.ReadString('\n')
			if err != nil {
				return
			}
			if strings.TrimSpace(line) == "" {
				break
			}
		}
		if _, err := io.WriteString(secured, "HTTP/1.1 101 Switching Protocols\r\n\r\n"); err != nil {
			return
		}
		if d.serve != nil {
			d.serve(secured)
			return
		}
		d.carry(reader)
	}()
	return near, nil
}

func TestAnEndpointIsSetAsideOnlyOnTheNetworkItFailedOn(t *testing.T) {
	for name, moves := range map[string]bool{"the network left": true, "this network": false} {
		t.Run(name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				const front = "kws2.front.example"
				dialer, roots := newFrontDialer(t, front)
				asked, end := make(chan struct{}), make(chan struct{})
				dialer.carry = func(reader *bufio.Reader) {
					_, _, _ = readMaskedFrame(reader)
					_, _, _ = readMaskedFrame(reader)
					close(asked)
					<-end
				}
				relay := New(dialer, Endpoints{Fronting: []string{"front.example"}}, nil)
				relay.roots = roots
				relay.NetworkChanged()

				header, encrypt, _ := testClientHandshake(t, tagAbridged)
				client, application := net.Pipe()
				served := make(chan struct{})
				go func() {
					defer close(served)
					relay.Serve(t.Context(), 2, netip.MustParseAddrPort("149.154.167.51:443"), client)
				}()
				onWire := make([]byte, len(request))
				encrypt.XORKeyStream(onWire, request)
				if _, err := application.Write(append(header, onWire...)); err != nil {
					t.Fatal(err)
				}
				<-asked
				if moves {
					relay.NetworkChanged()
				}
				close(end)
				<-served

				if got, _ := relay.candidates(2); slices.Contains(got, front) != moves {
					t.Errorf("the candidates are %v", got)
				}
			})
		})
	}
}
