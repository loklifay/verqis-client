package contract

import (
	"bytes"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"os"
	"testing"
	"time"

	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf/serial"
)

// Written by test/data/config/xray_fingerprint_test.dart.
const fingerprints = "../../test/data/config/xray_fingerprints.json"

// `random` picks a profile per start and sometimes a current one.
const unsettled = "random"

// REALITY holds the first connection in 5 s steps while it learns the cover site.
const exchangeDeadline = 15 * time.Second

const (
	realityPrivateKey = "AEzmJ3e3kIUxZpnm5WwMKaxLKIchjhd29oAYVWtEdF4"
	realityPublicKey  = "eeFDjz1tUo41bqmBVgh05m0uS53viMp59W6gyjhmWHY"
	realityShortID    = "a1b2"
	realityName       = "contract.invalid"
	clientID          = "5b6c1a0e-2f4e-4f7a-9a51-1c2d3e4f5a6b"
)

func TestRealityTellsTheFingerprintsTheClientNames(t *testing.T) {
	raw, err := os.ReadFile(fingerprints)
	if err != nil {
		t.Fatal(err)
	}
	var named struct {
		Offered []string `json:"offered"`
		Stale   []string `json:"stale"`
	}
	if err = json.Unmarshal(raw, &named); err != nil {
		t.Fatal(err)
	}
	if len(named.Offered) == 0 || len(named.Stale) == 0 {
		t.Fatalf("%s names no fingerprints", fingerprints)
	}

	target := echoServer(t)
	server := freePort(t)
	start(t, fmt.Sprintf(`{
		"log": {"loglevel": "none"},
		"inbounds": [{
			"listen": "127.0.0.1", "port": %d, "protocol": "vless",
			"settings": {"clients": [{"id": %q, "flow": "xtls-rprx-vision"}], "decryption": "none"},
			"streamSettings": {"network": "raw", "security": "reality", "realitySettings": {
				"target": %q, "serverNames": [%q], "privateKey": %q, "shortIds": [%q]
			}}
		}],
		"outbounds": [{"protocol": "freedom", "settings": {"finalRules": [{"action": "allow", "ip": ["127.0.0.1/32"]}]}}]
	}`, server, clientID, coverSite(t), realityName, realityPrivateKey, realityShortID))

	for _, fingerprint := range named.Offered {
		t.Run("offered/"+fingerprint, func(t *testing.T) {
			t.Parallel()
			if !passes(t, server, target, fingerprint) {
				t.Errorf("REALITY of the server core refuses %s, which the client offers", fingerprint)
			}
		})
	}
	for _, fingerprint := range named.Stale {
		if fingerprint == unsettled {
			continue
		}
		t.Run("stale/"+fingerprint, func(t *testing.T) {
			t.Parallel()
			if passes(t, server, target, fingerprint) {
				t.Errorf("REALITY of the server core takes %s, which the client's import warns about", fingerprint)
			}
		})
	}
}

func passes(t *testing.T, server int, target string, fingerprint string) bool {
	t.Helper()
	entry := freePort(t)
	targetHost, targetPort, err := net.SplitHostPort(target)
	if err != nil {
		t.Fatal(err)
	}
	start(t, fmt.Sprintf(`{
		"log": {"loglevel": "none"},
		"inbounds": [{
			"listen": "127.0.0.1", "port": %d, "protocol": "tunnel",
			"settings": {"address": %q, "port": %s, "network": "tcp"}
		}],
		"outbounds": [{
			"protocol": "vless",
			"settings": {"address": "127.0.0.1", "port": %d,
				"id": %q, "flow": "xtls-rprx-vision", "encryption": "none"},
			"streamSettings": {"network": "raw", "security": "reality", "realitySettings": {
				"serverName": %q, "fingerprint": %q, "publicKey": %q, "shortId": %q
			}}
		}]
	}`, entry, targetHost, targetPort, server, clientID, realityName, fingerprint, realityPublicKey, realityShortID))

	connection, err := net.DialTimeout("tcp", fmt.Sprintf("127.0.0.1:%d", entry), exchangeDeadline)
	if err != nil {
		t.Fatal(err)
	}
	defer connection.Close()
	if err = connection.SetDeadline(time.Now().Add(exchangeDeadline)); err != nil {
		t.Fatal(err)
	}
	line := []byte("through REALITY\n")
	if _, err = connection.Write(line); err != nil {
		return false
	}
	answer := make([]byte, len(line))
	if _, err = io.ReadFull(connection, answer); err != nil {
		return false
	}
	return bytes.Equal(answer, line)
}

func start(t *testing.T, document string) {
	t.Helper()
	config, err := serial.DecodeJSONConfig(bytes.NewReader([]byte(document)))
	if err != nil {
		t.Fatal(err)
	}
	built, err := config.Build()
	if err != nil {
		t.Fatal(err)
	}
	instance, err := core.New(built)
	if err != nil {
		t.Fatal(err)
	}
	if err = instance.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = instance.Close() })
}

func coverSite(t *testing.T) string {
	t.Helper()
	certificatePath, keyPath := certificatePair(t)
	certificate, err := tls.LoadX509KeyPair(certificatePath, keyPath)
	if err != nil {
		t.Fatal(err)
	}
	listener, err := tls.Listen("tcp", "127.0.0.1:0", &tls.Config{
		Certificates: []tls.Certificate{certificate},
		MinVersion:   tls.VersionTLS13,
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	go serve(listener, func(connection net.Conn) {
		if handshaking, ok := connection.(*tls.Conn); ok {
			_ = handshaking.Handshake()
		}
		_, _ = io.Copy(io.Discard, connection)
	})
	return listener.Addr().String()
}

func echoServer(t *testing.T) string {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	go serve(listener, func(connection net.Conn) { _, _ = io.Copy(connection, connection) })
	return listener.Addr().String()
}

func serve(listener net.Listener, handle func(net.Conn)) {
	for {
		connection, err := listener.Accept()
		if err != nil {
			return
		}
		go func() {
			defer connection.Close()
			handle(connection)
		}()
	}
}

func freePort(t *testing.T) int {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	return listener.Addr().(*net.TCPAddr).Port
}
