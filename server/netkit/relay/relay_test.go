package relay

import (
	"bytes"
	"errors"
	"io"
	"net"
	"os"
	"strings"
	"testing"
	"time"
)

func TestCopyMovesTheStreamAndCountsIt(t *testing.T) {
	buffers := NewBuffers(64)
	payload := strings.Repeat("verqis", 500)

	var arrived bytes.Buffer
	count, _ := buffers.Copy(&arrived, strings.NewReader(payload))

	if count != int64(len(payload)) {
		t.Errorf("%d bytes were counted instead of %d", count, len(payload))
	}
	if arrived.String() != payload {
		t.Error("what arrived is not what was sent")
	}
}

// eager is a destination that would rather read the source itself, which is
// what a [net.Conn] does.
type eager struct {
	written bytes.Buffer
	read    bool
}

func (e *eager) Write(data []byte) (int, error) { return e.written.Write(data) }

func (e *eager) ReadFrom(source io.Reader) (int64, error) {
	e.read = true
	return io.Copy(&e.written, source)
}

// [io.CopyBuffer] prefers the destination's ReadFrom, which drops the pooled
// buffer and allocates one per flow. The bytes arrive either way.
func TestCopyKeepsTheDestinationFromReadingForItself(t *testing.T) {
	buffers := NewBuffers(64)
	destination := &eager{}

	if count, _ := buffers.Copy(destination, strings.NewReader("verqis")); count != 6 {
		t.Errorf("%d bytes were counted instead of six", count)
	}
	if destination.read {
		t.Error("the destination read the source itself, past the pooled buffer")
	}
	if destination.written.String() != "verqis" {
		t.Error("what arrived is not what was sent")
	}
}

// measuring records the largest write it was given.
type measuring struct{ largest int }

func (m *measuring) Write(data []byte) (int, error) {
	m.largest = max(m.largest, len(data))
	return len(data), nil
}

// A source that writes for itself, as a TCP connection does, takes precedence
// over the buffer in [io.CopyBuffer] just as a destination that reads for
// itself does. A write larger than the pooled buffer is the sign it did.
func TestCopyKeepsTheSourceFromWritingForItself(t *testing.T) {
	buffers := NewBuffers(64)
	destination := &measuring{}

	count, err := buffers.Copy(destination, strings.NewReader(strings.Repeat("v", 4096)))
	if count != 4096 || err != nil {
		t.Fatalf("copied %d bytes with %v", count, err)
	}
	if destination.largest > 64 {
		t.Errorf("a write of %d bytes went past the pooled buffer of 64", destination.largest)
	}
}

// resetting is a source that fails rather than ending, as a connection does on
// a reset.
type resetting struct{}

func (resetting) Read([]byte) (int, error) { return 0, errors.New("the connection was reset") }

// A caller tells an end of stream from a reset by the error, so the error has to
// reach it rather than being dropped with the pooled buffer.
func TestCopyReportsAReadError(t *testing.T) {
	buffers := NewBuffers(64)

	var arrived bytes.Buffer
	if _, err := buffers.Copy(&arrived, resetting{}); err == nil {
		t.Error("a reset was reported as a clean end of stream")
	}
}

// halfCloser is a connection that can say «nothing more from this side».
type halfCloser struct {
	bytes.Buffer
	readClosed  bool
	writeClosed bool
}

func (h *halfCloser) CloseRead() error {
	h.readClosed = true
	return nil
}

func (h *halfCloser) CloseWrite() error {
	h.writeClosed = true
	return errors.New("the far end had already gone")
}

func TestTheHalfCloseReachesAConnectionThatKnowsIt(t *testing.T) {
	connection := &halfCloser{}

	if !CloseRead(connection) {
		t.Error("a connection that can half-close a read was said to be unable to")
	}
	if !connection.readClosed {
		t.Error("the read was not half-closed")
	}

	// The answer says whether the connection knows the method, not whether the far end heard it.
	if !CloseWrite(connection) {
		t.Error("a half-close the connection accepted was reported as impossible")
	}
	if !connection.writeClosed {
		t.Error("the write was not half-closed")
	}
}

func TestAConnectionWithoutAHalfCloseSaysSo(t *testing.T) {
	var plain bytes.Buffer

	if CloseRead(&plain) {
		t.Error("a half-close was claimed on a connection that has none")
	}
	if CloseWrite(&plain) {
		t.Error("a half-close was claimed on a connection that has none")
	}
}

// connected answers the two ends of one loopback TCP connection.
func connected(t *testing.T) (*net.TCPConn, *net.TCPConn) {
	t.Helper()
	listener, err := net.ListenTCP("tcp", &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	dialled, err := net.DialTCP("tcp", nil, listener.Addr().(*net.TCPAddr))
	if err != nil {
		t.Fatal(err)
	}
	accepted, err := listener.AcceptTCP()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_ = dialled.Close()
		_ = accepted.Close()
	})
	return dialled, accepted
}

// An application that half-closes after its request still hears the whole
// answer, and the end of the answer reaches it as the end of the stream.
func TestPipeCarriesAHalfClosedRequestAndItsAnswer(t *testing.T) {
	application, near := connected(t)
	far, server := connected(t)
	go func() {
		request, _ := io.ReadAll(server)
		_, _ = server.Write(append([]byte("answer to "), request...))
		_ = server.Close()
	}()

	done := make(chan [2]int64, 1)
	go func() {
		toFar, toNear := NewBuffers(64).Pipe(near, far, nil, nil, time.Minute)
		done <- [2]int64{toFar, toNear}
	}()
	_, _ = application.Write([]byte("ping"))
	_ = application.CloseWrite()
	_ = application.SetReadDeadline(time.Now().Add(5 * time.Second))
	answer, err := io.ReadAll(application)

	if err != nil || string(answer) != "answer to ping" {
		t.Fatalf("the application read %q, %v", answer, err)
	}
	if counts := <-done; counts != [2]int64{4, 14} {
		t.Errorf("counted %v, want 4 out and 14 back", counts)
	}
}

// A reset on one side ends the other at once: a direction blocked on a read
// that will never return is not left holding the flow.
func TestPipeClosesBothSidesOnAFailure(t *testing.T) {
	application, near := connected(t)
	far, server := connected(t)

	done := make(chan struct{})
	go func() {
		defer close(done)
		NewBuffers(64).Pipe(near, far, nil, nil, time.Minute)
	}()
	_ = server.SetLinger(0)
	_ = server.Close()

	_ = application.SetReadDeadline(time.Now().Add(5 * time.Second))
	if _, err := application.Read(make([]byte, 1)); errors.Is(err, os.ErrDeadlineExceeded) {
		t.Fatal("the application was left waiting on a flow whose far side was reset")
	}
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("the pipe did not end")
	}
}

// An application that half-closes and never reads the answer does not hold
// the flow past the linger: the write to it is bounded as the read from the
// server is.
func TestTheLingerEndsAWriteNobodyReads(t *testing.T) {
	application, near := connected(t)
	far, server := connected(t)
	_ = near.SetWriteBuffer(4096)
	_ = application.SetReadBuffer(4096)
	go func() {
		_, _ = io.ReadAll(server)
		_, _ = server.Write(make([]byte, 16<<20))
	}()

	done := make(chan struct{})
	go func() {
		defer close(done)
		NewBuffers(64).Pipe(near, far, nil, nil, 50*time.Millisecond)
	}()
	_ = application.CloseWrite()

	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("the pipe went on writing to an application that stopped reading")
	}
}
