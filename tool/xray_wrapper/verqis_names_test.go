// Copied into xray by tool/xray_sources.dart.
package xray

import (
	"context"
	"encoding/hex"
	"fmt"
	"io"
	"net"
	"sync/atomic"
	"testing"
	"time"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/protocol/tls/cert"
	"github.com/xtls/xray-core/core"
)

const verqisAccount = "56b039fd-362b-4e6d-a4f8-44b68aa5256d"

// verqisResolves answers every question on a port of its own.
func verqisResolves(t *testing.T) int {
	t.Helper()
	packets, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = packets.Close() })
	go func() {
		question := make([]byte, 512)
		for {
			size, from, err := packets.ReadFrom(question)
			if err != nil {
				return
			}
			question[2] |= 0x80
			_, _ = packets.WriteTo(question[:size], from)
		}
	}()
	return packets.LocalAddr().(*net.UDPAddr).Port
}

// verqisCounted passes connections on to [port] and counts them.
func verqisCounted(t *testing.T, port int) (int, *atomic.Int32) {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	var count atomic.Int32
	go func() {
		for {
			client, err := listener.Accept()
			if err != nil {
				return
			}
			count.Add(1)
			go func() {
				defer client.Close()
				server, err := net.Dial("tcp", fmt.Sprintf("127.0.0.1:%d", port))
				if err != nil {
					return
				}
				defer server.Close()
				go func() { _, _ = io.Copy(server, client) }()
				_, _ = io.Copy(client, server)
			}()
		}
	}()
	return listener.Addr().(*net.TCPAddr).Port, &count
}

func verqisVision(t *testing.T) (*core.Instance, *atomic.Int32) {
	t.Helper()
	certificate, digest := cert.MustGenerate(nil, cert.CommonName("localhost"))
	chain, key := certificate.ToPEM()
	port := verqisFreePort(t)
	verqisRaise(t, fmt.Sprintf(`{
  "log": {"loglevel": "none"},
  "inbounds": [{
    "listen": "127.0.0.1",
    "port": %d,
    "protocol": "vless",
    "settings": {"clients": [{"id": "%s", "flow": "xtls-rprx-vision"}], "decryption": "none"},
    "streamSettings": {
      "security": "tls",
      "tlsSettings": {"certificates": [{"certificate": %s, "key": %s}]}
    }
  }],
  "outbounds": [{
    "protocol": "freedom",
    "settings": {"redirect": "127.0.0.1:%d", "firewall": [{"action": "allow"}]}
  }]
}`, port, verqisAccount, verqisLines(t, chain), verqisLines(t, key), verqisResolves(t)), false)
	entrance, connections := verqisCounted(t, port)
	return verqisRaise(t, fmt.Sprintf(`{
  "log": {"loglevel": "none"},
  "outbounds": [{
    "protocol": "vless",
    "settings": {
      "address": "127.0.0.1", "port": %d, "id": "%s", "encryption": "none", "flow": "xtls-rprx-vision"
    },
    "streamSettings": {
      "security": "tls",
      "tlsSettings": {"serverName": "localhost", "pinnedPeerCertSha256": "%s"}
    }
  }]
}`, entrance, verqisAccount, hex.EncodeToString(digest[:])), false), connections
}

func verqisName(t *testing.T, client *core.Instance) {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	socket, err := core.Dial(ctx, client, xnet.UDPDestination(xnet.ParseAddress("192.0.2.53"), 53))
	if err != nil {
		t.Fatal(err)
	}
	defer socket.Close()
	question := []byte{0, 7, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, 'a', 0, 0, 1, 0, 1}
	if _, err := socket.Write(question); err != nil {
		t.Fatal(err)
	}
	answer := make([]byte, 512)
	size, err := socket.Read(answer)
	if err != nil || size != len(question) || answer[2]&0x80 == 0 {
		t.Fatalf("a name came back as % x, %v", answer[:size], err)
	}
}

func TestVerqisNamesUnderVisionStopOpeningConnections(t *testing.T) {
	client, connections := verqisVision(t)

	verqisName(t, client)
	deadline := time.Now().Add(5 * time.Second)
	for connections.Load() < 2 && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	time.Sleep(300 * time.Millisecond)

	before := connections.Load()
	for range 20 {
		verqisName(t, client)
	}
	if opened := connections.Load() - before; opened != 0 {
		t.Errorf("twenty names opened %d more connections, want none", opened)
	}
}
