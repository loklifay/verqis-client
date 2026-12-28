package dpi

import "encoding/binary"

// The shapes a datagram is known by from its bytes alone, as zapret2 knows
// them: what a fake waits for, and what a flow without a name is matched against.
const (
	ShapeQUIC    = "quic"
	ShapeSTUN    = "stun"
	ShapeDiscord = "discord"
)

const (
	quicVersion1 uint32 = 0x00000001
	quicVersion2 uint32 = 0x6b3343cf
)

// QUICInitialType answers the long header packet type of an Initial in a QUIC
// version, which version 2 renumbered, and false for a version not known.
func QUICInitialType(version uint32) (byte, bool) {
	switch version {
	case quicVersion1:
		return 0, true
	case quicVersion2:
		return 1, true
	default:
		return 0, false
	}
}

// IsQUICInitial answers from the header alone whether a datagram is a client
// Initial of a version we know. What refuses QUIC must not depend on the
// protection coming off: a packet nobody can open is still QUIC.
func IsQUICInitial(datagram []byte) bool {
	if len(datagram) < 7 || datagram[0]&0x80 == 0 || datagram[0]&0x40 == 0 {
		return false
	}
	initial, known := QUICInitialType(binary.BigEndian.Uint32(datagram[1:5]))
	return known && datagram[0]>>4&0x03 == initial
}

// IsSTUN is zapret2's IsStunMessage: the two most significant bits clear, a
// length that is a multiple of four and fits, and the magic cookie.
func IsSTUN(payload []byte) bool {
	return len(payload) >= 20 &&
		payload[0]&0xc0 == 0 &&
		payload[3]&0x03 == 0 &&
		binary.BigEndian.Uint32(payload[4:8]) == 0x2112a442 &&
		int(binary.BigEndian.Uint16(payload[2:4])) <= len(payload)-20
}

// IsDiscordIPDiscovery is zapret2's IsDiscordIpDiscoveryRequest: a fixed-size
// request whose address field is still unset.
func IsDiscordIPDiscovery(payload []byte) bool {
	if len(payload) != 74 || payload[0] != 0 || payload[1] != 1 || payload[2] != 0 || payload[3] != 70 {
		return false
	}
	for _, b := range payload[8:72] {
		if b != 0 {
			return false
		}
	}
	return true
}

// HasShape answers whether [payload] is of [shape], an empty shape is any.
func HasShape(shape string, payload []byte) bool {
	switch shape {
	case "":
		return true
	case ShapeQUIC:
		return IsQUICInitial(payload)
	case ShapeSTUN:
		return IsSTUN(payload)
	case ShapeDiscord:
		return IsDiscordIPDiscovery(payload)
	default:
		return false
	}
}
