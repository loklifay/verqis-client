package socks5

import (
	"bytes"
	"errors"
	"net/netip"
	"testing"
)

func TestTheGreetingIsReadAndAnythingElseIsRefused(t *testing.T) {
	methods, err := ReadGreeting(bytes.NewReader([]byte{Version5, 2, 0x00, 0x02}))
	if err != nil {
		t.Fatalf("the greeting was refused: %v", err)
	}
	if len(methods) != 2 || methods[1] != MethodUserPassword {
		t.Errorf("methods = %v, want the pair that was sent", methods)
	}

	if _, err = ReadGreeting(bytes.NewReader([]byte{0x04, 1, 0x00})); err == nil {
		t.Error("a SOCKS4 greeting was accepted")
	}
	if _, err = ReadGreeting(bytes.NewReader([]byte{Version5, 0})); err == nil {
		t.Error("a greeting offering nothing was accepted")
	}
}

func TestTheCredentialsAreReadWhole(t *testing.T) {
	request := []byte{AuthVersion, 3, 'a', 'b', 'c', 4, 'p', 'a', 's', 's'}

	user, password, err := ReadCredentials(bytes.NewReader(request))
	if err != nil {
		t.Fatalf("the credentials were refused: %v", err)
	}
	if user != "abc" || password != "pass" {
		t.Errorf("credentials = %q/%q, want abc/pass", user, password)
	}
}

func TestARequestByNameKeepsTheName(t *testing.T) {
	request := []byte{Version5, CommandConnect, 0x00, addressName, 11}
	request = append(request, "example.com"...)
	request = append(request, 0x01, 0xBB)

	command, where, err := ReadRequest(bytes.NewReader(request))
	if err != nil {
		t.Fatalf("the request was refused: %v", err)
	}
	if command != CommandConnect {
		t.Errorf("command = %d, want connect", command)
	}
	if !where.Named() || where.Name != "example.com" || where.Port != 443 {
		t.Errorf("target = %v, want example.com:443", where)
	}
}

// A caller that spells an address in the name field is answered as though it
// had spelled it as an address: no rule about a name could ever match it, and
// resolving it would be asking the network to repeat it back.
func TestAnAddressSpelledAsANameIsAnAddress(t *testing.T) {
	request := []byte{Version5, CommandConnect, 0x00, addressName, 7}
	request = append(request, "1.1.1.1"...)
	request = append(request, 0x00, 0x35)

	_, where, err := ReadRequest(bytes.NewReader(request))
	if err != nil {
		t.Fatalf("the request was refused: %v", err)
	}
	if where.Named() {
		t.Fatalf("target = %v, want an address", where)
	}
	if where.Address != netip.MustParseAddr("1.1.1.1") {
		t.Errorf("address = %v, want 1.1.1.1", where.Address)
	}
}

func TestARequestOfAnUnknownAddressKindIsRefused(t *testing.T) {
	if _, _, err := ReadRequest(bytes.NewReader([]byte{Version5, CommandConnect, 0x00, 0x09})); err == nil {
		t.Error("an unknown address kind was accepted")
	}
}

func TestADatagramIsSplitIntoItsHeaderAndItsBody(t *testing.T) {
	datagram := []byte{0x00, 0x00, 0x00, addressIPv4, 10, 0, 0, 1, 0x00, 0x35}
	datagram = append(datagram, "payload"...)

	where, body, err := ParseDatagram(datagram)
	if err != nil {
		t.Fatalf("the datagram was refused: %v", err)
	}
	if where.Address != netip.MustParseAddr("10.0.0.1") || where.Port != 53 {
		t.Errorf("target = %v, want 10.0.0.1:53", where)
	}
	if string(body) != "payload" {
		t.Errorf("body = %q, want the payload", body)
	}
}

// Nothing that uses the port fragments, and holding the pieces of one would be
// a queue with nobody to bound it.
func TestAFragmentedDatagramIsRefused(t *testing.T) {
	datagram := []byte{0x00, 0x00, 0x01, addressIPv4, 10, 0, 0, 1, 0x00, 0x35}

	if _, _, err := ParseDatagram(datagram); err == nil {
		t.Error("a fragment was accepted")
	}
}

func TestAnAnswerCarriesTheAddressItCameFrom(t *testing.T) {
	encoded := EncodeDatagram(Target{
		Address: netip.MustParseAddr("10.0.0.1"),
		Port:    53,
	}, []byte("answer"))

	where, body, err := ParseDatagram(encoded)
	if err != nil {
		t.Fatalf("the answer could not be read back: %v", err)
	}
	if where.Address != netip.MustParseAddr("10.0.0.1") || where.Port != 53 || string(body) != "answer" {
		t.Errorf("round trip = %v/%q, want 10.0.0.1:53 and the answer", where, body)
	}
}

// Every prefix of a valid request is cut short somewhere, and none of them may
// be read as a request: the port would act on a target the caller never sent.
func TestNoTruncatedOrMalformedInputIsRead(t *testing.T) {
	named := append([]byte{Version5, CommandConnect, 0x00, addressName, 4}, "host"...)
	named = append(named, 0x00, 0x50)
	v6 := append([]byte{Version5, CommandConnect, 0x00, addressIPv6}, make([]byte, 16)...)
	v6 = append(v6, 0x01, 0xBB)
	for _, whole := range [][]byte{named, v6} {
		for cut := range len(whole) {
			if _, _, err := ReadRequest(bytes.NewReader(whole[:cut])); err == nil {
				t.Errorf("a request cut at %d of %d was read", cut, len(whole))
			}
		}
	}

	for _, malformed := range [][]byte{
		{0x04, CommandConnect, 0x00, addressIPv4, 1, 2, 3, 4, 0, 80},
		{Version5, CommandConnect, 0x00, addressName, 0, 0, 80},
	} {
		if _, _, err := ReadRequest(bytes.NewReader(malformed)); err == nil {
			t.Errorf("% x was read as a request", malformed)
		}
	}
	if _, _, err := ReadCredentials(bytes.NewReader([]byte{0x05, 1, 'a', 1, 'b'})); err == nil {
		t.Error("credentials of another version were read")
	}
	if _, _, err := ParseDatagram([]byte{0x00, 0x00, 0x00, addressIPv4, 10, 0}); err == nil {
		t.Error("a datagram cut inside its address was read")
	}
}

func TestAReplyWithNothingToPointAtCarriesTheZeroAddress(t *testing.T) {
	var written bytes.Buffer
	if err := WriteReply(&written, ReplyNotAllowed, netip.AddrPort{}); err != nil {
		t.Fatal(err)
	}
	want := []byte{Version5, ReplyNotAllowed, 0x00, addressIPv4, 0, 0, 0, 0, 0, 0}
	if !bytes.Equal(written.Bytes(), want) {
		t.Errorf("reply = % x, want % x", written.Bytes(), want)
	}

	written.Reset()
	bound := netip.MustParseAddrPort("[fd00::1]:1080")
	if err := WriteReply(&written, ReplySucceeded, bound); err != nil {
		t.Fatal(err)
	}
	if written.Len() != 3+1+16+2 || written.Bytes()[3] != addressIPv6 {
		t.Errorf("reply for %v = % x, want an IPv6 address", bound, written.Bytes())
	}
}

func TestAnAnswerPrefixedInPlaceIsTheAnswerEncoded(t *testing.T) {
	for _, from := range []netip.AddrPort{
		netip.MustParseAddrPort("198.51.100.7:443"),
		netip.MustParseAddrPort("[::ffff:198.51.100.7]:443"),
		netip.MustParseAddrPort("[2001:db8::7]:8443"),
	} {
		t.Run(from.String(), func(t *testing.T) {
			body := []byte("an answer")
			buffer := make([]byte, DatagramHeadroom+64)
			copy(buffer[DatagramHeadroom:], body)

			got := PrefixDatagram(buffer, from, len(body))

			want := EncodeDatagram(Target{Address: from.Addr().Unmap(), Port: from.Port()}, body)
			if !bytes.Equal(got, want) {
				t.Errorf("datagram = %x, want %x", got, want)
			}
		})
	}
}

// The buffer is read into again for the next answer: one from an IPv6 address
// after one from IPv4 leaves nothing of the first behind.
func TestTheNextAnswerInTheSameBufferIsWhole(t *testing.T) {
	buffer := make([]byte, DatagramHeadroom+64)
	copy(buffer[DatagramHeadroom:], "first")
	PrefixDatagram(buffer, netip.MustParseAddrPort("198.51.100.7:53"), len("first"))

	copy(buffer[DatagramHeadroom:], "second")
	got := PrefixDatagram(buffer, netip.MustParseAddrPort("[2001:db8::7]:53"), len("second"))

	where, body, err := ParseDatagram(got)
	if err != nil || where.Address != netip.MustParseAddr("2001:db8::7") || where.Port != 53 || string(body) != "second" {
		t.Errorf("parsed %v %q %v, want the second answer whole", where, body, err)
	}
}

func BenchmarkAnAnswerEncodedByCopy(b *testing.B) {
	body := make([]byte, 1200)
	from := Target{Address: netip.MustParseAddr("198.51.100.7"), Port: 443}
	b.ReportAllocs()
	for range b.N {
		_ = EncodeDatagram(from, body)
	}
}

func BenchmarkAnAnswerPrefixedInPlace(b *testing.B) {
	buffer := make([]byte, DatagramHeadroom+1200)
	from := netip.MustParseAddrPort("198.51.100.7:443")
	b.ReportAllocs()
	for range b.N {
		_ = PrefixDatagram(buffer, from, 1200)
	}
}

func TestADatagramAppendedAfterBytesIsTheDatagramEncoded(t *testing.T) {
	for name, from := range map[string]Target{
		"v4":   {Address: netip.MustParseAddr("203.0.113.7"), Port: 51820},
		"v6":   {Address: netip.MustParseAddr("2001:db8::1"), Port: 443},
		"name": {Name: "example.org", Port: 80},
		"none": {},
	} {
		t.Run(name, func(t *testing.T) {
			body := []byte("payload")
			want := EncodeDatagram(from, body)

			got := AppendDatagram([]byte("kept"), from, body)

			if !bytes.Equal(got, append([]byte("kept"), want...)) {
				t.Errorf("appended %x, want kept and then %x", got, want)
			}
			if !bytes.HasSuffix(want, body) || !bytes.HasPrefix(want, []byte{0, 0, 0}) {
				t.Errorf("encoded %x is not a header and its body", want)
			}
		})
	}
	want := []byte{0, 0, 0, addressIPv4, 203, 0, 113, 7, 0xca, 0x6c, 'x'}
	got := EncodeDatagram(Target{Address: netip.MustParseAddr("203.0.113.7"), Port: 51820}, []byte("x"))
	if !bytes.Equal(got, want) {
		t.Errorf("encoded %x, want %x", got, want)
	}
}

func BenchmarkParseDatagram(b *testing.B) {
	body := make([]byte, 1200)
	for name, from := range map[string]Target{
		"v4":   {Address: netip.MustParseAddr("203.0.113.7"), Port: 51820},
		"v6":   {Address: netip.MustParseAddr("2001:db8::1"), Port: 443},
		"name": {Name: "example.org", Port: 80},
	} {
		datagram := EncodeDatagram(from, body)
		b.Run(name, func(b *testing.B) {
			b.ReportAllocs()
			for b.Loop() {
				if _, _, err := ParseDatagram(datagram); err != nil {
					b.Fatal(err)
				}
			}
		})
	}
}

// streamedDatagram reads a datagram through [readAddress], as every kind was read before numbers were read in place.
func streamedDatagram(payload []byte) (Target, []byte, error) {
	if len(payload) < 4 || payload[2] != 0 {
		return Target{}, nil, ErrMalformed
	}
	reader := &countingReader{payload: payload[4:]}
	where, err := readAddress(reader, payload[3])
	if err != nil {
		return Target{}, nil, err
	}
	return where, payload[4+reader.read:], nil
}

func TestADatagramIsReadAsTheStreamedReadReadsItAtEveryLength(t *testing.T) {
	body := []byte("body")
	for name, from := range map[string]Target{
		"v4":     {Address: netip.MustParseAddr("203.0.113.7"), Port: 51820},
		"v6":     {Address: netip.MustParseAddr("2001:db8::1"), Port: 443},
		"mapped": {Address: netip.MustParseAddr("::ffff:203.0.113.7"), Port: 53},
		"name":   {Name: "example.org", Port: 80},
	} {
		t.Run(name, func(t *testing.T) {
			whole := EncodeDatagram(from, body)
			if from.Address.Is4In6() {
				whole = append([]byte{0, 0, 0, addressIPv6}, append(from.Address.AsSlice(), 0, 53)...)
				whole = append(whole, body...)
			}
			for cut := 0; cut <= len(whole); cut++ {
				got, gotBody, gotErr := ParseDatagram(whole[:cut])
				want, wantBody, wantErr := streamedDatagram(whole[:cut])
				if got != want || !bytes.Equal(gotBody, wantBody) || !errors.Is(gotErr, wantErr) {
					t.Errorf("cut at %d: %v %q %v, want %v %q %v", cut, got, gotBody, gotErr, want, wantBody, wantErr)
				}
			}
			fragment := append([]byte(nil), whole...)
			fragment[2] = 1
			if _, _, err := ParseDatagram(fragment); err == nil {
				t.Error("a fragment was read")
			}
		})
	}
}
