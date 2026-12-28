package dpiprobe

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/binary"
	"errors"
	"net"
	"sync"
	"testing"
	"time"

	"verqis.local/netkit/quicinitial"
)

func TestTheInitialCarriesTheNameAndIsLongEnough(t *testing.T) {
	datagram, source, err := buildInitial("www.example.com", QUICv1, rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	if len(datagram) < minimumDatagram {
		t.Errorf("the datagram is %d bytes, under %d", len(datagram), minimumDatagram)
	}
	destination := datagram[6 : 6+datagram[5]]
	if got := datagram[7+len(destination) : 7+len(destination)+len(source)]; !bytes.Equal(got, source) {
		t.Errorf("the source connection ID is %x, want %x", got, source)
	}

	plain := openInitial(t, datagram, destination)
	if !bytes.Contains(plain, []byte("www.example.com")) {
		t.Error("the decrypted Initial does not name the host")
	}
	if !bytes.Contains(plain, []byte{0x02, 'h', '3'}) {
		t.Error("the decrypted Initial does not offer h3")
	}
	if plain[0] != 0x06 {
		t.Errorf("the payload opens with frame %#x, want CRYPTO", plain[0])
	}
}

func TestAnAnswerToTheInitialIsAPass(t *testing.T) {
	connection := serveQUIC(t, func(datagram []byte) []byte {
		source := datagram[7+datagram[5] : 7+int(datagram[5])+int(datagram[6+datagram[5]])]
		reply := []byte{0xc0, 0, 0, 0, 1, byte(len(source))}
		return append(reply, source...)
	})
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()

	reply, err := TryQUIC(ctx, connection, "www.example.com", QUICv1)
	if err != nil {
		t.Errorf("an answered Initial failed: %v", err)
	}
	if reply.Answer != AnsweredInitial {
		t.Errorf("the answer reads as %q, want %q", reply.Answer, AnsweredInitial)
	}
}

// Any first packet proves the Initial reached the server, and its kind says what
// HTTP/3 there may do. Version 2 numbers its packet types differently.
func TestTheKindOfAnAnswerIsRead(t *testing.T) {
	for label, test := range map[string]struct {
		version QUICVersion
		first   byte
		number  uint32
		want    QUICAnswer
	}{
		"a v1 handshake":        {QUICv1, 0xc0, 1, AnsweredInitial},
		"a v1 retry":            {QUICv1, 0xf0, 1, AnsweredRetry},
		"a version negotiation": {QUICv1, 0x80, 0, AnsweredNegotiation},
		"a v2 handshake":        {QUICv2, 0xd0, 0x6b3343cf, AnsweredInitial},
		"a v2 retry":            {QUICv2, 0xc0, 0x6b3343cf, AnsweredRetry},
	} {
		t.Run(label, func(t *testing.T) {
			connection := serveQUIC(t, func(datagram []byte) []byte {
				if got := binary.BigEndian.Uint32(datagram[1:]); got != test.version.number {
					t.Errorf("the Initial is version %#x, want %#x", got, test.version.number)
				}
				source := datagram[7+datagram[5] : 7+int(datagram[5])+int(datagram[6+datagram[5]])]
				reply := binary.BigEndian.AppendUint32([]byte{test.first}, test.number)
				reply = append(reply, byte(len(source)))
				return append(reply, source...)
			})
			ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
			defer cancel()

			reply, err := TryQUIC(ctx, connection, "www.example.com", test.version)
			if err != nil {
				t.Fatal(err)
			}
			if reply.Answer != test.want {
				t.Errorf("the answer reads as %q, want %q", reply.Answer, test.want)
			}
		})
	}
}

// The prelude goes before every Initial, its version reserved and fresh, and a
// version negotiation answering it is not an answer to the Initial.
func TestAPreludeGoesBeforeEveryInitialAndItsAnswerIsNotOne(t *testing.T) {
	var mutex sync.Mutex
	var versions []uint32
	connection := serveQUIC(t, func(datagram []byte) []byte {
		version := binary.BigEndian.Uint32(datagram[1:])
		mutex.Lock()
		versions = append(versions, version)
		mutex.Unlock()
		source := datagram[7+datagram[5] : 7+int(datagram[5])+int(datagram[6+datagram[5]])]
		reply := []byte{0x80, 0, 0, 0, 0, byte(len(source))}
		if version == QUICv1.number {
			return nil
		}
		return append(reply, source...)
	})
	ctx, cancel := context.WithTimeout(context.Background(), 1500*time.Millisecond)
	defer cancel()

	if _, err := TryQUICAfterPrelude(ctx, connection, "www.example.com"); !errors.Is(err, ErrSilenced) {
		t.Fatalf("an Initial answered only through its prelude read as %v", err)
	}
	mutex.Lock()
	defer mutex.Unlock()
	if len(versions) < 4 {
		t.Fatalf("the server saw %d datagrams, want a prelude and an Initial twice", len(versions))
	}
	for index, version := range versions[:4] {
		reserved := version&0x0f0f0f0f == 0x0a0a0a0a
		if wantPrelude := index%2 == 0; reserved != wantPrelude || (!reserved && version != QUICv1.number) {
			t.Errorf("datagram %d is version %#x", index, version)
		}
	}
}

func TestSilenceAndStrayDatagramsAreSilenced(t *testing.T) {
	for label, answer := range map[string]func([]byte) []byte{
		"silence": func([]byte) []byte { return nil },
		"stray":   func([]byte) []byte { return []byte{0xc0, 0, 0, 0, 1, 8, 1, 2, 3, 4, 5, 6, 7, 8} },
		"short":   func([]byte) []byte { return []byte{0x40, 1, 2, 3} },
	} {
		connection := serveQUIC(t, answer)
		ctx, cancel := context.WithTimeout(context.Background(), 1500*time.Millisecond)
		_, err := TryQUIC(ctx, connection, "www.example.com", QUICv1)
		cancel()
		if !errors.Is(err, ErrSilenced) {
			t.Errorf("%s: %v, want silenced", label, err)
		}
	}
}

// serveQUIC answers each datagram with [answer]'s reply, or nothing for nil.
func serveQUIC(t *testing.T, answer func([]byte) []byte) net.Conn {
	t.Helper()
	server, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = server.Close() })
	go func() {
		buffer := make([]byte, 2048)
		for {
			count, from, err := server.ReadFrom(buffer)
			if err != nil {
				return
			}
			if reply := answer(buffer[:count]); reply != nil {
				_, _ = server.WriteTo(reply, from)
			}
		}
	}()
	connection, err := net.Dial("udp", server.LocalAddr().String())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = connection.Close() })
	return connection
}

func openInitial(t *testing.T, datagram, destination []byte) []byte {
	t.Helper()
	keys, err := quicinitial.Client(quicinitial.V1, destination)
	if err != nil {
		t.Fatal(err)
	}
	numberOffset := 7 + len(destination) + int(datagram[6+len(destination)]) + 1 + 2
	mask := make([]byte, sampleLength)
	keys.Header.Encrypt(mask, datagram[numberOffset+4:numberOffset+4+sampleLength])
	header := append([]byte(nil), datagram[:numberOffset+packetNumberLength]...)
	header[0] ^= mask[0] & 0x0f
	for index := range packetNumberLength {
		header[numberOffset+index] ^= mask[1+index]
	}
	if number := binary.BigEndian.Uint32(header[numberOffset:]); number != 0 {
		t.Fatalf("packet number %d", number)
	}
	nonce := append([]byte(nil), keys.IV...)
	plain, err := keys.AEAD.Open(nil, nonce, datagram[numberOffset+packetNumberLength:], header)
	if err != nil {
		t.Fatalf("the Initial does not open: %v", err)
	}
	return plain
}
