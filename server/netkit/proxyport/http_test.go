package proxyport

import (
	"bufio"
	"encoding/base64"
	"io"
	"net"
	"net/http"
	"net/netip"
	"strings"
	"testing"
	"time"

	"verqis.local/netkit/proxyport/porttest"
	"verqis.local/netkit/socks5"
)

// The first thing a browser sends carries no password at all. The answer has
// to be the challenge, or the browser never shows the prompt.
func TestABrowserWithoutThePasswordIsAskedForIt(t *testing.T) {
	dial := &recordingDial{to: porttest.EchoServer(t)}
	port := portOn(t, dial.dial)

	response, _, _ := porttest.HTTP(t, port.Address(), "CONNECT example.com:443 HTTP/1.1\r\nHost: example.com:443\r\n\r\n")

	if response.StatusCode != http.StatusProxyAuthRequired {
		t.Errorf("status = %d, want 407", response.StatusCode)
	}
	if challenge := response.Header.Get("Proxy-Authenticate"); !strings.HasPrefix(challenge, "Basic ") {
		t.Errorf("the challenge is %q, want Basic", challenge)
	}
	if len(dial.targets()) != 0 {
		t.Errorf("a caller without the password reached the dial: %v", dial.targets())
	}
}

func TestTheWrongPasswordGetsNowhereOverHTTP(t *testing.T) {
	dial := &recordingDial{to: porttest.EchoServer(t)}
	port := portOn(t, dial.dial)

	response, _, _ := porttest.HTTP(t, port.Address(),
		"CONNECT example.com:443 HTTP/1.1\r\nProxy-Authorization: "+porttest.Basic("user", "guess")+"\r\n\r\n")

	if response.StatusCode != http.StatusProxyAuthRequired {
		t.Errorf("a wrong password was answered %d, want 407", response.StatusCode)
	}
	if len(dial.targets()) != 0 {
		t.Errorf("a wrong password reached the dial: %v", dial.targets())
	}
}

// CONNECT hands the name to the dial whole, as `socks5h` does, and the flow is
// counted like any other.
func TestAConnectReachesTheDialAsAName(t *testing.T) {
	dial := &recordingDial{to: porttest.EchoServer(t)}
	port := portOn(t, dial.dial)

	response, connection, reader := porttest.HTTP(t, port.Address(),
		"CONNECT example.com:443 HTTP/1.1\r\nProxy-Authorization: "+porttest.Basic("user", "secret")+"\r\n\r\n")
	if response.StatusCode != http.StatusOK {
		t.Fatalf("status = %d, want 200", response.StatusCode)
	}
	if _, err := connection.Write([]byte("hello")); err != nil {
		t.Fatalf("nothing was sent: %v", err)
	}
	echoed := make([]byte, 5)
	if _, err := io.ReadFull(reader, echoed); err != nil || string(echoed) != "hello" {
		t.Fatalf("the flow came back as %q: %v", echoed, err)
	}

	if asked := dial.targets(); len(asked) != 1 || asked[0].Name != "example.com" || asked[0].Port != 443 {
		t.Errorf("the dial was asked for %v, want example.com:443", asked)
	}
	if volume := port.Volume(); volume.Sent != 5 || volume.Received != 5 {
		t.Errorf("volume = %d out, %d in, want five each way", volume.Sent, volume.Received)
	}
}

// A browser sends an `http://` page as an absolute address rather than as a
// CONNECT. The server behind gets the ordinary form, and never the password.
func TestAPlainRequestIsForwardedWithoutThePassword(t *testing.T) {
	far, seen := porttest.HTTPServer(t)
	dial := &recordingDial{to: far}
	port := portOn(t, dial.dial)

	response, _, reader := porttest.HTTP(t, port.Address(), "GET http://example.com/page?q=1 HTTP/1.1\r\n"+
		"Host: example.com\r\nProxy-Connection: keep-alive\r\n"+
		"Proxy-Authorization: "+porttest.Basic("user", "secret")+"\r\n\r\n")
	if response.StatusCode != http.StatusOK {
		t.Fatalf("status = %d, want 200", response.StatusCode)
	}
	body := make([]byte, 2)
	if _, err := io.ReadFull(reader, body); err != nil || string(body) != "ok" {
		t.Fatalf("the body came back as %q: %v", body, err)
	}

	forwarded := seen()
	if forwarded == nil {
		t.Fatal("the request never reached the server")
	}
	if forwarded.RequestURI != "/page?q=1" || forwarded.Host != "example.com" {
		t.Errorf("the server was asked for %q on %q, want the origin form", forwarded.RequestURI, forwarded.Host)
	}
	for _, name := range []string{"Proxy-Authorization", "Proxy-Connection"} {
		if value := forwarded.Header.Get(name); value != "" {
			t.Errorf("%s travelled on to the server: %q", name, value)
		}
	}
	if asked := dial.targets(); len(asked) != 1 || asked[0].Name != "example.com" || asked[0].Port != 80 {
		t.Errorf("the dial was asked for %v, want example.com:80", asked)
	}
}

func TestARefusedFlowIsForbiddenOverHTTP(t *testing.T) {
	port := portOn(t, (&recordingDial{fails: ErrRefused}).dial)

	response, _, _ := porttest.HTTP(t, port.Address(),
		"CONNECT ads.example.com:443 HTTP/1.1\r\nProxy-Authorization: "+porttest.Basic("user", "secret")+"\r\n\r\n")

	if response.StatusCode != http.StatusForbidden {
		t.Errorf("the refused flow was answered %d, want 403", response.StatusCode)
	}
}

// In the sharing mode anybody on the network reaches the port before proving
// anything, so a head that never ends must not be read into memory forever.
func TestAHeadThatNeverEndsIsNotRead(t *testing.T) {
	port := portOn(t, (&recordingDial{to: porttest.EchoServer(t)}).dial)
	connection := porttest.Dial(t, port.Address())

	padding := "X-Padding: " + strings.Repeat("a", 2*maxHead) + "\r\n"
	_, _ = io.WriteString(connection, "GET http://example.com/ HTTP/1.1\r\n"+padding)

	answer, _ := io.ReadAll(connection)
	if len(answer) != 0 {
		t.Errorf("an unbounded head was answered: %q", answer)
	}
}

// The fields a caller names in Connection belong to its hop as much as the
// fixed ones do, whatever their case and however the list is spelled.
func TestTheFieldsNamedInConnectionStayAtThePort(t *testing.T) {
	far, seen := porttest.HTTPServer(t)
	port := portOn(t, (&recordingDial{to: far}).dial)

	response, _, _ := porttest.HTTP(t, port.Address(), "GET http://example.com/ HTTP/1.1\r\n"+
		"Host: example.com\r\nConnection: x-proxy-only, , \r\nConnection: Keep-Alive,X-Second\r\n"+
		"X-Proxy-Only: local\r\nX-Second: local\r\nX-End-To-End: kept\r\n"+
		"Proxy-Authorization: "+porttest.Basic("user", "secret")+"\r\n\r\n")
	if response.StatusCode != http.StatusOK {
		t.Fatalf("status = %d, want 200", response.StatusCode)
	}

	forwarded := seen()
	if forwarded == nil {
		t.Fatal("the request never reached the server")
	}
	for _, name := range []string{"X-Proxy-Only", "X-Second", "Keep-Alive"} {
		if value := forwarded.Header.Get(name); value != "" {
			t.Errorf("%s travelled on to the server: %q", name, value)
		}
	}
	if value := forwarded.Header.Get("X-End-To-End"); value != "kept" {
		t.Errorf("X-End-To-End reached the server as %q, want it kept", value)
	}
}

func TestTheTargetOfARequest(t *testing.T) {
	cases := []struct {
		line string
		want socks5.Target
		fail bool
	}{
		{line: "CONNECT example.com:443", want: socks5.Target{Name: "example.com", Port: 443}},
		{line: "CONNECT [2001:db8::1]:443", want: socks5.Target{Address: netip.MustParseAddr("2001:db8::1"), Port: 443}},
		{line: "GET http://192.0.2.7/", want: socks5.Target{Address: netip.MustParseAddr("192.0.2.7"), Port: 80}},
		{line: "GET http://example.com:8080/a", want: socks5.Target{Name: "example.com", Port: 8080}},
		{line: "CONNECT example.com", fail: true},
		{line: "GET /relative", fail: true},
		{line: "GET https://example.com/", fail: true},
	}
	for _, c := range cases {
		parsed, err := http.ReadRequest(bufio.NewReader(strings.NewReader(c.line + " HTTP/1.1\r\nHost: x\r\n\r\n")))
		if err != nil {
			t.Fatalf("%s: the test request did not parse: %v", c.line, err)
		}
		got, err := targetOf(parsed)
		if c.fail {
			if err == nil {
				t.Errorf("%s: read as %v, want a refusal", c.line, got)
			}
			continue
		}
		if err != nil || got != c.want {
			t.Errorf("%s: got %v (%v), want %v", c.line, got, err, c.want)
		}
	}
}

func TestTheCredentialsOfABasicAnswer(t *testing.T) {
	if user, password, ok := parseBasic(porttest.Basic("user", "pa:ss")); !ok || user != "user" || password != "pa:ss" {
		t.Errorf("got %q %q %v, want the password with its colon", user, password, ok)
	}
	for _, header := range []string{"", "Bearer abc", "Basic !!!", "Basic " + base64.StdEncoding.EncodeToString([]byte("nocolon"))} {
		if _, _, ok := parseBasic(header); ok {
			t.Errorf("%q was read as credentials", header)
		}
	}
}

// A plain request whose server never answers is ended by closing the port, as
// a CONNECT is: otherwise the stop of a proxy session waits on it.
func TestClosingThePortEndsAPlainRequestNobodyAnswers(t *testing.T) {
	silent, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("could not open the far side: %v", err)
	}
	defer silent.Close()
	reached := make(chan net.Conn, 1)
	go func() {
		if connection, err := silent.Accept(); err == nil {
			reached <- connection
		}
	}()
	port := portOn(t, (&recordingDial{to: silent.Addr().(*net.TCPAddr).AddrPort()}).dial)

	connection := porttest.Dial(t, port.Address())
	if _, err = io.WriteString(connection, "GET http://example.com/ HTTP/1.1\r\nHost: example.com\r\n"+
		"Proxy-Authorization: "+porttest.Basic("user", "secret")+"\r\n\r\n"); err != nil {
		t.Fatalf("the request was not sent: %v", err)
	}
	select {
	case far := <-reached:
		defer far.Close()
	case <-time.After(5 * time.Second):
		t.Fatal("the request never reached the server")
	}

	porttest.ClosesPromptly(t, port.Close)
}

func TestClosingThePortEndsAnHTTPDialInFlight(t *testing.T) {
	dial := &hangingDial{asked: make(chan struct{}, 1)}
	port := portOn(t, dial.dial)
	connection := porttest.Dial(t, port.Address())
	head := "CONNECT 192.0.2.1:443 HTTP/1.1\r\nHost: 192.0.2.1:443\r\n" +
		"Proxy-Authorization: " + porttest.Basic("user", "secret") + "\r\n\r\n"
	if _, err := io.WriteString(connection, head); err != nil {
		t.Fatalf("the request was not sent: %v", err)
	}
	<-dial.asked

	porttest.ClosesPromptly(t, port.Close)
}

// originAnswering is a server that reads one request head and leaves the rest
// of the exchange to answer.
func originAnswering(t *testing.T, answer func(net.Conn, *bufio.Reader)) netip.AddrPort {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("could not open the far side: %v", err)
	}
	t.Cleanup(func() { listener.Close() })
	go func() {
		connection, err := listener.Accept()
		if err != nil {
			return
		}
		defer connection.Close()
		reader := bufio.NewReader(connection)
		if _, err := http.ReadRequest(reader); err != nil {
			return
		}
		answer(connection, reader)
	}()
	return listener.Addr().(*net.TCPAddr).AddrPort()
}

func TestACallerWaitingForContinueGetsIt(t *testing.T) {
	far := originAnswering(t, func(connection net.Conn, reader *bufio.Reader) {
		if _, err := io.WriteString(connection, "HTTP/1.1 100 Continue\r\n\r\n"); err != nil {
			return
		}
		body := make([]byte, 4)
		if _, err := io.ReadFull(reader, body); err != nil {
			return
		}
		_, _ = io.WriteString(connection, "HTTP/1.1 200 OK\r\nContent-Length: 4\r\nConnection: close\r\n\r\n"+string(body))
	})
	port := portOn(t, (&recordingDial{to: far}).dial)

	response, connection, reader := porttest.HTTP(t, port.Address(), "POST http://example.com/upload HTTP/1.1\r\n"+
		"Host: example.com\r\nContent-Length: 4\r\nExpect: 100-continue\r\n"+
		"Proxy-Authorization: "+porttest.Basic("user", "secret")+"\r\n\r\n")
	if response.StatusCode != http.StatusContinue {
		t.Fatalf("status = %d, want 100 before the body", response.StatusCode)
	}
	if _, err := io.WriteString(connection, "data"); err != nil {
		t.Fatalf("the body was not sent: %v", err)
	}
	final, err := http.ReadResponse(reader, nil)
	if err != nil {
		t.Fatalf("no answer after the body: %v", err)
	}
	body, err := io.ReadAll(final.Body)
	if final.StatusCode != http.StatusOK || string(body) != "data" {
		t.Errorf("the upload was answered %d %q (%v), want 200 with the body", final.StatusCode, body, err)
	}
}

func TestAServerRefusingAnUploadIsHeardBeforeItsEnd(t *testing.T) {
	far := originAnswering(t, func(connection net.Conn, _ *bufio.Reader) {
		_, _ = io.WriteString(connection, "HTTP/1.1 413 Content Too Large\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
	})
	port := portOn(t, (&recordingDial{to: far}).dial)

	response, _, _ := porttest.HTTP(t, port.Address(), "POST http://example.com/upload HTTP/1.1\r\n"+
		"Host: example.com\r\nContent-Length: 1048576\r\n"+
		"Proxy-Authorization: "+porttest.Basic("user", "secret")+"\r\n\r\n")

	if response.StatusCode != http.StatusRequestEntityTooLarge {
		t.Errorf("status = %d, want 413 while the body is still owed", response.StatusCode)
	}
	porttest.ClosesPromptly(t, port.Close)
}
