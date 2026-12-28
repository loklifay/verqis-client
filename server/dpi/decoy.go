package dpi

import (
	cryptorand "crypto/rand"
	"encoding/binary"
	"math/rand/v2"
)

// defaultFakeHops is how far a decoy travels when the strategy does not say.
// It is the zapret value, as a mobile network puts several routers between the
// device and the censor's box.
const defaultFakeHops = 8

const (
	tlsServerName = 0x0000
	tlsPadding    = 0x0015
)

// decoyOf builds the payload with its name replaced by [chosen] (empty is
// scrambled), [randomize] refills random and session id. aligned means the
// decoy equals the payload outside the name, a rebuilt one fits the front only.
func decoyOf(payload []byte, name, chosen string, randomize bool) (decoy []byte, aligned, ok bool) {
	if name == "" {
		return nil, false, false
	}
	if (chosen != "" && len(chosen) != len(name)) || randomize {
		if rebuilt, built := rebuildClientHello(payload, name, chosen, randomize); built {
			return rebuilt, false, true
		}
		// Not a clean single handshake record: the name is scrambled in place.
	}

	at := indexFold(payload, name)
	if at < 0 {
		return nil, false, false
	}
	decoy = append([]byte(nil), payload...)
	if len(chosen) == len(name) {
		copy(decoy[at:], chosen)
		return decoy, true, true
	}
	scrambleAt(decoy, at, len(name))
	return decoy, true, true
}

// scrambleAt overwrites a name with random letters where it lies, leaving the
// dots so that what is read is still the shape of a name.
func scrambleAt(payload []byte, at, length int) {
	for index := range length {
		if payload[at+index] != '.' {
			payload[at+index] = 'a' + byte(rand.UintN(26))
		}
	}
}

// clientHello is a ClientHello taken apart far enough to put back together with
// a different name and the same total length.
type clientHello struct {
	recordVersion [2]byte
	legacyVersion [2]byte
	random        []byte
	sessionID     []byte
	cipherSuites  []byte
	compression   []byte
	extensions    []extension
}

type extension struct {
	kind  uint16
	value []byte
}

// rebuildClientHello copies a handshake with its server name replaced by one of
// any length and the record length kept, the difference going into padding or
// out of extensions a box does not read. It fails when that cannot be done.
func rebuildClientHello(payload []byte, name, chosen string, randomize bool) ([]byte, bool) {
	hello, ok := parseClientHello(payload)
	if !ok {
		return nil, false
	}

	sni := hello.find(tlsServerName)
	if sni == nil {
		return nil, false
	}
	host, hostOK := hostInSNI(sni.value)
	if !hostOK || !equalFold(host, name) {
		return nil, false
	}

	replacement := chosen
	if replacement == "" {
		letters := []byte(host)
		scrambleAt(letters, 0, len(letters))
		replacement = string(letters)
	}
	sni.value = buildSNI(replacement)

	if randomize {
		_, _ = cryptorand.Read(hello.random)
		if len(hello.sessionID) > 0 {
			_, _ = cryptorand.Read(hello.sessionID)
		}
	}
	return hello.serialize(len(payload))
}

func (h *clientHello) find(kind uint16) *extension {
	for index := range h.extensions {
		if h.extensions[index].kind == kind {
			return &h.extensions[index]
		}
	}
	return nil
}

func parseClientHello(payload []byte) (*clientHello, bool) {
	if len(payload) < recordHeader || payload[0] != recordHandshake {
		return nil, false
	}
	if int(binary.BigEndian.Uint16(payload[3:recordHeader])) != len(payload)-recordHeader {
		return nil, false
	}
	handshake := payload[recordHeader:]
	if len(handshake) < 4 || handshake[0] != handshakeClientHello {
		return nil, false
	}
	if int(handshake[1])<<16|int(handshake[2])<<8|int(handshake[3]) != len(handshake)-4 {
		return nil, false
	}

	hello := &clientHello{recordVersion: [2]byte{payload[1], payload[2]}}
	body := handshake[4:]
	if len(body) < 34 {
		return nil, false
	}
	copy(hello.legacyVersion[:], body[0:2])
	hello.random = append([]byte(nil), body[2:34]...)

	rest := body[34:]
	var got bool
	if hello.sessionID, rest, got = takeVector(rest, 1); !got {
		return nil, false
	}
	// Copied, as randomising the decoy writes into it.
	hello.sessionID = append([]byte(nil), hello.sessionID...)
	if hello.cipherSuites, rest, got = takeVector(rest, 2); !got {
		return nil, false
	}
	if hello.compression, rest, got = takeVector(rest, 1); !got {
		return nil, false
	}
	extensions, rest, got := takeVector(rest, 2)
	if !got || len(rest) != 0 {
		return nil, false
	}
	for len(extensions) >= 4 {
		kind := binary.BigEndian.Uint16(extensions[:2])
		length := int(binary.BigEndian.Uint16(extensions[2:4]))
		if len(extensions) < 4+length {
			return nil, false
		}
		hello.extensions = append(hello.extensions, extension{
			kind:  kind,
			value: append([]byte(nil), extensions[4:4+length]...),
		})
		extensions = extensions[4+length:]
	}
	if len(extensions) != 0 {
		return nil, false
	}
	return hello, true
}

// expendable are the extensions a decoy may lose, in this order, when its name
// needs more room than padding gives, as a hello with a post-quantum key share
// is past the length that gets padding.
var expendable = []uint16{
	0xfe0d, // encrypted_client_hello, GREASE in Chrome
	0x0029, // pre_shared_key
	0x44cd, // application_settings
	0x4469, // application_settings, the old codepoint
	0x001b, // compress_certificate
	0x0023, // session_ticket
}

// serialize writes the handshake back out as one record of exactly [target]
// bytes, sized by the padding extension. A difference that padding cannot make
// (negative, or under an extension header) drops [expendable] extensions first.
func (h *clientHello) serialize(target int) ([]byte, bool) {
	fixed := recordHeader + 4 + 2 + 32 +
		(1 + len(h.sessionID)) + (2 + len(h.cipherSuites)) + (1 + len(h.compression)) + 2
	dropped := map[uint16]bool{tlsPadding: true}
	next := 0
	var built []byte
	var padding int
	for {
		built = built[:0]
		for _, ext := range h.extensions {
			if dropped[ext.kind] {
				continue
			}
			built = binary.BigEndian.AppendUint16(built, ext.kind)
			built = binary.BigEndian.AppendUint16(built, uint16(len(ext.value)))
			built = append(built, ext.value...)
		}
		padding = target - fixed - len(built)
		if padding == 0 || padding >= 4 {
			break
		}
		for next < len(expendable) && h.find(expendable[next]) == nil {
			next++
		}
		if next == len(expendable) {
			return nil, false
		}
		dropped[expendable[next]] = true
		next++
	}
	if padding >= 4 {
		built = binary.BigEndian.AppendUint16(built, tlsPadding)
		built = binary.BigEndian.AppendUint16(built, uint16(padding-4))
		built = append(built, make([]byte, padding-4)...)
	}

	body := make([]byte, 0, target)
	body = append(body, h.legacyVersion[:]...)
	body = append(body, h.random...)
	body = appendVector(body, 1, h.sessionID)
	body = appendVector(body, 2, h.cipherSuites)
	body = appendVector(body, 1, h.compression)
	body = appendVector(body, 2, built)

	handshake := []byte{handshakeClientHello, byte(len(body) >> 16), byte(len(body) >> 8), byte(len(body))}
	handshake = append(handshake, body...)

	record := []byte{recordHandshake, h.recordVersion[0], h.recordVersion[1]}
	record = binary.BigEndian.AppendUint16(record, uint16(len(handshake)))
	record = append(record, handshake...)
	if len(record) != target {
		return nil, false
	}
	return record, true
}

// hostInSNI reads the one host name out of a server name extension.
func hostInSNI(value []byte) (string, bool) {
	if len(value) < 2 {
		return "", false
	}
	list := value[2:]
	if length := int(binary.BigEndian.Uint16(value[:2])); length <= len(list) {
		list = list[:length]
	}
	for len(list) >= 3 {
		kind := list[0]
		length := int(binary.BigEndian.Uint16(list[1:3]))
		if len(list) < 3+length {
			return "", false
		}
		if kind == 0 {
			return string(list[3 : 3+length]), true
		}
		list = list[3+length:]
	}
	return "", false
}

func buildSNI(host string) []byte {
	value := binary.BigEndian.AppendUint16(nil, uint16(3+len(host)))
	value = append(value, 0x00)
	value = binary.BigEndian.AppendUint16(value, uint16(len(host)))
	return append(value, host...)
}

func takeVector(cursor []byte, lengthBytes int) (content, rest []byte, ok bool) {
	if len(cursor) < lengthBytes {
		return nil, nil, false
	}
	length := 0
	for _, b := range cursor[:lengthBytes] {
		length = length<<8 | int(b)
	}
	if len(cursor) < lengthBytes+length {
		return nil, nil, false
	}
	return cursor[lengthBytes : lengthBytes+length], cursor[lengthBytes+length:], true
}

func appendVector(into []byte, lengthBytes int, content []byte) []byte {
	for shift := (lengthBytes - 1) * 8; shift >= 0; shift -= 8 {
		into = append(into, byte(len(content)>>shift))
	}
	return append(into, content...)
}

// equalFold compares two ASCII names without regard to case.
func equalFold(left, right string) bool {
	if len(left) != len(right) {
		return false
	}
	for index := range len(left) {
		if lower(left[index]) != lower(right[index]) {
			return false
		}
	}
	return true
}
