package direct

import (
	"bytes"
	"encoding/binary"
	"net/url"
	"strings"

	"verqis.local/dpi"
)

// answerKept is how much of an answer is read to tell a box's from the server's.
const answerKept = 1024

// judgeAnswer reports whether an answer is a box's and whether enough has arrived to say, after byedpi and
// zapret2: a non-handshake record, a TLS 1.3 ServerHello not echoing the session id, or an outside redirect.
// Below TLS 1.3 a server that does not resume picks its own session id, so a mismatch there is no mark.
func judgeAnswer(request []byte, name string, answer []byte) (bogus bool, decided bool) {
	if len(answer) == 0 {
		return false, false
	}
	switch dpi.Detect(request) {
	case dpi.PayloadTLS:
		const handshake, alert = 0x16, 0x15
		if answer[0] != handshake && answer[0] != alert {
			return true, true
		}
		if answer[0] == alert {
			return false, true
		}
		hello, whole := readServerHello(answer)
		if !whole {
			return false, len(answer) >= answerKept
		}
		if hello == nil || !hello.tls13 {
			return false, true
		}
		client, clientOK := sessionID(request, 0x01)
		return clientOK && len(client) > 0 && !bytes.Equal(client, hello.session), true
	case dpi.PayloadHTTP:
		if !bytes.Contains(answer, []byte("\r\n\r\n")) {
			return false, len(answer) >= answerKept
		}
		return redirectsElsewhere(answer, name), true
	}
	return false, true
}

type helloAnswer struct {
	session []byte
	tls13   bool
}

// readServerHello reads the ServerHello at the head of an answer: nil for one that
// is not one, and false while it has not arrived whole.
func readServerHello(answer []byte) (*helloAnswer, bool) {
	const recordHeader, messageHeader = 5, 4
	if len(answer) < recordHeader+messageHeader {
		return nil, false
	}
	if answer[recordHeader] != 0x02 {
		return nil, true
	}
	length := int(answer[6])<<16 | int(answer[7])<<8 | int(answer[8])
	body := answer[recordHeader+messageHeader:]
	if len(body) < length {
		return nil, false
	}
	body = body[:length]

	// Version and random, then the session id.
	if len(body) < 2+32+1 {
		return nil, true
	}
	cursor := body[34:]
	sessionLength := int(cursor[0])
	if len(cursor) < 1+sessionLength+2+1+2 {
		return nil, true
	}
	hello := &helloAnswer{session: cursor[1 : 1+sessionLength]}
	// Cipher suite and compression method, then the extensions.
	cursor = cursor[1+sessionLength+3:]
	extensions := cursor[2:]
	if size := int(binary.BigEndian.Uint16(cursor)); size < len(extensions) {
		extensions = extensions[:size]
	}
	const supportedVersions = 0x002b
	for len(extensions) >= 4 {
		kind := binary.BigEndian.Uint16(extensions)
		size := int(binary.BigEndian.Uint16(extensions[2:]))
		if len(extensions) < 4+size {
			break
		}
		if kind == supportedVersions && size == 2 && binary.BigEndian.Uint16(extensions[4:]) == 0x0304 {
			hello.tls13 = true
		}
		extensions = extensions[4+size:]
	}
	return hello, true
}

// sessionID reads the legacy session id of a hello of [kind] at the start of
// one TLS record, or false where the bytes are not one or are cut short.
func sessionID(record []byte, kind byte) ([]byte, bool) {
	// Record header, handshake type and length, version, random.
	const offset = 5 + 4 + 2 + 32
	if len(record) <= offset || record[5] != kind {
		return nil, false
	}
	length := int(record[offset])
	if len(record) < offset+1+length {
		return nil, false
	}
	return record[offset+1 : offset+1+length], true
}

// redirectsElsewhere reports whether a plain response redirects to a site whose
// second level differs from [name]'s: the stub page of a provider.
func redirectsElsewhere(answer []byte, name string) bool {
	head, _, _ := bytes.Cut(answer, []byte("\r\n\r\n"))
	lines := strings.Split(string(head), "\r\n")
	if len(lines) == 0 || !strings.HasPrefix(lines[0], "HTTP/1.") {
		return false
	}
	status := strings.Fields(lines[0])
	if len(status) < 2 || !strings.HasPrefix(status[1], "3") {
		return false
	}
	for _, line := range lines[1:] {
		key, value, found := strings.Cut(line, ":")
		if !found || !strings.EqualFold(strings.TrimSpace(key), "Location") {
			continue
		}
		target, err := url.Parse(strings.TrimSpace(value))
		if err != nil || target.Hostname() == "" {
			return false
		}
		return secondLevelOf(target.Hostname()) != secondLevelOf(name)
	}
	return false
}

// secondLevelOf is the last two labels of a name, counted by dots.
func secondLevelOf(name string) string {
	labels := strings.Split(strings.TrimSuffix(strings.ToLower(name), "."), ".")
	if len(labels) < 2 {
		return strings.Join(labels, ".")
	}
	return strings.Join(labels[len(labels)-2:], ".")
}
