package proxyport

import (
	"bufio"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"math"
	"net"
	"net/http"
	"net/netip"
	"net/textproto"
	"strconv"
	"strings"
	"sync/atomic"
	"time"

	"verqis.local/netkit/socks5"
)

// maxHead is how much a caller may send before its request is read whole. The
// SOCKS5 handshake is bounded by its own length bytes, a header is not, and in
// the sharing mode the port is open to a whole network before anybody has proved who they are.
const maxHead = 64 * 1024

var errHeadTooLarge = errors.New("the request head is larger than the port reads")

// realm is what a browser shows in the password prompt it raises on a 407.
const realm = "Verqis"

// hopHeaders belong to the connection with the caller and end at this port
// (RFC 9110 §7.6.1). Proxy-Authorization above all must not travel on to a server.
var hopHeaders = []string{
	"Connection",
	"Proxy-Connection",
	"Keep-Alive",
	"Proxy-Authenticate",
	"Proxy-Authorization",
	"Te",
	"Trailer",
	"Upgrade",
}

// peeked is a connection read through a buffer, so the first byte can be looked
// at without being taken: whatever the buffer holds past a request is the start
// of the flow and is relayed with it.
type peeked struct {
	net.Conn
	reader *bufio.Reader
}

func (p peeked) Read(into []byte) (int, error) { return p.reader.Read(into) }

func (p peeked) CloseWrite() error {
	closeWrite(p.Conn)
	return nil
}

// fence lets through at most [maxHead] bytes until it is lifted once the
// request has been read.
type fence struct {
	from io.Reader
	left int64
}

func (f *fence) Read(into []byte) (int, error) {
	if f.left <= 0 {
		return 0, errHeadTooLarge
	}
	if int64(len(into)) > f.left {
		into = into[:f.left]
	}
	count, err := f.from.Read(into)
	f.left -= int64(count)
	return count, err
}

func (f *fence) lift() { f.left = math.MaxInt64 }

func peek(connection net.Conn) (peeked, *fence) {
	head := &fence{from: connection, left: maxHead}
	return peeked{Conn: connection, reader: bufio.NewReader(head)}, head
}

// serveHTTP answers one request: a CONNECT becomes a relay like a SOCKS5 connect, an absolute `http://` request is
// forwarded as the last on its connection, as the next may be for another host. The port speaks HTTP because Chromium
// never sends a password to a SOCKS5 proxy (crbug 40323993), and a password is mandatory here.
func (p *Port) serveHTTP(caller peeked, head *fence, entry *admission) {
	request, err := http.ReadRequest(caller.reader)
	if err != nil {
		return
	}
	head.lift()

	credentials := request.Header.Get("Proxy-Authorization")
	user, password, _ := parseBasic(credentials)
	who, right := p.admits(user, password)
	if !right {
		// A browser asks without a password first, so only a wrong password that was sent is worth a line.
		if credentials != "" {
			p.Note("a caller was refused at the proxy port: the credentials did not match")
		}
		_ = writeStatus(caller, http.StatusProxyAuthRequired)
		return
	}
	ctx, end := p.begin(caller.Conn, who)
	defer end()
	where, err := targetOf(request)
	if err != nil {
		_ = writeStatus(caller, http.StatusBadRequest)
		return
	}
	if !entry.settle() {
		_ = writeStatus(caller, http.StatusServiceUnavailable)
		return
	}
	if err = caller.SetDeadline(time.Time{}); err != nil {
		return
	}

	far, err := p.open(ctx, where)
	if err != nil {
		_ = writeStatus(caller, statusFor(err))
		return
	}
	defer p.Release(far)
	defer far.Close()

	if request.Method == http.MethodConnect {
		if _, err = io.WriteString(caller, "HTTP/1.1 200 Connection established\r\n\r\n"); err != nil {
			return
		}
		p.relay(caller, far)
		return
	}
	dropHopHeaders(request)
	request.Close = true
	// The answer is relayed while the body goes out: a caller expecting 100 Continue sends none first, a refusal comes early.
	go func() {
		if err := request.Write(tally{far, &p.sent}); err != nil {
			closeWrite(far)
		}
	}()
	_, _ = relayBuffers.Copy(caller, counting{far, &p.received})
}

// dropHopHeaders removes the fixed hop-by-hop fields and every field the
// caller named in Connection, which end here as well (RFC 9110 §7.6.1).
func dropHopHeaders(request *http.Request) {
	for _, line := range request.Header.Values("Connection") {
		for _, name := range strings.Split(line, ",") {
			if name = textproto.TrimString(name); name != "" {
				request.Header.Del(name)
				delete(request.Trailer, http.CanonicalHeaderKey(name))
			}
		}
	}
	for _, name := range hopHeaders {
		request.Header.Del(name)
	}
}

// targetOf reads where a request points: the authority of a CONNECT, or the
// host of an absolute `http://` address. Anything else is a request meant for a
// server rather than for a proxy.
func targetOf(request *http.Request) (socks5.Target, error) {
	address := request.URL
	defaultPort := ""
	if request.Method != http.MethodConnect {
		if !address.IsAbs() || !strings.EqualFold(address.Scheme, "http") {
			return socks5.Target{}, socks5.ErrMalformed
		}
		defaultPort = "80"
	}
	host, port := address.Hostname(), address.Port()
	if port == "" {
		port = defaultPort
	}
	number, err := strconv.ParseUint(port, 10, 16)
	if host == "" || err != nil || number == 0 {
		return socks5.Target{}, socks5.ErrMalformed
	}
	where := socks5.Target{Port: uint16(number)}
	if parsed, err := netip.ParseAddr(host); err == nil {
		where.Address = parsed.Unmap()
	} else {
		where.Name = host
	}
	return where, nil
}

// parseBasic reads the credentials of a Basic challenge answer (RFC 7617).
func parseBasic(header string) (string, string, bool) {
	scheme, encoded, found := strings.Cut(header, " ")
	if !found || !strings.EqualFold(scheme, "Basic") {
		return "", "", false
	}
	decoded, err := base64.StdEncoding.DecodeString(strings.TrimSpace(encoded))
	if err != nil {
		return "", "", false
	}
	user, password, found := strings.Cut(string(decoded), ":")
	return user, password, found
}

func statusFor(err error) int {
	if errors.Is(err, ErrRefused) {
		return http.StatusForbidden
	}
	return http.StatusBadGateway
}

func writeStatus(to io.Writer, code int) error {
	var answer strings.Builder
	fmt.Fprintf(&answer, "HTTP/1.1 %d %s\r\n", code, http.StatusText(code))
	if code == http.StatusProxyAuthRequired {
		fmt.Fprintf(&answer, "Proxy-Authenticate: Basic realm=%q\r\n", realm)
	}
	answer.WriteString("Content-Length: 0\r\nConnection: close\r\n\r\n")
	_, err := io.WriteString(to, answer.String())
	return err
}

// tally is a writer that adds what it wrote to a counter. A forwarded request
// is written anew rather than copied, so this is the only side it can be
// counted on.
type tally struct {
	to    io.Writer
	total *atomic.Uint64
}

func (t tally) Write(data []byte) (int, error) {
	count, err := t.to.Write(data)
	t.total.Add(uint64(count))
	return count, err
}
