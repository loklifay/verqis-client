package dpi

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/binary"
	"io"
	"net"
	"testing"
	"time"

	"verqis.local/dpiprobe"
)

// realHello builds a ClientHello with a server name and a padding extension of
// the given body length, structured enough to be taken apart and put back
// together — which the stand-in [hello] of the stream tests is not.
func realHello(name string, paddingBody int) []byte {
	return realHelloWithSession(name, paddingBody, nil)
}

func realHelloWithSession(name string, paddingBody int, sessionID []byte) []byte {
	sni := buildSNI(name)
	var extensions []byte
	extensions = binary.BigEndian.AppendUint16(extensions, tlsServerName)
	extensions = binary.BigEndian.AppendUint16(extensions, uint16(len(sni)))
	extensions = append(extensions, sni...)
	if paddingBody >= 0 {
		extensions = binary.BigEndian.AppendUint16(extensions, tlsPadding)
		extensions = binary.BigEndian.AppendUint16(extensions, uint16(paddingBody))
		extensions = append(extensions, make([]byte, paddingBody)...)
	}

	body := make([]byte, 34)
	body[0], body[1] = 0x03, 0x03
	body = appendVector(body, 1, sessionID)
	body = append(body, 0x00, 0x02, 0x13, 0x01) // one cipher suite
	body = append(body, 0x01, 0x00)             // one compression method
	body = binary.BigEndian.AppendUint16(body, uint16(len(extensions)))
	body = append(body, extensions...)

	handshake := []byte{handshakeClientHello, byte(len(body) >> 16), byte(len(body) >> 8), byte(len(body))}
	handshake = append(handshake, body...)
	record := []byte{recordHandshake, 0x03, 0x01}
	record = binary.BigEndian.AppendUint16(record, uint16(len(handshake)))
	return append(record, handshake...)
}

func hostOf(t *testing.T, hello []byte) string {
	parsed, ok := parseClientHello(hello)
	if !ok {
		t.Fatal("the rebuilt handshake does not parse")
	}
	sni := parsed.find(tlsServerName)
	if sni == nil {
		t.Fatal("the rebuilt handshake carries no server name")
	}
	host, ok := hostInSNI(sni.value)
	if !ok {
		t.Fatal("the server name of the rebuilt handshake does not parse")
	}
	return host
}

// A name of a different length is carried by rebuilding the handshake, with the
// difference taken from the padding extension, so the record keeps its length.
func TestARebuiltDecoyCarriesANameOfAnyLengthAtTheSameLength(t *testing.T) {
	original := realHello("blocked.example.com", 64)

	for _, chosen := range []string{"a.co", "www.google.com", "a-considerably-longer-name.example.org"} {
		decoy, aligned, ok := decoyOf(original, "blocked.example.com", chosen, false)
		if !ok {
			t.Fatalf("no decoy was built for %q", chosen)
		}
		if aligned {
			t.Errorf("a rebuilt decoy for %q reported itself byte-aligned", chosen)
		}
		if len(decoy) != len(original) {
			t.Errorf("the decoy for %q is %d bytes against %d", chosen, len(decoy), len(original))
		}
		if got := hostOf(t, decoy); got != chosen {
			t.Errorf("the censor would read %q, not the name it was given %q", got, chosen)
		}
		if bytes.Contains(decoy, []byte("blocked.example.com")) {
			t.Errorf("the real name survived the decoy for %q", chosen)
		}
	}
}

// Randomising the decoy fills the random afresh and keeps the length.
func TestARandomisedDecoyHidesTheNameAndChangesTheRandom(t *testing.T) {
	original := realHello("example.com", 40)

	decoy, _, ok := decoyOf(original, "example.com", "", true)
	if !ok {
		t.Fatal("no decoy was built")
	}
	if len(decoy) != len(original) {
		t.Errorf("the decoy is %d bytes against %d", len(decoy), len(original))
	}
	if got := hostOf(t, decoy); got == "example.com" {
		t.Error("the real name survived the decoy")
	}
	if bytes.Equal(decoy[11:43], original[11:43]) {
		t.Error("the random was not filled afresh")
	}
}

// The server echoes the session id it received, so randomising the decoy must leave the payload's own
// untouched. Otherwise every handshake fails with "server did not echo the legacy session ID".
func TestRandomisingTheDecoyLeavesThePayloadAlone(t *testing.T) {
	original := realHelloWithSession("example.com", 40, bytes.Repeat([]byte{0x5a}, 32))
	payload := append([]byte(nil), original...)

	decoy, _, ok := decoyOf(payload, "example.com", "", true)
	if !ok {
		t.Fatal("no decoy was built")
	}
	if !bytes.Equal(payload, original) {
		t.Error("building the decoy rewrote the handshake the server receives")
	}
	if bytes.Equal(decoy[44:76], original[44:76]) {
		t.Error("the session id of the decoy was not filled afresh")
	}
}

// When padding cannot make up the difference, the rebuild is refused and the
// name is scrambled in place, so the real name is still hidden.
func TestALongerNameWithoutPaddingRoomFallsBackToScrambling(t *testing.T) {
	original := realHello("example.com", -1) // no padding extension

	decoy, aligned, ok := decoyOf(original, "example.com", "a-much-longer-name.org", false)
	if !ok {
		t.Fatal("no decoy was built")
	}
	if !aligned {
		t.Error("the fallback decoy is not byte-aligned with the payload")
	}
	if len(decoy) != len(original) {
		t.Errorf("the decoy is %d bytes against %d", len(decoy), len(original))
	}
	if bytes.Contains(decoy, []byte("example.com")) {
		t.Error("the real name survived")
	}
	if bytes.Contains(decoy, []byte("a-much-longer-name.org")) {
		t.Error("a name that did not fit was written in anyway")
	}
}

// chromeHello is the first record the probe's browser hello writes for [name].
func chromeHello(t *testing.T, name string) []byte {
	client, server := net.Pipe()
	defer server.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	go func() {
		defer client.Close()
		_, _ = dpiprobe.HandshakeAsBrowser(ctx, client, &tls.Config{ServerName: name})
	}()
	_ = server.SetDeadline(time.Now().Add(5 * time.Second))
	header := make([]byte, recordHeader)
	if _, err := io.ReadFull(server, header); err != nil {
		t.Fatal(err)
	}
	record := make([]byte, binary.BigEndian.Uint16(header[3:]))
	if _, err := io.ReadFull(server, record); err != nil {
		t.Fatal(err)
	}
	return append(header, record...)
}

// A hello with a post-quantum key share is too long to be padded, so a longer
// decoy name is paid for with an extension a box does not read.
func TestALongerDecoyNameFitsABrowserHelloWithoutPadding(t *testing.T) {
	original := chromeHello(t, "rutracker.org")
	parsed, ok := parseClientHello(original)
	if !ok {
		t.Fatal("the browser hello does not parse")
	}
	if parsed.find(tlsPadding) != nil {
		t.Fatal("the browser hello carries padding, so it proves nothing here")
	}

	for _, chosen := range []string{"www.google.com", "a-considerably-longer-name.example.org"} {
		decoy, aligned, ok := decoyOf(original, "rutracker.org", chosen, false)
		if !ok || aligned {
			t.Fatalf("%q: built %v, aligned %v; want a rebuilt decoy", chosen, ok, aligned)
		}
		if len(decoy) != len(original) {
			t.Errorf("the decoy for %q is %d bytes against %d", chosen, len(decoy), len(original))
		}
		if got := hostOf(t, decoy); got != chosen {
			t.Errorf("the censor would read %q, not %q", got, chosen)
		}
	}
}

// The whole of the rebuilt technique through the strategy: a censor reads the
// named handshake, and the server assembles exactly what the application wrote.
func TestARebuiltDecoyGoesOutThroughAStrategyAndIsRetransmittedAway(t *testing.T) {
	original := realHello("blocked.example.com", 80)
	out := &recorder{}
	plan := Stream{Split: markers(t, "-1"), Fake: true, FakeName: "www.google.com"}

	count, err := plan.Apply(out, original, "blocked.example.com", PayloadTLS)
	if err != nil {
		t.Fatal(err)
	}
	if count != len(original) {
		t.Errorf("reported %d bytes of a %d byte payload", count, len(original))
	}
	if !bytes.Equal(out.stream(), original) {
		t.Error("the server would not assemble the original handshake")
	}
	if len(out.calls) == 0 || out.calls[0].decoy == nil {
		t.Fatal("the front segment did not go out as a decoy")
	}
	if !bytes.Contains(out.calls[0].decoy, []byte("www.google.com")) {
		t.Error("the decoy does not carry the name it was given")
	}
	if bytes.Contains(out.read(), []byte("blocked.example.com")) {
		t.Error("the censor still reads the real name")
	}
}

// A rebuilt decoy stands in for the front piece only, so a set that also sends
// out of order cuts that piece where the decoy's name ends.
func TestAWholeDecoyNameLeavesRoomForDisorderAfterIt(t *testing.T) {
	for _, name := range []string{"rutracker.org", "blocked.example.com"} {
		original := realHello(name, 80)
		out := &recorder{}
		plan := Stream{
			Split:    markers(t, "host+14", "-1"),
			Fake:     true,
			FakeName: "www.google.com",
			Disorder: true,
		}

		if _, err := plan.Apply(out, original, name, PayloadTLS); err != nil {
			t.Fatal(err)
		}
		if !bytes.Equal(out.stream(), original) {
			t.Errorf("%s: the server would not assemble the original handshake", name)
		}
		if len(out.calls) != 3 {
			t.Fatalf("%s: %d writes, wanted a decoy, a sacrificed piece and the last", name, len(out.calls))
		}
		if !bytes.Contains(out.calls[0].decoy, []byte("www.google.com")) {
			t.Errorf("%s: the decoy carries only part of the whitelisted name", name)
		}
		if out.calls[1].decoy != nil || out.calls[1].hops == 0 {
			t.Errorf("%s: the piece after the decoy did not go out of order", name)
		}
	}
}

// A decoy under a whitelisted name is rebuilt before the cut into records and
// cut at the same offsets, as rebuilding reframed bytes reads two records as none.
func TestADecoyBehindTwoRecordsKeepsItsName(t *testing.T) {
	name := "blocked.example.com"
	original := realHello(name, 80)
	out := &recorder{}
	plan := Stream{
		Split:    markers(t, "-1"),
		Records:  markers(t, "midsld"),
		Fake:     true,
		FakeName: "www.google.com",
	}

	if _, err := plan.Apply(out, original, name, PayloadTLS); err != nil {
		t.Fatal(err)
	}
	if len(out.calls) == 0 || out.calls[0].decoy == nil {
		t.Fatal("the front segment did not go out as a decoy")
	}
	if !bytes.Contains(unframed(t, out.calls[0].decoy), []byte("www.google.com")) {
		t.Error("the decoy lost the whitelisted name")
	}
	if !bytes.Equal(unframed(t, out.stream()), unframed(t, original)) {
		t.Error("the server would not assemble the original handshake")
	}
	if bytes.Contains(unframed(t, out.read()), []byte(name)) {
		t.Error("the censor still reads the real name")
	}
}

// A record cut that adds no header must not move where the name is taken to lie.
func TestRecordCutsThatAddNoHeaderKeepTheDecoy(t *testing.T) {
	name := "blocked.example.com"
	original := realHello(name, 80)
	for _, records := range [][]string{
		{"host"},
		{"host", "host"},
		{"1", "host"},
		{"10", "host"},
		{"10", "20", "host", "host"},
	} {
		out := &recorder{}
		plan := Stream{
			Split:   markers(t, "endhost", "-1"),
			Records: markers(t, records...),
			Fake:    true,
		}

		if _, err := plan.Apply(out, original, name, PayloadTLS); err != nil {
			t.Fatal(err)
		}
		decoys := 0
		for _, made := range out.calls {
			if made.decoy != nil {
				decoys++
			}
		}
		if decoys != 1 {
			t.Errorf("%v: %d segments went out as a decoy, want 1", records, decoys)
		}
		if !bytes.Equal(unframed(t, out.stream()), unframed(t, original)) {
			t.Errorf("%v: the server would not assemble the original handshake", records)
		}
		if bytes.Contains(out.read(), []byte(name)) {
			t.Errorf("%v: the censor still reads the real name", records)
		}
	}
}

// unframed is the handshake the records carry, headers taken out, and whatever
// follows a truncated last record as it is.
func unframed(t *testing.T, stream []byte) []byte {
	t.Helper()
	var out []byte
	for len(stream) >= recordHeader {
		length := int(binary.BigEndian.Uint16(stream[3:recordHeader]))
		end := min(recordHeader+length, len(stream))
		out = append(out, stream[recordHeader:end]...)
		stream = stream[end:]
	}
	return append(out, stream...)
}
