//go:build linux

package dpi

import (
	"bytes"
	"io"
	"net"
	"testing"
	"time"
)

// Only a real socket shows that out-of-band data does not corrupt the stream:
// the receiver discards the urgent byte and reads the one re-sent plainly.
func TestOutOfBandDataLeavesTheStreamWholeOnARealSocket(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("no listener: %v", err)
	}
	defer listener.Close()

	received := make(chan []byte, 1)
	go func() {
		server, err := listener.Accept()
		if err != nil {
			received <- nil
			return
		}
		defer server.Close()
		_ = server.SetReadDeadline(time.Now().Add(3 * time.Second))
		all, _ := io.ReadAll(server)
		received <- all
	}()

	client, err := net.Dial("tcp", listener.Addr().String())
	if err != nil {
		t.Fatalf("no client: %v", err)
	}
	defer client.Close()

	payload := []byte(request)
	plan := Stream{Split: markers(t, "midsld"), OutOfBandData: true}
	transport := NewTransport(client)
	if controllable, ok := transport.(Controllable); ok && !controllable.Controllable() {
		t.Skip("this socket cannot be controlled")
	}
	if _, err := plan.Apply(transport, payload, "www.example.com", PayloadHTTP); err != nil {
		t.Fatalf("applying the strategy: %v", err)
	}
	if closer, ok := client.(interface{ CloseWrite() error }); ok {
		_ = closer.CloseWrite()
	}

	got := <-received
	if !bytes.Equal(got, payload) {
		t.Errorf("the server assembled %q, not the payload written", got)
	}
}
