package classify

import (
	"bytes"
	"encoding/binary"
	"strings"

	"verqis.local/dpi"
)

const (
	recordHandshake     = 0x16
	handshakeHello      = 0x01
	extensionServerName = 0x0000
	extensionEarlyData  = 0x002a
	extensionECH        = 0xfe0d
)

// Sniffed is what reading the first bytes of a flow produced. [Incomplete]
// means keep reading, as opposed to a name that will never come.
type Sniffed struct {
	Name       string
	Encrypted  bool
	Incomplete bool

	// The hello offers 0-RTT data, which the server may act on before the handshake ends and so must not be sent twice.
	EarlyData bool
}

// SniffTLS reads the server name out of a TLS ClientHello. The second result is
// false for bytes that are not TLS at all.
func SniffTLS(stream []byte) (Sniffed, bool) {
	if len(stream) < 1 {
		return Sniffed{Incomplete: true}, true
	}
	if stream[0] != recordHandshake {
		return Sniffed{}, false
	}
	if len(stream) < 5 {
		return Sniffed{Incomplete: true}, true
	}

	handshake := dpi.HandshakeOf(stream)
	if len(handshake) < 4 {
		return Sniffed{Incomplete: true}, true
	}
	if handshake[0] != handshakeHello {
		return Sniffed{}, false
	}
	body := int(handshake[1])<<16 | int(handshake[2])<<8 | int(handshake[3])
	if len(handshake) < 4+body {
		return Sniffed{Incomplete: true}, true
	}
	return parseClientHello(handshake[4 : 4+body]), true
}

// parseClientHello walks the fixed part of the message to the extensions. A hello
// without `server_name` is not an error, as with ECH the real name is encrypted.
func parseClientHello(body []byte) Sniffed {
	cursor := body
	if len(cursor) < 34 {
		return Sniffed{}
	}
	cursor = cursor[34:] // legacy version and random

	var ok bool
	if cursor, ok = skipVector(cursor, 1); !ok { // session id
		return Sniffed{}
	}
	if cursor, ok = skipVector(cursor, 2); !ok { // cipher suites
		return Sniffed{}
	}
	if cursor, ok = skipVector(cursor, 1); !ok { // compression methods
		return Sniffed{}
	}
	if len(cursor) < 2 {
		return Sniffed{}
	}
	extensions := cursor[2:]
	if length := int(binary.BigEndian.Uint16(cursor[:2])); length <= len(extensions) {
		extensions = extensions[:length]
	}

	result := Sniffed{}
	for len(extensions) >= 4 {
		kind := binary.BigEndian.Uint16(extensions[:2])
		length := int(binary.BigEndian.Uint16(extensions[2:4]))
		if len(extensions) < 4+length {
			return result
		}
		value := extensions[4 : 4+length]
		extensions = extensions[4+length:]

		switch kind {
		case extensionServerName:
			result.Name = hostNameOf(value)
		case extensionECH:
			result.Encrypted = true
		case extensionEarlyData:
			result.EarlyData = true
		}
	}
	return result
}

// hostNameOf reads the host name entry of the `server_name` list, which holds one entry in practice.
func hostNameOf(value []byte) string {
	if len(value) < 5 {
		return ""
	}
	list := value[2:]
	for len(list) >= 3 {
		kind := list[0]
		length := int(binary.BigEndian.Uint16(list[1:3]))
		if len(list) < 3+length {
			return ""
		}
		if kind == 0 {
			return canonical(string(list[3 : 3+length]))
		}
		list = list[3+length:]
	}
	return ""
}

func skipVector(cursor []byte, lengthBytes int) ([]byte, bool) {
	if len(cursor) < lengthBytes {
		return nil, false
	}
	length := 0
	for _, b := range cursor[:lengthBytes] {
		length = length<<8 | int(b)
	}
	if len(cursor) < lengthBytes+length {
		return nil, false
	}
	return cursor[lengthBytes+length:], true
}

// SniffHTTP reads `Host:` out of a plaintext request. A stream that cannot start
// with a method is not HTTP, which keeps a binary protocol from being waited on.
func SniffHTTP(stream []byte) (Sniffed, bool) {
	if len(stream) == 0 {
		return Sniffed{Incomplete: true}, true
	}
	known := false
	for _, method := range dpi.HTTPMethods {
		if bytes.HasPrefix(stream, method) {
			known = true
			break
		}
		if len(stream) < len(method) && bytes.HasPrefix(method, stream) {
			return Sniffed{Incomplete: true}, true
		}
	}
	if !known {
		return Sniffed{}, false
	}

	end := bytes.Index(stream, []byte("\r\n\r\n"))
	if end < 0 {
		return Sniffed{Incomplete: true}, true
	}
	for _, line := range bytes.Split(stream[:end], []byte("\r\n")) {
		if len(line) < 5 || !strings.EqualFold(string(line[:5]), "host:") {
			continue
		}
		host := strings.TrimSpace(string(line[5:]))
		if index := strings.LastIndex(host, ":"); index > 0 && !strings.Contains(host[index:], "]") {
			host = host[:index]
		}
		return Sniffed{Name: canonical(host)}, true
	}
	return Sniffed{}, true
}
