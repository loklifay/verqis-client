package classify

import (
	"encoding/binary"
	"testing"
	"time"
)

// buildInitial writes a client Initial, sharing key derivation with the code it
// tests. The published vectors prove the derivation, this only varies packets.
func buildInitial(t *testing.T, number uint32, connectionID []byte, offset uint64, crypto []byte) []byte {
	t.Helper()

	quic, known := versionOf(number)
	if !known {
		t.Fatalf("version %#x is not one this package knows", number)
	}
	keys, err := initialKeys(quic, connectionID)
	if err != nil {
		t.Fatal(err)
	}

	frame := []byte{0x06}
	frame = appendVarint(frame, offset)
	frame = appendVarint(frame, uint64(len(crypto)))
	frame = append(frame, crypto...)
	// The padding to the minimum datagram size is what the header protection sample is taken from.
	payload := append(frame, make([]byte, max(0, 1200-len(frame)-64))...)

	const numberLength = 4
	header := []byte{0xc0 | quic.initialType<<4 | (numberLength - 1)}
	header = binary.BigEndian.AppendUint32(header, number)
	header = append(header, byte(len(connectionID)))
	header = append(header, connectionID...)
	header = append(header, 0x00) // no source connection id
	header = append(header, 0x00) // no token
	header = appendVarint(header, uint64(numberLength+len(payload)+16))

	numberOffset := len(header)
	const packetNumber = 2
	header = binary.BigEndian.AppendUint32(header, packetNumber)

	nonce := make([]byte, len(keys.IV))
	copy(nonce, keys.IV)
	tail := len(nonce) - 8
	binary.BigEndian.PutUint64(
		nonce[tail:],
		binary.BigEndian.Uint64(nonce[tail:])^packetNumber,
	)
	packet := keys.AEAD.Seal(header, nonce, payload, header)

	sample := packet[numberOffset+4 : numberOffset+4+sampleLength]
	mask := make([]byte, sampleLength)
	keys.Header.Encrypt(mask, sample)
	packet[0] ^= mask[0] & 0x0f
	for index := range numberLength {
		packet[numberOffset+index] ^= mask[1+index]
	}
	return packet
}

// appendVarint writes the two-byte form, which covers every length these tests produce.
func appendVarint(buffer []byte, value uint64) []byte {
	if value < 64 {
		return append(buffer, byte(value))
	}
	return binary.BigEndian.AppendUint16(buffer, uint16(value)|0x4000)
}

func TestTheBuilderProducesAReadableInitial(t *testing.T) {
	hello := realClientHello(t)
	packet := buildInitial(t, quicVersion1, []byte{1, 2, 3, 4, 5, 6, 7, 8}, 0, hello)

	result, ok := NewHandshake(defaultHandshakeLimit).Feed(packet)
	if !ok || result.Name != "example.com" {
		t.Fatalf("result = %+v, %v", result, ok)
	}
}

func TestAHelloAcrossTwoInitialsIsHeldThenDecided(t *testing.T) {
	hello := realClientHello(t)
	split := len(hello) / 2
	connectionID := []byte{1, 2, 3, 4, 5, 6, 7, 8}
	handshake := NewHandshake(defaultHandshakeLimit)

	first, ok := handshake.Feed(buildInitial(t, quicVersion1, connectionID, 0, hello[:split]))
	if !ok || !first.Incomplete {
		t.Fatalf("the first packet = %+v, %v", first, ok)
	}

	second, ok := handshake.Feed(
		buildInitial(t, quicVersion1, connectionID, uint64(split), hello[split:]),
	)
	if !ok || second.Name != "example.com" {
		t.Fatalf("the second packet = %+v, %v", second, ok)
	}
}

func TestAnEmptyCryptoFrameNeitherHangsNorHidesTheHello(t *testing.T) {
	hello := realClientHello(t)
	connectionID := []byte{1, 2, 3, 4, 5, 6, 7, 8}
	handshake := NewHandshake(defaultHandshakeLimit)

	done := make(chan Sniffed, 1)
	go func() {
		handshake.Feed(buildInitial(t, quicVersion1, connectionID, 0, nil))
		result, _ := handshake.Feed(buildInitial(t, quicVersion1, connectionID, 0, hello))
		done <- result
	}()
	select {
	case result := <-done:
		if result.Name != "example.com" {
			t.Errorf("the hello after an empty frame = %+v", result)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("an empty CRYPTO frame hung the reassembly")
	}
}
