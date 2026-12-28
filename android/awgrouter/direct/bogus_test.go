package direct

import (
	"bytes"
	"net"
	"testing"
	"time"

	"verqis.local/dpi"
)

// hello is one TLS record holding a hello of [kind] with [session] as its
// legacy session id, cut short after it: nothing past the id is read.
func hello(kind byte, session []byte) []byte {
	body := append([]byte{kind, 0, 0, 0, 3, 3}, make([]byte, 32)...)
	body = append(body, byte(len(session)))
	body = append(body, session...)
	return append([]byte{0x16, 3, 1, 0, byte(len(body))}, body...)
}

// answeringHello is a whole ServerHello with [session], choosing TLS 1.3 where
// [thirteen] says so and TLS 1.2 otherwise.
func answeringHello(session []byte, thirteen bool) []byte {
	body := append([]byte{3, 3}, make([]byte, 32)...)
	body = append(body, byte(len(session)))
	body = append(body, session...)
	body = append(body, 0x13, 0x01, 0x00)
	var extensions []byte
	if thirteen {
		extensions = []byte{0x00, 0x2b, 0x00, 0x02, 0x03, 0x04}
	}
	body = append(body, 0, byte(len(extensions)))
	body = append(body, extensions...)
	message := append([]byte{0x02, 0, 0, byte(len(body))}, body...)
	return append([]byte{0x16, 3, 3, 0, byte(len(message))}, message...)
}

const plainRequest = "GET / HTTP/1.1\r\nHost: blocked.example\r\n\r\n"

func TestAnInjectedAnswerIsToldFromTheServers(t *testing.T) {
	session := bytes.Repeat([]byte{7}, 32)
	clientHello := hello(0x01, session)

	for name, test := range map[string]struct {
		request []byte
		answer  string
		bogus   bool
	}{
		"a page in place of a handshake":     {clientHello, "HTTP/1.1 302 Found\r\n\r\n", true},
		"a server hello echoing the session": {clientHello, string(answeringHello(session, true)), false},
		"a TLS 1.3 hello with another session": {
			clientHello, string(answeringHello(bytes.Repeat([]byte{9}, 32), true)), true,
		},
		// A TLS 1.2 server that does not resume picks a session of its own.
		"a TLS 1.2 hello with another session": {
			clientHello, string(answeringHello(bytes.Repeat([]byte{9}, 32), false)), false,
		},
		"an alert":                        {clientHello, "\x15\x03\x03\x00\x02\x02\x28", false},
		"a redirect to a provider's stub": {[]byte(plainRequest), "HTTP/1.1 302 Found\r\nLocation: http://warning.provider.example.net/\r\n\r\n", true},
		"a redirect within the site":      {[]byte(plainRequest), "HTTP/1.1 301 Moved\r\nLocation: https://www.blocked.example/\r\n\r\n", false},
		"a page":                          {[]byte(plainRequest), "HTTP/1.1 200 OK\r\n\r\n", false},
	} {
		got, decided := judgeAnswer(test.request, "blocked.example", []byte(test.answer))
		if got != test.bogus || !decided {
			t.Errorf("%s: bogus %v (decided %v), want %v", name, got, decided, test.bogus)
		}
	}
	if dpi.Detect(clientHello) != dpi.PayloadTLS {
		t.Fatal("the test hello is not read as a handshake")
	}
}

func TestAnInjectedAnswerIsNotedAtOnce(t *testing.T) {
	decider := &noting{}
	handler := NewHandler(decider, nil, nil, nil, dpi.Strategy{}, nil)
	handler.silence = time.Hour

	far, remote := net.Pipe()
	defer far.Close()
	watched, settled := handler.watchForSilence(remote, nil, []byte(plainRequest), "blocked.example", watchedAddress, 0, true, nil)
	defer watched.Close()

	go func() {
		_, _ = far.Write([]byte("HTTP/1.1 302 Found\r\nLocation: http://stub.example.net/\r\n\r\n"))
	}()
	if _, err := watched.Read(make([]byte, 128)); err != nil {
		t.Fatal(err)
	}
	settled(64, int64(len(plainRequest)), 0)

	if noted := decider.noted(); len(noted) != 1 || noted[0] != "blocked.example" {
		t.Errorf("noted %q", noted)
	}
	if failures := handler.Failures(); failures != (Failures{Injected: 1}) {
		t.Errorf("failures = %+v, want one injected answer", failures)
	}
}

// The head of an answer may come in more than one read.
func TestAnAnswerIsJudgedOnceEnoughOfItArrived(t *testing.T) {
	decider := &noting{}
	handler := NewHandler(decider, nil, nil, nil, dpi.Strategy{}, nil)
	handler.silence = time.Hour

	clientHello := hello(0x01, bytes.Repeat([]byte{7}, 32))
	answer := answeringHello(bytes.Repeat([]byte{9}, 32), true)
	far, remote := net.Pipe()
	defer far.Close()
	watched, _ := handler.watchForSilence(remote, nil, clientHello, "blocked.example", watchedAddress, 0, true, nil)
	defer watched.Close()

	go func() {
		_, _ = far.Write(answer[:20])
		_, _ = far.Write(answer[20:])
	}()
	buffer := make([]byte, 128)
	for read := 0; read < len(answer); {
		count, err := watched.Read(buffer)
		if err != nil {
			t.Fatal(err)
		}
		read += count
	}

	if failures := handler.Failures(); failures != (Failures{Injected: 1}) {
		t.Errorf("failures = %+v, want the hello judged once it was whole", failures)
	}
}

func TestAFlowTheApplicationLeftIsNotAReset(t *testing.T) {
	decider := &noting{}
	handler := NewHandler(decider, nil, nil, nil, dpi.Strategy{}, nil)
	handler.silence = time.Hour

	far, remote := net.Pipe()
	defer far.Close()
	_, settled := handler.watchForSilence(remote, nil, []byte(plainRequest), "blocked.example", watchedAddress, 0, true, nil)

	settled(0, int64(len(plainRequest)), time.Now().UnixNano())

	if noted := decider.noted(); len(noted) != 0 {
		t.Errorf("a flow the application left was noted: %q", noted)
	}
}
