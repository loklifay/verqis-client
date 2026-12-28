// Package dpiprobe reads the page a DPI probe asks for after its handshake.
// The Android router and the Windows service both judge a candidate by it, so
// a candidate the one calls working the other does not call broken.
package dpiprobe

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"time"
)

const (
	// Threshold is how far the answer is read before the candidate is a success, past the 16-24 KiB where
	// the filter freezes a connection whose evasion it noticed. It counts the wire's bytes, headers too.
	Threshold = 64 * 1024

	// StallTimeout is how long the answer may make no progress before the
	// connection counts as frozen: a freeze leaves it open and silent, never
	// reset, so the stall is what tells the two apart.
	StallTimeout = 4 * time.Second

	// Junk headers as CURL_PAD of blockcheck2 adds them: the freeze counts both directions, a short page would pass.
	requestPadding = 24 * 1024

	// At most this much in one header, well under the 8 KiB a common server takes in a line.
	paddingPerHeader = 4000

	// Interim answers read before the final one.
	interimAtMost = 5
)

var (
	// ErrFrozen is an answer that stalled before its end and the threshold.
	ErrFrozen = errors.New("the connection froze mid-body after the handshake")

	// ErrCutShort is an answer that ended or was reset before its own framing
	// said it was whole.
	ErrCutShort = errors.New("the answer ended before it was whole")
)

// errEnough ends the read once the threshold is past.
var errEnough = errors.New("read past the threshold")

var errInterim = errors.New("only interim answers came")

// Reply is what the answer's head said, whether or not its body then came.
type Reply struct {
	// The server offered HTTP/3 in Alt-Svc: a QUIC Initial it leaves without
	// an answer is one the network silenced, not one it never takes.
	HTTP3 bool
}

// ReadPastFreeze asks for a page and reads until the answer is whole by its own framing or the threshold is past.
// The certificate was verified before, so a whole answer is the real server's, not an injected page, and a short
// page that completes is a success. A stall is [ErrFrozen], an end inside the answer is [ErrCutShort].
func ReadPastFreeze(ctx context.Context, connection net.Conn, name string) (Reply, error) {
	request := "GET / HTTP/1.1\r\nHost: " + name + "\r\n" +
		"User-Agent: Mozilla/5.0\r\nAccept: */*\r\n" +
		"Range: bytes=0-" + fmt.Sprint(Threshold-1) + "\r\n" +
		padding() + "Connection: close\r\n\r\n"
	if err := connection.SetWriteDeadline(cappedBy(ctx, StallTimeout)); err != nil {
		return Reply{}, err
	}
	if _, err := connection.Write([]byte(request)); err != nil {
		if timedOut(err) {
			return Reply{}, fmt.Errorf("%w: the request stalled", ErrFrozen)
		}
		return Reply{}, err
	}

	wire := &wireReader{ctx: ctx, connection: connection}
	var reply Reply
	response, err := finalResponse(bufio.NewReader(wire))
	if err == nil {
		reply.HTTP3 = offersHTTP3(response.Header.Values("Alt-Svc"))
		_, err = io.Copy(io.Discard, response.Body)
		_ = response.Body.Close()
	}
	return reply, wire.judge(err)
}

// finalResponse reads past the interim answers, 103 Early Hints among them: each is whole by its
// own framing, while the page may still never come.
func finalResponse(wire *bufio.Reader) (*http.Response, error) {
	for range interimAtMost + 1 {
		response, err := http.ReadResponse(wire, nil)
		if err != nil || response.StatusCode >= 200 || response.StatusCode == http.StatusSwitchingProtocols {
			return response, err
		}
	}
	return nil, errInterim
}

// offersHTTP3 answers whether an Alt-Svc value names the final `h3`, the one
// the probe's Initial speaks. Drafts and `clear` do not count.
func offersHTTP3(values []string) bool {
	for _, value := range values {
		for alternative := range strings.SplitSeq(value, ",") {
			protocol, _, _ := strings.Cut(strings.TrimSpace(alternative), "=")
			if strings.Trim(strings.TrimSpace(protocol), `"`) == "h3" {
				return true
			}
		}
	}
	return false
}

// wireReader gives every read its own stall deadline and counts what came. The
// first failure is final: a later read would wait out another stall.
type wireReader struct {
	ctx        context.Context
	connection net.Conn
	total      int
	failure    error
}

func (r *wireReader) Read(buffer []byte) (int, error) {
	if r.failure != nil {
		return 0, r.failure
	}
	if r.total >= Threshold {
		return 0, errEnough
	}
	if err := r.connection.SetReadDeadline(cappedBy(r.ctx, StallTimeout)); err != nil {
		return 0, err
	}
	count, err := r.connection.Read(buffer)
	r.total += count
	r.failure = err
	return count, err
}

func (r *wireReader) judge(err error) error {
	switch {
	case err == nil || errors.Is(err, errEnough):
		return nil
	case timedOut(err):
		return fmt.Errorf("%w: %d bytes then silence", ErrFrozen, r.total)
	case r.total == 0:
		return err
	default:
		return fmt.Errorf("%w: %d bytes, then %v", ErrCutShort, r.total, err)
	}
}

func timedOut(err error) bool {
	var netErr net.Error
	return errors.As(err, &netErr) && netErr.Timeout()
}

// padding is [requestPadding] bytes of headers no server reads.
func padding() string {
	var headers strings.Builder
	for index, left := 0, requestPadding; left > 0; index++ {
		prefix := fmt.Sprintf("X-Pad-%d: ", index)
		value := min(paddingPerHeader, max(left-len(prefix)-2, 1))
		headers.WriteString(prefix)
		headers.WriteString(strings.Repeat("a", value))
		headers.WriteString("\r\n")
		left -= len(prefix) + value + 2
	}
	return headers.String()
}

// cappedBy is [window] from now, or the context's own deadline where that
// comes first, so a read never waits past the budget the whole probe was given.
func cappedBy(ctx context.Context, window time.Duration) time.Time {
	deadline := time.Now().Add(window)
	if ctxDeadline, ok := ctx.Deadline(); ok && ctxDeadline.Before(deadline) {
		return ctxDeadline
	}
	return deadline
}
