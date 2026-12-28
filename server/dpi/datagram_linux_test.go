//go:build linux

package dpi

import (
	"bytes"
	"testing"
)

// A connected datagram socket is written the way a datagram is: the fake goes
// ahead of the first one, and a DTLS hello, which opens with the byte of a TLS
// record, is not held or cut as if it were a stream.
func TestAConnectedDatagramSocketIsWrittenAsADatagram(t *testing.T) {
	near, far := connectedPair(t)
	wrapped := NewDatagramConn(near, Strategy{
		TLS:      Stream{Split: markers(t, "1")},
		Datagram: Datagram{Fake: &Fake{Payload: "zero"}},
	}, nil, nil, nil)
	hello := append([]byte{0x16, 0xfe, 0xfd}, bytes.Repeat([]byte{1}, 60)...)

	if _, err := wrapped.Write(hello); err != nil {
		t.Fatal(err)
	}
	buffer := make([]byte, 128)
	for index, want := range [][]byte{make([]byte, len(hello)), hello} {
		count, err := far.Read(buffer)
		if err != nil {
			t.Fatalf("datagram %d never came: %v", index, err)
		}
		if !bytes.Equal(buffer[:count], want) {
			t.Errorf("datagram %d was %x", index, buffer[:count])
		}
	}
}
