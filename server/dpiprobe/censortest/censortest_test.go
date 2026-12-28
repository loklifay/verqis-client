package censortest

import (
	"errors"
	"io"
	"net"
	"os"
	"testing"
	"time"
)

// echoing is an upstream that sends back what it is sent.
func echoing(t *testing.T) string {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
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
	return listener.Addr().String()
}

func dialled(t *testing.T, address string) net.Conn {
	t.Helper()
	connection, err := net.Dial("tcp", address)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { connection.Close() })
	return connection
}

// echoed sends [size] bytes and answers how many of them came back.
func echoed(t *testing.T, connection net.Conn, size int) int {
	t.Helper()
	if _, err := connection.Write(make([]byte, size)); err != nil {
		t.Fatal(err)
	}
	_ = connection.SetReadDeadline(time.Now().Add(300 * time.Millisecond))
	count, err := io.ReadFull(connection, make([]byte, size))
	if err != nil && !errors.Is(err, os.ErrDeadlineExceeded) {
		t.Fatalf("the connection ended with %v, want it held", err)
	}
	return count
}

func TestTheBudgetCountsBothDirections(t *testing.T) {
	upstream := echoing(t)

	if got := echoed(t, dialled(t, Counting(t, upstream, 1000)), 500); got != 500 {
		t.Errorf("%d bytes came back inside the budget, want 500", got)
	}
	if got := echoed(t, dialled(t, Counting(t, upstream, 999)), 500); got != 0 {
		t.Errorf("%d bytes came back past the budget of both ways, want none", got)
	}
	if got := echoed(t, dialled(t, Counting(t, upstream, 499)), 500); got != 0 {
		t.Errorf("%d bytes came back past the budget of one way, want none", got)
	}
}

func TestAFreezeCountsOnlyWhatComesBack(t *testing.T) {
	connection := dialled(t, Freezing(t, echoing(t), 600))

	if got := echoed(t, connection, 500); got != 500 {
		t.Errorf("%d bytes came back inside the budget, want 500", got)
	}
	if got := echoed(t, connection, 500); got != 500 {
		t.Errorf("%d bytes came back of the piece that crosses the budget, want 500", got)
	}
	if got := echoed(t, connection, 500); got != 0 {
		t.Errorf("%d bytes came back after the freeze, want none", got)
	}
}

// The cleanup waits for both directions, so the end of the inner test is theirs too.
func TestTheEndOfTheTestLetsGoOfEveryConnection(t *testing.T) {
	upstream := echoing(t)
	var held, idle net.Conn
	t.Run("a session", func(inner *testing.T) {
		held = dialled(t, Counting(inner, upstream, 1))
		idle = dialled(t, Counting(inner, upstream, 1000))
		if got := echoed(inner, held, 500); got != 0 {
			inner.Errorf("%d bytes came back past the budget, want none", got)
		}
		if got := echoed(inner, idle, 100); got != 100 {
			inner.Errorf("%d bytes came back inside the budget, want 100", got)
		}
	})

	for name, connection := range map[string]net.Conn{"held": held, "idle": idle} {
		_ = connection.SetReadDeadline(time.Now().Add(5 * time.Second))
		if _, err := connection.Read(make([]byte, 1)); err == nil || errors.Is(err, os.ErrDeadlineExceeded) {
			t.Errorf("the %s connection was left open: %v", name, err)
		}
	}
}
