package exchange

import (
	"context"
	"errors"
	"net"
	"testing"
	"time"
)

func TestASilentPeerIsLetGoOfWhenTheContextEnds(t *testing.T) {
	ours, theirs := net.Pipe()
	t.Cleanup(func() { theirs.Close() })
	ctx, cancel := context.WithCancel(context.Background())

	done := make(chan error, 1)
	go func() {
		_, err := Over(ctx, ours, func(connection net.Conn) (int, error) {
			return connection.Read(make([]byte, 1))
		})
		done <- err
	}()
	cancel()

	select {
	case err := <-done:
		if !errors.Is(err, context.Canceled) {
			t.Errorf("err = %v, want %v", err, context.Canceled)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("the read outlived the context")
	}
}

func TestAnAnswerBeforeTheEndLeavesTheConnectionOpen(t *testing.T) {
	ours, theirs := net.Pipe()
	t.Cleanup(func() { ours.Close(); theirs.Close() })
	go func() { _, _ = theirs.Write([]byte("a")) }()

	read, err := Over(context.Background(), ours, func(connection net.Conn) (int, error) {
		return connection.Read(make([]byte, 1))
	})

	if read != 1 || err != nil {
		t.Fatalf("Over() = %d, %v", read, err)
	}
	go func() { _, _ = theirs.Write([]byte("b")) }()
	if _, err := ours.Read(make([]byte, 1)); err != nil {
		t.Errorf("the connection was closed after its answer: %v", err)
	}
}
