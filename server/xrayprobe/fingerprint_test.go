package xrayprobe

import (
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"net"
	"slices"
	"strings"
	"testing"

	utls "github.com/refraction-networking/utls"
	xtls "github.com/xtls/xray-core/transport/internet/tls"
)

// chromeJA4 is the hello of the core's `chrome`, equal to that of a live Chrome
// 157 on 12.11.2026. Re-pin only after checking the new value against a current
// Chrome (ja4db.com).
const chromeJA4 = "t13d1517h2_8daaf6152771_cb7bf5808d99"

// The client's default fingerprint, `XrayDefaults.fingerprint`, through the
// core's own table of names.
func TestTheDefaultFingerprintGreetsAsChrome(t *testing.T) {
	id := xtls.GetFingerprint("chrome")
	if id == nil {
		t.Fatal("the core has no fingerprint named chrome")
	}
	for range 5 {
		if got := ja4(t, helloOf(t, *id)); got != chromeJA4 {
			t.Fatalf("JA4 %s, want %s", got, chromeJA4)
		}
	}
}

// helloOf is the ClientHello [id] writes for a name, without a network.
func helloOf(t *testing.T, id utls.ClientHelloID) []byte {
	t.Helper()
	client, server := net.Pipe()
	defer server.Close()
	defer client.Close()
	connection := utls.UClient(client, &utls.Config{ServerName: "www.example.com"}, id)
	if err := connection.BuildHandshakeState(); err != nil {
		t.Fatal(err)
	}
	return connection.HandshakeState.Hello.Raw
}

// ja4 is the FoxIO JA4 of a TLS ClientHello handshake message, over TCP.
func ja4(t *testing.T, raw []byte) string {
	t.Helper()
	reader := helloReader{t: t, data: raw[4:]}
	reader.skip(2 + 32)
	reader.skip(int(reader.u8()))
	var ciphers []uint16
	for suites := reader.sub(int(reader.u16())); !suites.done(); {
		if cipher := suites.u16(); !grease(cipher) {
			ciphers = append(ciphers, cipher)
		}
	}
	reader.skip(int(reader.u8()))

	var extensions, signatures []uint16
	version, server, alpn := "00", "i", "00"
	for list := reader.sub(int(reader.u16())); !list.done(); {
		kind := list.u16()
		body := list.sub(int(list.u16()))
		if grease(kind) {
			continue
		}
		extensions = append(extensions, kind)
		switch kind {
		case 0x0000:
			server = "d"
		case 0x0010:
			names := body.sub(int(body.u16()))
			first := string(names.bytes(int(names.u8())))
			alpn = first[:1] + first[len(first)-1:]
		case 0x000d:
			for schemes := body.sub(int(body.u16())); !schemes.done(); {
				if scheme := schemes.u16(); !grease(scheme) {
					signatures = append(signatures, scheme)
				}
			}
		case 0x002b:
			highest := uint16(0)
			for versions := body.sub(int(body.u8())); !versions.done(); {
				if v := versions.u16(); !grease(v) && v > highest {
					highest = v
				}
			}
			version = map[uint16]string{0x0304: "13", 0x0303: "12"}[highest]
		}
	}

	hashed := slices.DeleteFunc(slices.Clone(extensions), func(kind uint16) bool {
		return kind == 0x0000 || kind == 0x0010
	})
	slices.Sort(ciphers)
	slices.Sort(hashed)
	extensionPart := hexList(hashed)
	if len(signatures) > 0 {
		extensionPart += "_" + hexList(signatures)
	}
	return fmt.Sprintf("t%s%s%02d%02d%s_%s_%s",
		version, server, min(len(ciphers), 99), min(len(extensions), 99), alpn,
		truncatedSHA(hexList(ciphers)), truncatedSHA(extensionPart))
}

func grease(value uint16) bool { return value&0x0f0f == 0x0a0a && value>>8 == value&0xff }

func hexList(values []uint16) string {
	parts := make([]string, len(values))
	for index, value := range values {
		parts[index] = fmt.Sprintf("%04x", value)
	}
	return strings.Join(parts, ",")
}

func truncatedSHA(text string) string {
	sum := sha256.Sum256([]byte(text))
	return hex.EncodeToString(sum[:])[:12]
}

type helloReader struct {
	t    *testing.T
	data []byte
}

func (r *helloReader) bytes(count int) []byte {
	if count > len(r.data) {
		r.t.Fatalf("the hello ends %d bytes early", count-len(r.data))
	}
	taken := r.data[:count]
	r.data = r.data[count:]
	return taken
}

func (r *helloReader) skip(count int) { r.bytes(count) }
func (r *helloReader) u8() uint8      { return r.bytes(1)[0] }
func (r *helloReader) u16() uint16    { return binary.BigEndian.Uint16(r.bytes(2)) }
func (r *helloReader) done() bool     { return len(r.data) == 0 }
func (r *helloReader) sub(count int) *helloReader {
	return &helloReader{t: r.t, data: r.bytes(count)}
}
