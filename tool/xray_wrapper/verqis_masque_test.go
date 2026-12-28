// Copied into xray by tool/xray_sources.dart.
package xray

import (
	"bytes"
	"context"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"strings"
	"testing"
	"time"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/protocol/tls/cert"
	"github.com/xtls/xray-core/common/serial"
	"github.com/xtls/xray-core/core"
)

func TestVerqisTheWireguardProxyOfTheCoreIsNotLinked(t *testing.T) {
	for _, message := range []string{"DeviceConfig", "PeerConfig"} {
		if _, err := serial.GetInstance("xray.proxy.wireguard." + message); err == nil {
			t.Errorf("the core knows %s", message)
		}
	}
	for direction, document := range map[string]string{
		"outbound": `{"outbounds": [{"protocol": "wireguard", "settings": {}}]}`,
		"inbound": `{
  "inbounds": [{"port": 1, "protocol": "wireguard", "settings": {}}],
  "outbounds": [{"protocol": "freedom"}]
}`,
	} {
		refused, err := Validate(document)
		if err != nil {
			t.Fatal(err)
		}
		if !strings.Contains(refused, "wireguard") {
			t.Errorf("the %s answered %q", direction, refused)
		}
	}
}

func verqisEcho(t *testing.T) int {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	go func() {
		for {
			stream, err := listener.Accept()
			if err != nil {
				return
			}
			go func() {
				defer stream.Close()
				_, _ = io.Copy(stream, stream)
			}()
		}
	}()
	port := listener.Addr().(*net.TCPAddr).Port
	packets, err := net.ListenPacket("udp", fmt.Sprintf("127.0.0.1:%d", port))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = packets.Close() })
	go func() {
		payload := make([]byte, 2048)
		for {
			size, from, err := packets.ReadFrom(payload)
			if err != nil {
				return
			}
			_, _ = packets.WriteTo(payload[:size], from)
		}
	}()
	return port
}

func verqisFreePort(t *testing.T) int {
	t.Helper()
	packets, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer packets.Close()
	return packets.LocalAddr().(*net.UDPAddr).Port
}

func verqisLines(t *testing.T, pem []byte) string {
	t.Helper()
	lines, err := json.Marshal(strings.Split(strings.TrimSpace(string(pem)), "\n"))
	if err != nil {
		t.Fatal(err)
	}
	return string(lines)
}

func verqisMasque(t *testing.T) *core.Instance {
	t.Helper()
	certificate, digest := cert.MustGenerate(nil, cert.CommonName("localhost"))
	chain, key := certificate.ToPEM()
	port := verqisFreePort(t)
	verqisRaise(t, fmt.Sprintf(`{
  "log": {"loglevel": "none"},
  "inbounds": [{
    "listen": "127.0.0.1",
    "port": %d,
    "protocol": "masque",
    "settings": {"users": [{"email": "user", "pass": "secret"}], "address": ["10.244.0.1/16"]},
    "streamSettings": {
      "network": "masque",
      "security": "tls",
      "tlsSettings": {"alpn": ["h3"], "certificates": [{"certificate": %s, "key": %s}]}
    }
  }],
  "outbounds": [{
    "protocol": "freedom",
    "settings": {"redirect": "127.0.0.1:%d", "firewall": [{"action": "allow"}]}
  }]
}`, port, verqisLines(t, chain), verqisLines(t, key), verqisEcho(t)), false)
	return verqisRaise(t, fmt.Sprintf(`{
  "log": {"loglevel": "none"},
  "outbounds": [{
    "protocol": "masque",
    "settings": {"address": "127.0.0.1", "port": %d},
    "streamSettings": {
      "network": "masque",
      "security": "tls",
      "tlsSettings": {"serverName": "localhost", "alpn": ["h3"], "pinnedPeerCertSha256": "%s"},
      "masqueSettings": {"user": "user", "pass": "secret"}
    }
  }]
}`, port, hex.EncodeToString(digest[:])), false)
}

func TestVerqisMasqueCarriesAStreamBothWays(t *testing.T) {
	client := verqisMasque(t)
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	stream, err := core.Dial(ctx, client, xnet.TCPDestination(xnet.ParseAddress("192.0.2.1"), 80))
	if err != nil {
		t.Fatal(err)
	}
	defer stream.Close()
	sent := bytes.Repeat([]byte("stream"), 20_000)
	go func() { _, _ = stream.Write(sent) }()

	received := make([]byte, len(sent))
	if _, err := io.ReadFull(stream, received); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(received, sent) {
		t.Fatal("the stream came back changed")
	}
}

func TestVerqisMasqueCarriesADatagramBothWays(t *testing.T) {
	client := verqisMasque(t)
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	flow, err := core.Dial(ctx, client, xnet.UDPDestination(xnet.ParseAddress("192.0.2.1"), 53))
	if err != nil {
		t.Fatal(err)
	}
	defer flow.Close()
	if _, err := flow.Write([]byte("datagram")); err != nil {
		t.Fatal(err)
	}

	received := make([]byte, 64)
	size, err := flow.Read(received)
	if err != nil {
		t.Fatal(err)
	}
	if string(received[:size]) != "datagram" {
		t.Fatalf("%q came back", received[:size])
	}
}
