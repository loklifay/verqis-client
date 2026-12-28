package telegram

import (
	"crypto/cipher"
	"encoding/binary"
	"errors"
)

var errPacketTooLong = errors.New("the client declared a packet past the limit")

// splitter cuts the re-obfuscated stream into individual MTProto transport packets, so each leaves as its own
// WebSocket frame, as the endpoint reads only the first packet of a frame and drops the rest. Lengths are read from
// the plaintext by a decryptor of its own, with the datacenter side's keys.
type splitter struct {
	tag        [4]byte
	decrypt    cipher.Stream
	cipherText []byte
	plainText  []byte
	parts      [][]byte
	taken      int
	disabled   bool
}

func newSplitter(tag [4]byte, relayHeader []byte) (*splitter, error) {
	decrypt, err := newStream(relayHeader[keyOffset:keyOffset+keyLen], relayHeader[keyOffset+keyLen:keyIVEnd])
	if err != nil {
		return nil, err
	}
	advancePastHeader(decrypt)
	return &splitter{tag: tag, decrypt: decrypt}, nil
}

// split appends a chunk of the re-obfuscated stream and answers the whole packets it completes, valid until the next
// call, holding the rest. A packet declared past [maxMessage] is an error beside the packets before it.
func (s *splitter) split(chunk []byte) ([][]byte, error) {
	if len(chunk) == 0 {
		return nil, nil
	}
	s.release()
	if s.disabled {
		s.parts = append(s.parts, chunk)
		return s.parts, nil
	}

	s.cipherText = append(s.cipherText, chunk...)
	held := len(s.plainText)
	s.plainText = append(s.plainText, chunk...)
	s.decrypt.XORKeyStream(s.plainText[held:], s.plainText[held:])

	offset := 0
	for offset < len(s.cipherText) {
		length, ok := s.packetLength(offset)
		if !ok {
			break
		}
		if length > maxMessage {
			s.taken = offset
			return s.parts, errPacketTooLong
		}
		if length <= 0 {
			// A length nothing here understands: stop framing and let the rest through whole.
			s.parts = append(s.parts, s.cipherText[offset:])
			offset = len(s.cipherText)
			s.disabled = true
			break
		}
		s.parts = append(s.parts, s.cipherText[offset:offset+length])
		offset += length
	}
	s.taken = offset
	return s.parts, nil
}

func (s *splitter) release() {
	s.parts = s.parts[:0]
	if s.taken == 0 {
		return
	}
	if s.taken == len(s.cipherText) {
		s.cipherText, s.plainText = reusable(s.cipherText), reusable(s.plainText)
	} else {
		s.cipherText = s.cipherText[:copy(s.cipherText, s.cipherText[s.taken:])]
		s.plainText = s.plainText[:copy(s.plainText, s.plainText[s.taken:])]
	}
	s.taken = 0
}

// flush returns whatever is left when the stream ends, so a trailing partial
// packet is not dropped.
func (s *splitter) flush() []byte {
	s.release()
	tail := s.cipherText
	s.cipherText, s.plainText = nil, nil
	return tail
}

// packetLength answers the length of the packet at [offset] in the plaintext, or
// false when not enough has arrived to tell. Zero is a length that cannot be one,
// which disables framing, and one past [maxMessage] is answered at once.
func (s *splitter) packetLength(offset int) (int, bool) {
	available := len(s.plainText) - offset
	if available <= 0 {
		return 0, false
	}
	if s.tag == tagAbridged {
		return s.abridgedLength(offset, available)
	}
	// Intermediate and padded both prefix a four-byte little-endian length.
	if available < 4 {
		return 0, false
	}
	payload := int(binary.LittleEndian.Uint32(s.plainText[offset:offset+4]) & 0x7fffffff)
	if payload <= 0 {
		return 0, true
	}
	// Bounded first, as the sum would overflow the int of a 32-bit device.
	packet := 4 + min(payload, maxMessage)
	if available < packet && packet <= maxMessage {
		return 0, false
	}
	return packet, true
}

func (s *splitter) abridgedLength(offset, available int) (int, bool) {
	first := s.plainText[offset]
	var payload, header int
	if first == 0x7f || first == 0xff {
		if available < 4 {
			return 0, false
		}
		payload = int(uint32(s.plainText[offset+1])|
			uint32(s.plainText[offset+2])<<8|
			uint32(s.plainText[offset+3])<<16) * 4
		header = 4
	} else {
		payload = int(first&0x7f) * 4
		header = 1
	}
	if payload <= 0 {
		return 0, true
	}
	packet := header + payload
	if available < packet && packet <= maxMessage {
		return 0, false
	}
	return packet, true
}
