package xrayprobe

import (
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/xtls/xray-core/core"
)

const reachTimeout = 2 * time.Second

// listening accepts on loopback and hands every connection to [serve].
func listening(t *testing.T, serve func(net.Conn)) string {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	go func() {
		for {
			connection, err := listener.Accept()
			if err != nil {
				return
			}
			go func() {
				defer connection.Close()
				serve(connection)
			}()
		}
	}()
	return listener.Addr().String()
}

// nobody is a loopback address nothing listens on.
func nobody(t *testing.T) string {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	return listener.Addr().String()
}

// filtering passes bytes to [upstream] unless the greeting carries [name], as a
// box that reads the name does, and then it does [instead].
func filtering(t *testing.T, upstream, name string, instead func(net.Conn)) string {
	t.Helper()
	return listening(t, func(connection net.Conn) {
		greeting := make([]byte, 4096)
		count, err := io.ReadAtLeast(connection, greeting, 1024)
		if err != nil {
			return
		}
		if strings.Contains(string(greeting[:count]), name) {
			instead(connection)
			return
		}
		server, err := net.Dial("tcp", upstream)
		if err != nil {
			return
		}
		defer server.Close()
		_, _ = server.Write(greeting[:count])
		go func() { _, _ = io.Copy(server, connection) }()
		_, _ = io.Copy(connection, server)
	})
}

func hangUp(net.Conn) {}

func keepSilent(connection net.Conn) { _, _ = io.Copy(io.Discard, connection) }

type realityServer struct {
	address   string
	publicKey string
}

// servingReality is the core's own REALITY in front of a TLS page, with
// [settings] beside its own.
func servingReality(t *testing.T, settings ...string) realityServer {
	t.Helper()
	site := httptest.NewTLSServer(http.NotFoundHandler())
	t.Cleanup(site.Close)
	key, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	address := nobody(t)
	host, port, _ := net.SplitHostPort(address)
	instance, err := core.StartInstance("json", fmt.Appendf(nil, `{
  "log": {"loglevel": "none"},
  "inbounds": [{
    "listen": %q, "port": %s, "protocol": "vless",
    "settings": {"clients": [{"id": "b831381d-6324-4d53-ad4f-8cda48b30811"}], "decryption": "none"},
    "streamSettings": {"network": "raw", "security": "reality", "realitySettings": {
      "target": %q, "serverNames": ["www.example.com"], "privateKey": %q, "shortIds": ["0123456789abcdef"]%s
    }}
  }],
  "outbounds": [{"protocol": "freedom"}]
}`, host, port, site.Listener.Addr().String(), base64.RawURLEncoding.EncodeToString(key.Bytes()),
		strings.Join(append([]string{""}, settings...), ", ")))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = instance.Close() })
	return realityServer{
		address:   address,
		publicKey: base64.RawURLEncoding.EncodeToString(key.PublicKey().Bytes()),
	}
}

func realityDocument(address, publicKey string) string {
	host, port, _ := net.SplitHostPort(address)
	return fmt.Sprintf(`{"outbounds": [{
  "protocol": "vless", "tag": "proxy",
  "settings": {"address": %q, "port": %s, "id": "b831381d-6324-4d53-ad4f-8cda48b30811", "encryption": "none"},
  "streamSettings": {"network": "raw", "security": "reality", "realitySettings": {
    "serverName": "www.example.com", "fingerprint": "chrome", "publicKey": %q, "shortId": "0123456789abcdef"
  }}
}]}`, host, port, publicKey)
}

func greetOne(t *testing.T, document string) Greeting {
	t.Helper()
	answer, err := Greet(context.Background(), []byte(document), reachTimeout)
	if err != nil {
		t.Fatal(err)
	}
	return answer
}

func TestADoorIsOpenRefusedOrSilent(t *testing.T) {
	open := listening(t, keepSilent)

	doors := Knock(context.Background(), []string{open, nobody(t), "no door"}, 5*time.Second)

	if want := []Door{DoorOpen, DoorRefused, DoorSilent}; !slices.Equal(doors, want) {
		t.Fatalf("doors %v, want %v", doors, want)
	}
}

func TestAServerThatTakesTheKeyIsAccepted(t *testing.T) {
	server := servingReality(t)

	answer := greetOne(t, realityDocument(server.address, server.publicKey))

	if answer != (Greeting{Own: HeardAccepted}) {
		t.Fatalf("answer %+v", answer)
	}
}

func TestAKeyTheServerDoesNotTakeMeetsTheSiteBehindIt(t *testing.T) {
	server := servingReality(t)

	answer := greetOne(t, realityDocument(server.address, servingReality(t).publicKey))

	if answer != (Greeting{Own: HeardStranger}) {
		t.Fatalf("answer %+v", answer)
	}
}

func TestANameCutOnTheWayIsToldFromADeadServer(t *testing.T) {
	server := servingReality(t)
	for name, test := range map[string]struct {
		instead func(net.Conn)
		want    Heard
	}{
		"cut":    {hangUp, HeardCut},
		"silent": {keepSilent, HeardSilent},
		"broken": {func(connection net.Conn) { _, _ = connection.Write([]byte{22, 3, 3, 0, 90}) }, HeardBroken},
	} {
		t.Run(name, func(t *testing.T) {
			filter := filtering(t, server.address, "www.example.com", test.instead)

			answer := greetOne(t, realityDocument(filter, server.publicKey))

			if answer.Own != test.want {
				t.Fatalf("own name %q, want %q", answer.Own, test.want)
			}
			if answer.Other != HeardStranger {
				t.Fatalf("other name %q, want an answer", answer.Other)
			}
			if answer.Keyless != test.want {
				t.Fatalf("own name with no key %q, want %q", answer.Keyless, test.want)
			}
		})
	}
}

// The page's certificate leaves no room for a post-quantum signature.
func TestASiteThatDoesNotFitIsToldFromANameThatIsCut(t *testing.T) {
	seed := base64.RawURLEncoding.EncodeToString(make([]byte, 32))
	server := servingReality(t, fmt.Sprintf(`"mldsa65Seed": %q`, seed))

	answer := greetOne(t, realityDocument(server.address, server.publicKey))

	if answer != (Greeting{Own: HeardCut, Other: HeardStranger, Keyless: HeardStranger}) {
		t.Fatalf("answer %+v", answer)
	}
}

func TestAnEntranceDeafToEveryNameIsSilentToBoth(t *testing.T) {
	deaf := listening(t, keepSilent)

	answer := greetOne(t, realityDocument(deaf, servingReality(t).publicKey))

	if answer != (Greeting{Own: HeardSilent, Other: HeardSilent}) {
		t.Fatalf("answer %+v", answer)
	}
}

func TestATLSEntranceIsGreetedByItsCertificate(t *testing.T) {
	site := httptest.NewTLSServer(http.NotFoundHandler())
	t.Cleanup(site.Close)
	host, port, _ := net.SplitHostPort(site.Listener.Addr().String())

	answer := greetOne(t, fmt.Sprintf(`{"outbounds": [{
  "protocol": "trojan",
  "settings": {"address": %q, "port": %s, "password": "secret"},
  "streamSettings": {"network": "ws", "security": "tls", "tlsSettings": {"serverName": "www.example.com"}}
}]}`, host, port))

	if answer != (Greeting{Own: HeardStranger}) {
		t.Fatalf("answer %+v", answer)
	}
}

func TestAChainIsGreetedAtTheServerTheDeviceDials(t *testing.T) {
	server := servingReality(t)
	first := strings.TrimSuffix(strings.TrimPrefix(realityDocument(server.address, server.publicKey), `{"outbounds": [`), "]}")
	first = strings.Replace(first, `"tag": "proxy"`, `"tag": "hop"`, 1)

	for name, hop := range map[string]string{
		"another server": first,
		"a shaped dial": strings.Replace(first, `"network": "raw"`,
			`"network": "raw", "sockopt": {"dialerProxy": "cut"}`, 1) + `, {"protocol": "freedom", "tag": "cut"}`,
	} {
		t.Run(name, func(t *testing.T) {
			answer := greetOne(t, fmt.Sprintf(`{"outbounds": [{
  "protocol": "shadowsocks", "tag": "proxy",
  "settings": {"address": "192.0.2.1", "port": 1, "method": "aes-256-gcm", "password": "secret"},
  "streamSettings": {"sockopt": {"dialerProxy": "hop"}}
}, %s]}`, hop))

			if answer != (Greeting{Own: HeardAccepted}) {
				t.Fatalf("answer %+v", answer)
			}
		})
	}
}

func TestAnEntranceWithNoTLSIsNotGreeted(t *testing.T) {
	_, err := Greet(context.Background(), []byte(`{"outbounds": [{
  "protocol": "shadowsocks",
  "settings": {"address": "192.0.2.1", "port": 1, "method": "aes-256-gcm", "password": "secret"}
}]}`), reachTimeout)

	if !errors.Is(err, ErrNoGreeting) {
		t.Fatalf("error %v", err)
	}
}

func TestADocumentThatNamesNoServerIsInvalid(t *testing.T) {
	for _, document := range []string{`[]`, `{}`, directDocument} {
		if _, err := Greet(context.Background(), []byte(document), reachTimeout); !errors.Is(err, ErrInvalidDocument) {
			t.Fatalf("%s: error %v", document, err)
		}
	}
}
