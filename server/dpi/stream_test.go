package dpi

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"testing"
	"time"
)

// call is one thing that went out. The tests assert on the sequence of these
// rather than on which method was called, because what a censor sees is the
// order and the hop limits, and that is the whole of what this package does.
type call struct {
	payload []byte
	decoy   []byte
	hops    int
	repeats int
	oob     bool
	oobData bool
}

type recorder struct{ calls []call }

func (r *recorder) Write(payload []byte) (int, error) {
	r.calls = append(r.calls, call{payload: append([]byte(nil), payload...)})
	return len(payload), nil
}

func (r *recorder) WriteWithHops(payload []byte, hops int) (int, error) {
	r.calls = append(r.calls, call{payload: append([]byte(nil), payload...), hops: hops})
	return len(payload), nil
}

func (r *recorder) WriteOutOfBand(value byte) error {
	r.calls = append(r.calls, call{payload: []byte{value}, oob: true})
	return nil
}

// WriteOutOfBandSegment records the real bytes it advanced — every byte but the
// last, which travelled as the urgent byte and is re-sent plainly by the caller.
func (r *recorder) WriteOutOfBandSegment(segment []byte, hops int) (int, error) {
	r.calls = append(r.calls, call{
		payload: append([]byte(nil), segment[:len(segment)-1]...),
		hops:    hops,
		oobData: true,
	})
	return len(segment) - 1, nil
}

// WriteFake records both halves of what the socket does with a decoy: what
// goes out first and what the kernel is left to retransmit into its place.
func (r *recorder) WriteFake(decoy []byte, real []byte, hops int, repeats int) (int, error) {
	r.calls = append(r.calls, call{
		payload: append([]byte(nil), real...),
		decoy:   append([]byte(nil), decoy...),
		hops:    hops,
		repeats: repeats,
	})
	return len(real), nil
}

// stream is everything that was actually written, in order, with the
// out-of-band byte left out: it travels beside the stream rather than in it,
// and the server never sees it as data.
func (r *recorder) stream() []byte {
	var out []byte
	for _, made := range r.calls {
		if !made.oob {
			out = append(out, made.payload...)
		}
	}
	return out
}

// read is what a censor sees on the first pass: the decoy wherever a segment
// went out as one, and the segment itself everywhere else. What the server
// assembles is [stream] instead, because the decoy is retransmitted away.
func (r *recorder) read() []byte {
	var out []byte
	for _, made := range r.calls {
		if made.oob {
			continue
		}
		if made.decoy != nil {
			out = append(out, made.decoy...)
			continue
		}
		out = append(out, made.payload...)
	}
	return out
}

func markers(t *testing.T, texts ...string) []Marker {
	t.Helper()
	parsed := make([]Marker, 0, len(texts))
	for _, text := range texts {
		marker, err := ParseMarker(text)
		if err != nil {
			t.Fatal(err)
		}
		parsed = append(parsed, marker)
	}
	return parsed
}

const request = "GET / HTTP/1.1\r\nHost: www.example.com\r\n\r\n"

func TestAPayloadWithNothingAskedOfItGoesOutWhole(t *testing.T) {
	out := &recorder{}
	count, err := Stream{}.Apply(out, []byte(request), "www.example.com", PayloadHTTP)
	if err != nil {
		t.Fatal(err)
	}
	if count != len(request) || len(out.calls) != 1 {
		t.Errorf("wrote %d bytes in %d calls", count, len(out.calls))
	}
}

func TestTheServerStillReceivesExactlyWhatWasWritten(t *testing.T) {
	out := &recorder{}
	plan := Stream{Split: markers(t, "1", "midsld", "endhost"), Disorder: true, OutOfBand: true}

	count, err := plan.Apply(out, []byte(request), "www.example.com", PayloadHTTP)
	if err != nil {
		t.Fatal(err)
	}
	if count != len(request) {
		t.Errorf("reported %d bytes of a %d byte payload", count, len(request))
	}
	if got := string(out.stream()); got != request {
		t.Errorf("the far end would receive %q", got)
	}
	if len(out.calls) != 5 {
		t.Errorf("went out in %d calls, wanted four segments and one out-of-band byte", len(out.calls))
	}
}

func TestDisorderSacrificesEverythingButTheLastSegment(t *testing.T) {
	out := &recorder{}
	plan := Stream{Split: markers(t, "midsld"), Disorder: true, Hops: 3}

	if _, err := plan.Apply(out, []byte(request), "www.example.com", PayloadHTTP); err != nil {
		t.Fatal(err)
	}
	if len(out.calls) != 2 {
		t.Fatalf("went out in %d calls", len(out.calls))
	}
	if out.calls[0].hops != 3 {
		t.Errorf("the first segment went out with a hop limit of %d", out.calls[0].hops)
	}
	// The last one arrives the first time.
	if out.calls[1].hops != 0 {
		t.Errorf("the last segment went out with a hop limit of %d", out.calls[1].hops)
	}
}

// unsettable refuses the hop limit, as a socket does whose option fails.
type unsettable struct{ recorder }

func (u *unsettable) WriteWithHops([]byte, int) (int, error) {
	return 0, fmt.Errorf("%w: setsockopt", errSocketSetup)
}

// A trick the socket could not be set up for leaves its segment written
// plainly: less bypass than asked, and still the whole stream.
func TestASocketThatRefusesTheHopLimitStillCarriesTheStream(t *testing.T) {
	out := &unsettable{}
	plan := Stream{Split: markers(t, "midsld"), Disorder: true, Hops: 3}

	_, short, err := plan.apply(out, []byte(request), "www.example.com", PayloadHTTP)
	if err != nil {
		t.Fatal(err)
	}
	if short != ShortSocket {
		t.Errorf("shortfall = %q, want %q", short, ShortSocket)
	}
	if !bytes.Equal(out.stream(), []byte(request)) {
		t.Error("the stream did not go out whole")
	}
}

// Out-of-band data sends the sacrificial segment with its last byte urgent and
// re-sends the real byte plainly, so the server assembles the whole payload.
func TestOutOfBandDataReSendsTheLastByteSoTheServerGetsTheWhole(t *testing.T) {
	out := &recorder{}
	plan := Stream{Split: markers(t, "midsld"), OutOfBandData: true}

	count, err := plan.Apply(out, []byte(request), "www.example.com", PayloadHTTP)
	if err != nil {
		t.Fatal(err)
	}
	if count != len(request) {
		t.Errorf("reported %d bytes of a %d byte payload", count, len(request))
	}
	if got := string(out.stream()); got != request {
		t.Errorf("the far end would receive %q", got)
	}
	// Out-of-band segment, its real last byte, then the last segment.
	if len(out.calls) != 3 || !out.calls[0].oobData || out.calls[0].hops != 0 {
		t.Fatalf("out-of-band data did not go out as expected: %+v", out.calls)
	}
}

// Disoob is out-of-band data at the low hop limit: the sacrificial segment dies
// on the way and is reordered like disorder, and travels as urgent besides.
func TestDisoobSendsTheOutOfBandSegmentAtTheLowHopLimit(t *testing.T) {
	out := &recorder{}
	plan := Stream{Split: markers(t, "midsld"), OutOfBandData: true, Disorder: true, Hops: 3}

	if _, err := plan.Apply(out, []byte(request), "www.example.com", PayloadHTTP); err != nil {
		t.Fatal(err)
	}
	if !out.calls[0].oobData || out.calls[0].hops != 3 {
		t.Errorf("the sacrificial segment did not go out as out-of-band data at the low hop limit: %+v", out.calls[0])
	}
	if got := string(out.stream()); got != request {
		t.Errorf("the far end would receive %q", got)
	}
}

// tlsminor writes over the record version the censor classifies on, leaves the
// caller's payload alone, and the server still assembles the handshake with the
// rewritten byte, which the spec has it ignore.
func TestTLSMinorRewritesTheRecordVersionWithoutTouchingThePayload(t *testing.T) {
	hello := realHello("www.example.com", 8)
	payload := append([]byte(nil), hello...)

	out := &recorder{}
	plan := Stream{Split: markers(t, "midsld"), TLSMinor: 0x09}
	if _, err := plan.Apply(out, payload, "www.example.com", PayloadTLS); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(payload, hello) {
		t.Error("applying tlsminor rewrote the caller's payload")
	}
	assembled := out.stream()
	if assembled[2] != 0x09 {
		t.Errorf("the record version the server sees is %#x", assembled[2])
	}
	hello[2] = 0x09
	if !bytes.Equal(assembled, hello) {
		t.Error("the server would assemble something other than the handshake with the rewritten version")
	}
}

func TestTheOutOfBandByteFollowsTheFirstSegment(t *testing.T) {
	out := &recorder{}
	plan := Stream{Split: markers(t, "midsld"), OutOfBand: true, OutOfBandByte: 0x61}

	if _, err := plan.Apply(out, []byte(request), "www.example.com", PayloadHTTP); err != nil {
		t.Fatal(err)
	}
	if len(out.calls) != 3 || !out.calls[1].oob {
		t.Fatalf("the out-of-band byte is not the second thing written: %+v", out.calls)
	}
	if out.calls[1].payload[0] != 0x61 {
		t.Errorf("the byte written was %#x", out.calls[1].payload[0])
	}
}

// A position nothing in this payload answers is dropped, and the ones beside
// it still act. The alternative — cutting at the start or giving up on the
// whole strategy — are both worse than a cut in one place instead of two.
func TestAFlowWithNoNameIsStillCutAtANumber(t *testing.T) {
	out := &recorder{}
	plan := Stream{Split: markers(t, "2", "midsld")}

	if _, err := plan.Apply(out, []byte(request), "", PayloadHTTP); err != nil {
		t.Fatal(err)
	}
	if len(out.calls) != 2 {
		t.Fatalf("went out in %d calls", len(out.calls))
	}
	if len(out.calls[0].payload) != 2 {
		t.Errorf("the first segment is %d bytes", len(out.calls[0].payload))
	}
}

// hello is a TLS record carrying a handshake with the name inside it. It is
// not a valid ClientHello and does not need to be: nothing in this package
// parses the handshake, it looks for the name the classifier already read.
func hello(name string) []byte {
	body := append([]byte{handshakeClientHello, 0x00, 0x00, 0x00}, []byte("....."+name+"....")...)
	body[3] = byte(len(body) - 4)

	record := []byte{recordHandshake, 0x03, 0x01, 0x00, 0x00}
	binary.BigEndian.PutUint16(record[3:], uint16(len(body)))
	return append(record, body...)
}

func TestAHandshakeCutIntoTwoRecordsCarriesTheSameBytes(t *testing.T) {
	payload := hello("www.example.com")
	out := &recorder{}
	plan := Stream{Records: markers(t, "midsld")}

	if _, err := plan.Apply(out, payload, "www.example.com", PayloadTLS); err != nil {
		t.Fatal(err)
	}

	written := out.stream()
	if len(written) != len(payload)+recordHeader {
		t.Fatalf("the reframed handshake is %d bytes against %d", len(written), len(payload))
	}

	first := int(binary.BigEndian.Uint16(written[3:recordHeader]))
	second := int(binary.BigEndian.Uint16(written[recordHeader+first+3:]))
	if first+second != len(payload)-recordHeader {
		t.Errorf("the two records carry %d bytes of a %d byte handshake", first+second, len(payload)-recordHeader)
	}

	handshake := append(append([]byte(nil), written[recordHeader:recordHeader+first]...),
		written[recordHeader*2+first:]...)
	if !bytes.Equal(handshake, payload[recordHeader:]) {
		t.Error("the handshake inside the two records is not the one that was written")
	}
}

// inRecords frames the handshake of a single-record [payload] again as two
// records, the second starting at [at] into the handshake, as a browser does
// with a hello too large for one.
func inRecords(payload []byte, at int) []byte {
	handshake := payload[recordHeader:]
	var out []byte
	for _, piece := range [][]byte{handshake[:at], handshake[at:]} {
		out = append(out, recordHandshake, payload[1], payload[2])
		out = binary.BigEndian.AppendUint16(out, uint16(len(piece)))
		out = append(out, piece...)
	}
	return out
}

func TestAHandshakeAlreadyInTwoRecordsIsCutWhereItsNameLies(t *testing.T) {
	name := "www.example.com"
	payload := inRecords(hello(name), 6)
	out := &recorder{}
	plan := Stream{Records: markers(t, "midsld")}

	if _, err := plan.Apply(out, payload, name, PayloadTLS); err != nil {
		t.Fatal(err)
	}

	written := out.stream()
	if len(written) != len(payload)+recordHeader {
		t.Fatalf("%d bytes went out for a %d byte handshake in two records", len(written), len(payload))
	}
	if !bytes.Equal(unframed(t, written), unframed(t, payload)) {
		t.Error("the records do not carry the handshake that was written")
	}
	second := recordHeader + int(binary.BigEndian.Uint16(written[3:recordHeader]))
	if second != recordHeader+6 {
		t.Errorf("the record boundary the handshake came with moved to %d", second)
	}
}

// Records are for TLS and nothing else: an HTTP request has no record layer to
// reframe, and a strategy that names both must not corrupt it.
func TestARequestIsNotReframed(t *testing.T) {
	out := &recorder{}
	plan := Stream{Records: markers(t, "midsld")}

	if _, err := plan.Apply(out, []byte(request), "www.example.com", PayloadHTTP); err != nil {
		t.Fatal(err)
	}
	if got := string(out.stream()); got != request {
		t.Errorf("the request came out as %q", got)
	}
}

// The censor reads another name and the server assembles exactly what the
// application wrote. A position from the end puts the name inside the decoy's segment.
func TestADecoyIsReadInsteadOfTheNameAndRetransmittedAway(t *testing.T) {
	out := &recorder{}
	plan := Stream{Split: markers(t, "-1"), Fake: true}

	count, err := plan.Apply(out, []byte(request), "www.example.com", PayloadHTTP)
	if err != nil {
		t.Fatal(err)
	}
	if count != len(request) {
		t.Errorf("reported %d bytes of a %d byte payload", count, len(request))
	}
	if got := string(out.stream()); got != request {
		t.Errorf("the far end would receive %q", got)
	}
	if bytes.Contains(out.read(), []byte("www.example.com")) {
		t.Error("the censor still reads the name whole")
	}
}

// The retransmission takes the sequence numbers the decoy took, so a decoy of
// any other length would leave the server assembling a stream nobody wrote.
func TestADecoyIsExactlyAsLongAsTheSegmentItStandsInFor(t *testing.T) {
	out := &recorder{}
	plan := Stream{Split: markers(t, "-1"), Fake: true}

	if _, err := plan.Apply(out, []byte(request), "www.example.com", PayloadHTTP); err != nil {
		t.Fatal(err)
	}
	if len(out.calls) == 0 || out.calls[0].decoy == nil {
		t.Fatalf("the first segment did not go out as a decoy: %+v", out.calls)
	}
	if len(out.calls[0].decoy) != len(out.calls[0].payload) {
		t.Errorf(
			"the decoy is %d bytes against a segment of %d",
			len(out.calls[0].decoy), len(out.calls[0].payload),
		)
	}
}

// The two hop limits are opposite requirements and so cannot share a number: a
// sacrificed segment has to die before the censor, and a decoy has to pass it.
func TestADecoyTravelsFurtherThanASacrificedSegment(t *testing.T) {
	out := &recorder{}
	plan := Stream{Split: markers(t, "endhost", "-1"), Fake: true, Disorder: true}

	if _, err := plan.Apply(out, []byte(request), "www.example.com", PayloadHTTP); err != nil {
		t.Fatal(err)
	}
	if len(out.calls) != 3 {
		t.Fatalf("went out in %d calls", len(out.calls))
	}
	if out.calls[0].hops != defaultFakeHops {
		t.Errorf("the decoy went out with a hop limit of %d", out.calls[0].hops)
	}
	if out.calls[1].hops != 1 {
		t.Errorf("the sacrificed segment went out with a hop limit of %d", out.calls[1].hops)
	}
}

// The repeats are the socket's to carry out — it holds the decoy for that many
// retransmissions — and the strategy only has to hand the number down.
func TestADecoyIsHandedItsRepeats(t *testing.T) {
	out := &recorder{}
	plan := Stream{Split: markers(t, "-1"), Fake: true, FakeRepeats: 2}

	if _, err := plan.Apply(out, []byte(request), "www.example.com", PayloadHTTP); err != nil {
		t.Fatal(err)
	}
	if out.calls[0].decoy == nil || out.calls[0].repeats != 2 {
		t.Errorf("the decoy went out with %d repeats", out.calls[0].repeats)
	}
}

// A segment too short to reach the name, or cut through it, is not written as a
// decoy, as half a name replaced is still half a name read.
func TestASegmentNotHoldingTheWholeNameIsNotWrittenAsADecoy(t *testing.T) {
	for position, why := range map[string]string{
		"2":      "a segment too short to hold the name",
		"midsld": "a segment holding half of it",
	} {
		out := &recorder{}
		plan := Stream{Split: markers(t, position), Fake: true}

		_, short, err := plan.apply(out, []byte(request), "www.example.com", PayloadHTTP)
		if err != nil {
			t.Fatal(err)
		}
		if len(out.calls) != 2 {
			t.Fatalf("%s went out in %d calls", why, len(out.calls))
		}
		if out.calls[0].decoy != nil {
			t.Errorf("%s went out as a decoy anyway", why)
		}
		if short != ShortSegment {
			t.Errorf("%s was counted short of %q", why, short)
		}
	}
}

// Writing the bytes says nothing of which steps went out with them.
func TestWhatAPayloadCouldNotTakeIsNamed(t *testing.T) {
	for _, case_ := range []struct {
		why     string
		plan    Stream
		payload []byte
		name    string
		kind    Payload
		short   Shortfall
	}{
		{"all of it", Stream{Split: markers(t, "midsld")}, hello("www.example.com"), "www.example.com", PayloadTLS, ShortNone},
		{"a cut past the end", Stream{Split: markers(t, "5000")}, []byte(request), "www.example.com", PayloadHTTP, ShortPosition},
		{"a decoy of a name not there", Stream{Split: markers(t, "2"), Fake: true}, []byte(request), "other.example.org", PayloadHTTP, ShortName},
		{"a rebuild of what is no hello", Stream{Split: markers(t, "endhost"), Fake: true, FakeName: "a.example"}, []byte(request), "www.example.com", PayloadHTTP, ShortRebuild},
		{"disorder with nothing to cut", Stream{Disorder: true}, []byte(request), "www.example.com", PayloadHTTP, ShortPosition},
	} {
		_, short, err := case_.plan.apply(&recorder{}, case_.payload, case_.name, case_.kind)
		if err != nil {
			t.Fatal(err)
		}
		if short != case_.short {
			t.Errorf("%s: short of %q, want %q", case_.why, short, case_.short)
		}
	}
}

// What replaces the name has to still read as a name, or a censor that parses
// one finds nothing where it expected something and is no longer being told a
// harmless answer.
func TestTheDecoyKeepsTheShapeOfAName(t *testing.T) {
	segment := []byte(request)
	decoy, _, ok := decoyOf(segment, "www.example.com", "", false)
	if !ok {
		t.Fatal("no decoy was made for a segment carrying the name")
	}

	at := indexFold(decoy, "www.")
	if at >= 0 {
		t.Error("the name was left where a censor reads it")
	}
	if bytes.Count(decoy, []byte(".")) != bytes.Count(segment, []byte(".")) {
		t.Error("the dots of the name did not survive")
	}
	if !bytes.HasPrefix(decoy, []byte("GET / HTTP/1.1")) {
		t.Error("something outside the name was overwritten")
	}
}

// A name may be named instead of scrambled, for a box that passes what it
// recognises rather than blocking what it knows. Only one of the same length:
// a shorter one would need padding, and the padding is what would be read.
func TestADecoyCarriesTheNameItWasGivenWhenItFits(t *testing.T) {
	segment := []byte(request)

	decoy, _, ok := decoyOf(segment, "www.example.com", "www.wikipedia.co", false)
	if !ok {
		t.Fatal("no decoy was made")
	}
	if bytes.Contains(decoy, []byte("www.wikipedia.co")) {
		t.Error("a name of the wrong length was written in anyway")
	}

	decoy, _, ok = decoyOf(segment, "www.example.com", "www.wikipedia.o", false)
	if !ok {
		t.Fatal("no decoy was made")
	}
	if !bytes.Contains(decoy, []byte("www.wikipedia.o")) {
		t.Error("the name it was given is not the one a censor would read")
	}
	if len(decoy) != len(segment) {
		t.Errorf("the decoy is %d bytes against a segment of %d", len(decoy), len(segment))
	}
}

// Under ECH the name a flow was resolved by is encrypted, and the outer hello
// names the provider's front instead — the name the box reads. A position
// measured from the resolved name would find nothing and drop out.
func TestAHelloNamingAnotherServerIsCutAtTheNameItCarries(t *testing.T) {
	out := &recorder{}
	payload := realHello("cloudflare-ech.com", 32)
	plan := Stream{Split: markers(t, "midsld")}

	if _, err := plan.Apply(out, payload, "rutracker.org", PayloadTLS); err != nil {
		t.Fatal(err)
	}
	if len(out.calls) != 2 {
		t.Fatalf("went out in %d calls", len(out.calls))
	}
	want := bytes.Index(payload, []byte("cloudflare-ech.com")) + len("cloudflare-ech")/2
	if got := len(out.calls[0].payload); got != want {
		t.Errorf("the first segment is %d bytes, want %d", got, want)
	}
}

func TestADecoyHidesTheNameAHelloCarriesRatherThanTheResolvedOne(t *testing.T) {
	out := &recorder{}
	payload := realHello("cloudflare-ech.com", 32)
	plan := Stream{Split: markers(t, "-1"), Fake: true, FakeName: "www.google.com"}

	if _, err := plan.Apply(out, payload, "rutracker.org", PayloadTLS); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(out.stream(), payload) {
		t.Error("the far end would not receive the hello as written")
	}
	if bytes.Contains(out.read(), []byte("cloudflare-ech.com")) {
		t.Error("the censor still reads the outer name")
	}
}

// Cutting the handshake into records may put a record header inside the name,
// and a cut measured from the name afterwards still finds it.
func TestACutFromTheNameSurvivesARecordInsideIt(t *testing.T) {
	const name = "www.example.com"
	payload := hello(name)
	out := &recorder{}
	plan := Stream{Records: markers(t, "midsld"), Split: markers(t, "endhost")}

	_, short, err := plan.apply(out, payload, name, PayloadTLS)
	if err != nil {
		t.Fatal(err)
	}
	if short != ShortNone {
		t.Errorf("the plan fell short: %v", short)
	}
	if len(out.calls) != 2 {
		t.Fatalf("written in %d pieces, want the cut at the end of the name", len(out.calls))
	}
	if first := out.calls[0].payload; !bytes.HasSuffix(first, []byte(".com")) {
		t.Errorf("the first piece ends %q", first[len(first)-4:])
	}
}

// A set reaches the engine from a screen, a climb, a probe and an imported file
// alike, and a number none of them checked must not become a flood of decoys or
// a handshake that waits out the browser.
func TestTheNumbersOfASetAreBoundedWhereTheyAreUsed(t *testing.T) {
	stream := Stream{Hops: 1000, FakeHops: 300, FakeRepeats: 50, DelayMillis: 900}
	if hops := stream.hops(); hops != maxHops {
		t.Errorf("a hop limit of 1000 went out as %d", hops)
	}
	if hops := stream.fakeHops(); hops != maxHops {
		t.Errorf("a decoy hop limit of 300 went out as %d", hops)
	}
	if repeats := stream.fakeRepeats(); repeats != maxFakeRepeats {
		t.Errorf("fifty decoy repeats went out as %d", repeats)
	}
	if total := stream.pause(128) * 128; total > maxPauses {
		t.Errorf("128 pauses of 900 ms add up to %v", total)
	}
	if pause := stream.pause(1); pause != 900*time.Millisecond {
		t.Errorf("one pause within the bound became %v", pause)
	}

	fake := Fake{Repeats: 1_000_000, Hops: 999, Length: 1 << 20}
	if repeats := fake.repeats(); repeats != maxDatagramRepeats {
		t.Errorf("a million fake datagrams went out as %d", repeats)
	}
	if hops := fake.hops(); hops != maxHops {
		t.Errorf("a datagram hop limit of 999 went out as %d", hops)
	}
	if length := fake.length(nil); length != maxDatagramLength {
		t.Errorf("a fake of a megabyte went out %d bytes long", length)
	}
}
