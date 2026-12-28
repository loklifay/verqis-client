package dnswire

import (
	"encoding/binary"
	"time"

	"golang.org/x/net/dns/dnsmessage"
)

const (
	headerSize = 12

	// The type, class, TTL and data length behind the name of a record.
	recordSize = 10
)

// CapTTLs writes [limit] in place over every longer TTL of [response], as any cache on the way may.
// OPT keeps its field, which carries flags. An unreadable tail stays as it came.
func CapTTLs(response []byte, limit time.Duration) {
	if len(response) < headerSize {
		return
	}
	count := func(at int) int { return int(binary.BigEndian.Uint16(response[at:])) }
	offset := headerSize
	for range count(4) {
		offset = afterName(response, offset) + 4
	}
	longest := uint32(limit / time.Second)
	for range count(6) + count(8) + count(10) {
		offset = afterName(response, offset)
		if offset+recordSize > len(response) {
			return
		}
		record := response[offset:]
		if dnsmessage.Type(binary.BigEndian.Uint16(record)) != dnsmessage.TypeOPT && binary.BigEndian.Uint32(record[4:]) > longest {
			binary.BigEndian.PutUint32(record[4:], longest)
		}
		offset += recordSize + int(binary.BigEndian.Uint16(record[8:]))
	}
}

// afterName is where the name at [offset] ends, past the message for one that is cut short.
func afterName(message []byte, offset int) int {
	for offset < len(message) {
		length := int(message[offset])
		switch {
		case length == 0:
			return offset + 1
		case length >= 0xC0:
			return offset + 2
		}
		offset += 1 + length
	}
	return len(message)
}
