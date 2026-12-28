// Package porttest speaks to a proxy port the way a caller would, for the tests
// of the port and of both platforms that put something behind it.
package porttest

import (
	"bufio"
	"encoding/base64"
	"encoding/binary"
	"io"
	"net"
	"net/http"
	"net/netip"
	"sync"
	"testing"
	"time"

	"verqis.local/netkit/socks5"
)

// MaxDatagram is room for any datagram an association carries.
const MaxDatagram = 64 * 1024

// EchoServer is the far side of a flow: whatever it is sent, it sends back.
func EchoServer(t *testing.T) netip.AddrPort {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("could not open the far side: %v", err)
	}
	t.Cleanup(func() { listener.Close() })

	go func() {
		for {
			connection, err := listener.Accept()
			if err != nil {
				return
			}
			go func() {
				defer connection.Close()
				_, _ = io.Copy(connection, connection)
			}()
		}
	}()
	return listener.Addr().(*net.TCPAddr).AddrPort()
}

// UDPEchoServer is the far side of an association.
func UDPEchoServer(t *testing.T) netip.AddrPort {
	t.Helper()
	socket, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatalf("could not open the far side: %v", err)
	}
	t.Cleanup(func() { socket.Close() })

	go func() {
		buffer := make([]byte, MaxDatagram)
		for {
			count, from, err := socket.ReadFromUDPAddrPort(buffer)
			if err != nil {
				return
			}
			_, _ = socket.WriteToUDPAddrPort(buffer[:count], from)
		}
	}()
	return socket.LocalAddr().(*net.UDPAddr).AddrPort()
}

// HTTPServer is the far side of a forwarded request: it answers «ok» and keeps
// the request it was sent.
func HTTPServer(t *testing.T) (netip.AddrPort, func() *http.Request) {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("could not open the far side: %v", err)
	}
	t.Cleanup(func() { listener.Close() })

	var mutex sync.Mutex
	var seen *http.Request
	go func() {
		for {
			connection, err := listener.Accept()
			if err != nil {
				return
			}
			go func() {
				defer connection.Close()
				request, err := http.ReadRequest(bufio.NewReader(connection))
				if err != nil {
					return
				}
				mutex.Lock()
				seen = request
				mutex.Unlock()
				_, _ = io.WriteString(connection, "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
			}()
		}
	}()
	return listener.Addr().(*net.TCPAddr).AddrPort(), func() *http.Request {
		mutex.Lock()
		defer mutex.Unlock()
		return seen
	}
}

// Basic is the header a browser sends once somebody has typed the password
// into the prompt a 407 raised.
func Basic(user, password string) string {
	return "Basic " + base64.StdEncoding.EncodeToString([]byte(user+":"+password))
}

// Dial opens a connection to the port with a deadline a test cannot hang past.
func Dial(t *testing.T, port netip.AddrPort) net.Conn {
	t.Helper()
	connection, err := net.DialTimeout("tcp", port.String(), 2*time.Second)
	if err != nil {
		t.Fatalf("the port did not answer: %v", err)
	}
	t.Cleanup(func() { connection.Close() })
	if err = connection.SetDeadline(time.Now().Add(5 * time.Second)); err != nil {
		t.Fatalf("no deadline: %v", err)
	}
	return connection
}

// Knock sends the method and the credentials, and answers with
// [socks5.ReplySucceeded] once both were accepted.
func Knock(t *testing.T, port netip.AddrPort, user, password string) (net.Conn, byte) {
	t.Helper()
	connection := Dial(t, port)
	if _, err := connection.Write([]byte{socks5.Version5, 1, socks5.MethodUserPassword}); err != nil {
		t.Fatalf("the greeting was not sent: %v", err)
	}
	answer := make([]byte, 2)
	if _, err := io.ReadFull(connection, answer); err != nil {
		t.Fatalf("no answer to the greeting: %v", err)
	}
	if answer[1] != socks5.MethodUserPassword {
		return connection, socks5.MethodNotAcceptable
	}
	if _, err := connection.Write(Credentials(user, password)); err != nil {
		t.Fatalf("the credentials were not sent: %v", err)
	}
	if _, err := io.ReadFull(connection, answer); err != nil {
		t.Fatalf("no answer to the credentials: %v", err)
	}
	if answer[1] != 0 {
		return connection, socks5.ReplyNotAllowed
	}
	return connection, socks5.ReplySucceeded
}

// Credentials is the RFC 1929 message for a user and a password.
func Credentials(user, password string) []byte {
	message := []byte{socks5.AuthVersion, byte(len(user))}
	message = append(message, user...)
	message = append(message, byte(len(password)))
	return append(message, password...)
}

// Request is a SOCKS5 request for one command and target.
func Request(command byte, where socks5.Target) []byte {
	// A datagram header is three bytes and then the address, as a request is.
	return append([]byte{socks5.Version5, command, 0x00}, socks5.EncodeDatagram(where, nil)[3:]...)
}

// Ask sends one request and reads the reply with its bound address.
func Ask(t *testing.T, connection net.Conn, command byte, where socks5.Target) (byte, netip.AddrPort) {
	t.Helper()
	if _, err := connection.Write(Request(command, where)); err != nil {
		t.Fatalf("the request was not sent: %v", err)
	}
	reply := make([]byte, 4)
	if _, err := io.ReadFull(connection, reply); err != nil {
		t.Fatalf("no answer to the request: %v", err)
	}
	size := 4
	if reply[3] == 0x04 {
		size = 16
	}
	rest := make([]byte, size+2)
	if _, err := io.ReadFull(connection, rest); err != nil {
		t.Fatalf("the bound address was cut short: %v", err)
	}
	bound, ok := netip.AddrFromSlice(rest[:size])
	if !ok {
		t.Fatalf("the reply named no address: %x", rest)
	}
	return reply[1], netip.AddrPortFrom(bound.Unmap(), binary.BigEndian.Uint16(rest[size:]))
}

// Speak walks the whole handshake of a connect and answers with the reply code
// and the connection, so a test can go on using it.
func Speak(t *testing.T, port netip.AddrPort, user, password string, where socks5.Target) (net.Conn, byte) {
	t.Helper()
	connection, code := Knock(t, port, user, password)
	if code != socks5.ReplySucceeded {
		return connection, code
	}
	code, _ = Ask(t, connection, socks5.CommandConnect, where)
	return connection, code
}

// Associate walks the handshake of an association and answers with the reply
// code and the address datagrams go to.
func Associate(t *testing.T, port netip.AddrPort, user, password string, from socks5.Target) (net.Conn, byte, netip.AddrPort) {
	t.Helper()
	connection, code := Knock(t, port, user, password)
	if code != socks5.ReplySucceeded {
		return connection, code, netip.AddrPort{}
	}
	code, bound := Ask(t, connection, socks5.CommandAssociate, from)
	return connection, code, bound
}

// HTTP sends a raw request head and reads the answer, handing back the
// connection and its reader so a test can go on using the flow.
func HTTP(t *testing.T, port netip.AddrPort, head string) (*http.Response, net.Conn, *bufio.Reader) {
	t.Helper()
	connection := Dial(t, port)
	if _, err := io.WriteString(connection, head); err != nil {
		t.Fatalf("the request was not sent: %v", err)
	}
	reader := bufio.NewReader(connection)
	response, err := http.ReadResponse(reader, nil)
	if err != nil {
		t.Fatalf("no answer to the request: %v", err)
	}
	return response, connection, reader
}

// ClosesPromptly fails when Close waits on a flow or a dial instead of ending it.
func ClosesPromptly(t *testing.T, shut func()) {
	t.Helper()
	closed := make(chan struct{})
	go func() {
		shut()
		close(closed)
	}()
	select {
	case <-closed:
	case <-time.After(5 * time.Second):
		t.Fatal("Close waited on a flow nobody was going to end")
	}
}
