package classify

import (
	"encoding/binary"
	"testing"
)

// realClientHello is the handshake message out of the published QUIC Initial.
func realClientHello(t *testing.T) []byte {
	t.Helper()
	fragments, ok := QUICCrypto(mustDecode(t, clientInitialV1))
	if !ok || len(fragments) == 0 {
		t.Fatal("the published Initial yielded no handshake bytes")
	}
	return fragments[0].Data
}

// record wraps handshake bytes in as many TLS records as asked for.
func record(handshake []byte, pieces int) []byte {
	var out []byte
	size := (len(handshake) + pieces - 1) / pieces
	for start := 0; start < len(handshake); start += size {
		end := min(start+size, len(handshake))
		out = append(out, recordHandshake, 0x03, 0x03)
		out = binary.BigEndian.AppendUint16(out, uint16(end-start))
		out = append(out, handshake[start:end]...)
	}
	return out
}

// hello builds a ClientHello around the given extensions block.
func hello(extensions []byte) []byte {
	body := make([]byte, 34)
	body[0], body[1] = 0x03, 0x03
	body = append(body, 0x00)                   // no session id
	body = append(body, 0x00, 0x02, 0x13, 0x01) // one cipher suite
	body = append(body, 0x01, 0x00)             // one compression method
	body = binary.BigEndian.AppendUint16(body, uint16(len(extensions)))
	body = append(body, extensions...)

	message := []byte{handshakeHello, byte(len(body) >> 16), byte(len(body) >> 8), byte(len(body))}
	return append(message, body...)
}

func serverNameExtension(name string) []byte {
	out := []byte{0x00, 0x00}
	out = binary.BigEndian.AppendUint16(out, uint16(len(name)+5))
	out = binary.BigEndian.AppendUint16(out, uint16(len(name)+3))
	out = append(out, 0x00)
	out = binary.BigEndian.AppendUint16(out, uint16(len(name)))
	return append(out, name...)
}

func TestServerNameIsReadFromARealHello(t *testing.T) {
	for name, pieces := range map[string]int{"one record": 1, "three records": 3} {
		result, ok := SniffTLS(record(realClientHello(t), pieces))
		if !ok {
			t.Fatalf("%s: a TLS handshake was not recognised", name)
		}
		if result.Name != "example.com" {
			t.Errorf("%s: name = %q, want example.com", name, result.Name)
		}
	}
}

func TestAHelloFollowedByEarlyDataIsStillRead(t *testing.T) {
	stream := append(record(realClientHello(t), 2), 0x17, 0x03, 0x03, 0x00, 0x02, 0xaa, 0xbb)

	result, ok := SniffTLS(stream)
	if !ok || result.Name != "example.com" {
		t.Errorf("result = %+v, %v; want example.com", result, ok)
	}
}

func TestEncryptedHelloIsNamedAsSuch(t *testing.T) {
	result, ok := SniffTLS(record(hello([]byte{0xfe, 0x0d, 0x00, 0x00}), 1))
	if !ok {
		t.Fatal("a TLS handshake was not recognised")
	}
	if result.Name != "" || !result.Encrypted {
		t.Errorf("result = %+v, want an encrypted hello without a name", result)
	}
}

func TestAHelloWithoutServerNameHasNoName(t *testing.T) {
	result, ok := SniffTLS(record(hello(nil), 1))
	if !ok || result.Name != "" || result.Incomplete {
		t.Errorf("result = %+v, %v", result, ok)
	}
}

func TestPartialAndForeignBytesAreToldApart(t *testing.T) {
	full := record(hello(serverNameExtension("example.ru")), 1)

	if result, ok := SniffTLS(full[:len(full)-4]); !ok || !result.Incomplete {
		t.Errorf("a cut hello: %+v, %v", result, ok)
	}
	if _, ok := SniffTLS([]byte("SSH-2.0-OpenSSH_9.6\r\n")); ok {
		t.Error("SSH was taken for TLS")
	}
	if result, ok := SniffTLS(nil); !ok || !result.Incomplete {
		t.Errorf("no bytes at all: %+v, %v", result, ok)
	}
}

func TestNameIsLoweredAndStripped(t *testing.T) {
	result, _ := SniffTLS(record(hello(serverNameExtension("Example.RU.")), 1))
	if result.Name != "example.ru" {
		t.Errorf("name = %q, want example.ru", result.Name)
	}
}

func TestHostIsReadFromAPlainRequest(t *testing.T) {
	request := "GET /index.html HTTP/1.1\r\nUser-Agent: curl/8.5.0\r\n" +
		"Host: example.ru:8080\r\nAccept: */*\r\n\r\n"

	result, ok := SniffHTTP([]byte(request))
	if !ok || result.Name != "example.ru" {
		t.Errorf("result = %+v, %v", result, ok)
	}
}

func TestRequestWithoutItsHeadersAsksForMore(t *testing.T) {
	if result, ok := SniffHTTP([]byte("GET / HTTP/1.1\r\nHost: exa")); !ok || !result.Incomplete {
		t.Errorf("result = %+v, %v", result, ok)
	}
	if result, ok := SniffHTTP([]byte("GE")); !ok || !result.Incomplete {
		t.Errorf("a method still arriving: %+v, %v", result, ok)
	}
	if _, ok := SniffHTTP([]byte{0x16, 0x03, 0x01, 0x00, 0x05}); ok {
		t.Error("TLS was taken for HTTP")
	}
}

func TestAHelloOfferingEarlyDataSaysSo(t *testing.T) {
	offered, _ := SniffTLS(record(hello(append(serverNameExtension("example.com"), 0x00, 0x2a, 0x00, 0x00)), 1))
	if !offered.EarlyData || offered.Name != "example.com" {
		t.Errorf("a hello offering early data read as %+v", offered)
	}
	plain, _ := SniffTLS(record(hello(serverNameExtension("example.com")), 1))
	if plain.EarlyData {
		t.Error("a hello offering nothing read as offering early data")
	}
}
