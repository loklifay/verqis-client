package dpi

import (
	"encoding/binary"
	"slices"
)

const (
	recordHandshake = 0x16
	recordHeader    = 5
)

// handshakeRecord is where one whole handshake record's payload lies in a
// stream.
type handshakeRecord struct{ start, end int }

// handshakeRecords reads the handshake records at the head of [stream]: the
// handshake bytes they carry as far as they have arrived, and the whole records
// among them.
func handshakeRecords(stream []byte) ([]byte, []handshakeRecord) {
	var handshake []byte
	var records []handshakeRecord
	for at := 0; len(stream)-at >= recordHeader && stream[at] == recordHandshake; {
		start := at + recordHeader
		end := start + int(binary.BigEndian.Uint16(stream[at+3:start]))
		if end > len(stream) {
			handshake = append(handshake, stream[start:]...)
			break
		}
		handshake = append(handshake, stream[start:end]...)
		records = append(records, handshakeRecord{start: start, end: end})
		at = end
	}
	return handshake, records
}

// HandshakeOf is the handshake the records at the head of [stream] carry, as
// far as it has arrived: a ClientHello may be spread over several.
func HandshakeOf(stream []byte) []byte {
	handshake, _ := handshakeRecords(stream)
	return handshake
}

// HandshakeEnd is where, in [stream], the whole record that completes the
// first handshake message ends, or false while that message has not arrived.
func HandshakeEnd(stream []byte) (int, bool) {
	handshake, records := handshakeRecords(stream)
	if len(handshake) < 4 {
		return 0, false
	}
	message := 4 + (int(handshake[1])<<16 | int(handshake[2])<<8 | int(handshake[3]))
	carried := 0
	for _, record := range records {
		carried += record.end - record.start
		if carried >= message {
			return record.end, true
		}
	}
	return 0, false
}

// splitRecords re-frames the handshake at the head of a stream into more TLS
// records cut at stream offsets, false for an incomplete first message. [added]
// are the offsets a new header went in front of.
func splitRecords(stream []byte, at []int) (framed []byte, added []int, ok bool) {
	if len(at) == 0 {
		return nil, nil, false
	}
	end, whole := HandshakeEnd(stream)
	if !whole {
		return nil, nil, false
	}
	handshake, records := handshakeRecords(stream[:end])

	inside := make([]int, 0, len(at)+len(records))
	carried := 0
	for _, record := range records {
		if carried > 0 {
			inside = append(inside, carried)
		}
		for _, position := range at {
			if position > record.start && position < record.end && !slices.Contains(added, position) {
				inside = append(inside, carried+position-record.start)
				added = append(added, position)
			}
		}
		carried += record.end - record.start
	}
	if len(added) == 0 {
		return nil, nil, false
	}
	slices.Sort(added)

	pieces := cut(handshake, inside)

	framed = make([]byte, 0, len(stream)+recordHeader*len(added))
	for _, piece := range pieces {
		header := [recordHeader]byte{recordHandshake, stream[1], stream[2]}
		binary.BigEndian.PutUint16(header[3:], uint16(len(piece)))
		framed = append(framed, header[:]...)
		framed = append(framed, piece...)
	}
	return append(framed, stream[end:]...), added, true
}

// shiftedBy is where [offset] into a stream lies once headers went in front of
// [added], sorted.
func shiftedBy(offset int, added []int) int {
	before, _ := slices.BinarySearch(added, offset+1)
	return offset + recordHeader*before
}
