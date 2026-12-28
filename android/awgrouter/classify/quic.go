package classify

import (
	"encoding/binary"

	"verqis.local/dpi"
	"verqis.local/netkit/quicinitial"
)

// The first client datagram is the Initial packet carrying the ClientHello. It
// can be held, read and replayed without terminating anything, unlike TCP. Its
// keys derive from the connection ID sent in the clear, so nothing secret is decrypted.
const (
	quicVersion1 uint32 = 0x00000001
	quicVersion2 uint32 = 0x6b3343cf

	maximumConnectionID = 20
	sampleLength        = 16

	// A larger ClientHello is not waited for, and the flow takes the default direction.
	defaultHandshakeLimit = 16 * 1024
)

// Version 2 renumbered the long header packet types and renamed the key labels.
type quicVersion struct {
	keys        quicinitial.Version
	initialType byte
}

func versionOf(number uint32) (quicVersion, bool) {
	initial, known := dpi.QUICInitialType(number)
	switch {
	case !known:
		return quicVersion{}, false
	case number == quicVersion1:
		return quicVersion{quicinitial.V1, initial}, true
	default:
		return quicVersion{quicinitial.V2, initial}, true
	}
}

// CryptoFragment is one piece of the handshake stream out of one datagram, placed by its offset.
type CryptoFragment struct {
	Offset uint64
	Data   []byte
}

// QUICCrypto removes the Initial protection of one client datagram and returns
// the handshake bytes it carries. False for anything that is not a client
// Initial of a known version.
func QUICCrypto(datagram []byte) ([]CryptoFragment, bool) {
	if !dpi.IsQUICInitial(datagram) {
		return nil, false
	}
	quic, _ := versionOf(binary.BigEndian.Uint32(datagram[1:5]))

	destination, cursor, ok := readConnectionID(datagram, 5)
	if !ok {
		return nil, false
	}
	if _, cursor, ok = readConnectionID(datagram, cursor); !ok {
		return nil, false
	}
	tokenLength, cursor, ok := readVarint(datagram, cursor)
	if !ok || tokenLength > uint64(len(datagram)-cursor) {
		return nil, false
	}
	cursor += int(tokenLength)

	length, cursor, ok := readVarint(datagram, cursor)
	if !ok || length < 20 || uint64(len(datagram)-cursor) < length {
		return nil, false
	}

	keys, err := initialKeys(quic, destination)
	if err != nil {
		return nil, false
	}
	payload, ok := keys.open(datagram, cursor, int(length))
	if !ok {
		return nil, false
	}
	return cryptoFrames(payload), true
}

func readConnectionID(datagram []byte, cursor int) ([]byte, int, bool) {
	if cursor >= len(datagram) {
		return nil, cursor, false
	}
	length := int(datagram[cursor])
	cursor++
	if length > maximumConnectionID || len(datagram)-cursor < length {
		return nil, cursor, false
	}
	return datagram[cursor : cursor+length], cursor + length, true
}

func readVarint(datagram []byte, cursor int) (uint64, int, bool) {
	if cursor >= len(datagram) {
		return 0, cursor, false
	}
	width := 1 << (datagram[cursor] >> 6)
	if len(datagram)-cursor < width {
		return 0, cursor, false
	}
	value := uint64(datagram[cursor] & 0x3f)
	for i := 1; i < width; i++ {
		value = value<<8 | uint64(datagram[cursor+i])
	}
	return value, cursor + width, true
}

type initialKeySet struct{ quicinitial.Keys }

func initialKeys(quic quicVersion, destination []byte) (initialKeySet, error) {
	keys, err := quicinitial.Client(quic.keys, destination)
	return initialKeySet{keys}, err
}

// open undoes header protection and the AEAD together, because the packet
// number the AEAD nonce needs is itself protected.
func (k initialKeySet) open(datagram []byte, numberOffset, length int) ([]byte, bool) {
	if len(datagram)-numberOffset < 4+sampleLength {
		return nil, false
	}
	sample := datagram[numberOffset+4 : numberOffset+4+sampleLength]
	mask := make([]byte, sampleLength)
	k.Header.Encrypt(mask, sample)

	header := make([]byte, numberOffset+4)
	copy(header, datagram[:numberOffset+4])
	header[0] ^= mask[0] & 0x0f
	numberLength := int(header[0]&0x03) + 1
	header = header[:numberOffset+numberLength]

	var packetNumber uint64
	for i := 0; i < numberLength; i++ {
		header[numberOffset+i] ^= mask[1+i]
		packetNumber = packetNumber<<8 | uint64(header[numberOffset+i])
	}

	nonce := make([]byte, len(k.IV))
	copy(nonce, k.IV)
	tail := len(nonce) - 8
	binary.BigEndian.PutUint64(
		nonce[tail:],
		binary.BigEndian.Uint64(nonce[tail:])^packetNumber,
	)

	start := numberOffset + numberLength
	end := numberOffset + length
	if end > len(datagram) || start >= end {
		return nil, false
	}
	plain, err := k.AEAD.Open(nil, nonce, datagram[start:end], header)
	if err != nil {
		return nil, false
	}
	return plain, true
}

// cryptoFrames walks the frames of an Initial payload. Only the types a client
// Initial carries are understood (a retransmission may ACK first), and any other ends the walk.
func cryptoFrames(payload []byte) []CryptoFragment {
	var fragments []CryptoFragment
	cursor := 0

	for cursor < len(payload) {
		switch payload[cursor] {
		case 0x00, 0x01: // PADDING, PING
			cursor++

		case 0x02, 0x03: // ACK, ACK with ECN counts
			next, ok := skipAck(payload, cursor+1, payload[cursor] == 0x03)
			if !ok {
				return fragments
			}
			cursor = next

		case 0x06: // CRYPTO
			offset, next, ok := readVarint(payload, cursor+1)
			if !ok {
				return fragments
			}
			length, next, ok := readVarint(payload, next)
			if !ok || uint64(len(payload)-next) < length {
				return fragments
			}
			// An empty fragment would stall the reassembly at its offset.
			if length > 0 {
				fragments = append(fragments, CryptoFragment{
					Offset: offset,
					Data:   payload[next : next+int(length)],
				})
			}
			cursor = next + int(length)

		default:
			return fragments
		}
	}
	return fragments
}

// skipAck steps over one ACK frame from its first field.
func skipAck(payload []byte, cursor int, counts bool) (int, bool) {
	// Largest acknowledged, delay, range count, first range.
	var ranges uint64
	for field := range 4 {
		value, next, ok := readVarint(payload, cursor)
		if !ok {
			return 0, false
		}
		if field == 2 {
			ranges = value
		}
		cursor = next
	}
	if ranges > uint64(len(payload)) {
		return 0, false
	}
	fields := 2 * int(ranges)
	if counts {
		fields += 3
	}
	for range fields {
		_, next, ok := readVarint(payload, cursor)
		if !ok {
			return 0, false
		}
		cursor = next
	}
	return cursor, true
}

// maxHandshakeRanges bounds the holes one connection's Initials may leave in
// the reassembly, as a real hello takes a handful of pieces.
const maxHandshakeRanges = 64

// Handshake reassembles the TLS handshake stream of one QUIC connection.
// Pieces are laid where their offsets say, overlaps and repeats included.
type Handshake struct {
	limit  int
	data   []byte
	ranges []handshakeRange
	// A piece past the limit was offered.
	overgrown bool
}

type handshakeRange struct{ start, end int }

func NewHandshake(limit int) *Handshake {
	return &Handshake{limit: limit}
}

// Feed takes one datagram and answers what is known so far. The second result
// is false when the datagram is not a client Initial at all.
func (h *Handshake) Feed(datagram []byte) (Sniffed, bool) {
	fragments, ok := QUICCrypto(datagram)
	if !ok {
		return Sniffed{}, false
	}
	for _, fragment := range fragments {
		h.put(fragment.Offset, fragment.Data)
	}
	if h.overgrown {
		return Sniffed{}, true
	}
	return parseHandshakeMessage(h.contiguous()), true
}

// put lays one piece into the stream. A piece reaching past the limit is
// refused before anything of it is copied.
func (h *Handshake) put(offset uint64, data []byte) {
	if len(data) == 0 {
		return
	}
	if offset > uint64(h.limit) || uint64(len(data)) > uint64(h.limit)-offset {
		h.overgrown = true
		return
	}
	start, end := int(offset), int(offset)+len(data)
	merged := h.merge(handshakeRange{start, end})
	if len(merged) > maxHandshakeRanges {
		return
	}
	if end > len(h.data) {
		h.data = append(h.data, make([]byte, end-len(h.data))...)
	}
	copy(h.data[start:end], data)
	h.ranges = merged
}

// merge answers the ranges held with [added] among them, joined where they
// touch or overlap.
func (h *Handshake) merge(added handshakeRange) []handshakeRange {
	merged := make([]handshakeRange, 0, len(h.ranges)+1)
	placed := false
	for _, held := range h.ranges {
		switch {
		case held.end < added.start:
			merged = append(merged, held)
		case added.end < held.start:
			if !placed {
				merged = append(merged, added)
				placed = true
			}
			merged = append(merged, held)
		default:
			added = handshakeRange{min(held.start, added.start), max(held.end, added.end)}
		}
	}
	if !placed {
		merged = append(merged, added)
	}
	return merged
}

// contiguous is the prefix of the stream that has no hole in it.
func (h *Handshake) contiguous() []byte {
	if len(h.ranges) == 0 || h.ranges[0].start != 0 {
		return nil
	}
	return h.data[:h.ranges[0].end]
}

// parseHandshakeMessage reads the ClientHello out of the handshake stream, which
// QUIC carries without the TLS record layer.
func parseHandshakeMessage(stream []byte) Sniffed {
	if len(stream) < 4 {
		return Sniffed{Incomplete: true}
	}
	if stream[0] != handshakeHello {
		return Sniffed{}
	}
	length := int(stream[1])<<16 | int(stream[2])<<8 | int(stream[3])
	if len(stream) < 4+length {
		return Sniffed{Incomplete: true}
	}
	return parseClientHello(stream[4 : 4+length])
}
