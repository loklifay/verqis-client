package enginecommon

import (
	"bytes"
	"errors"
	"io"
	"strings"
	"testing"
)

func TestAFramedMessageComesBackAsItWent(t *testing.T) {
	for _, message := range [][]byte{[]byte("a"), bytes.Repeat([]byte{0xAB}, MaxFramed)} {
		var wire bytes.Buffer
		if err := WriteFramed(&wire, message); err != nil {
			t.Fatalf("write %d bytes: %v", len(message), err)
		}
		read, err := ReadFramed(&wire)
		if err != nil {
			t.Fatalf("read %d bytes: %v", len(message), err)
		}
		if !bytes.Equal(read, message) {
			t.Fatalf("read %d bytes, wrote %d", len(read), len(message))
		}
	}
}

func TestAFrameThatAnnouncesNothingIsRefused(t *testing.T) {
	_, err := ReadFramed(bytes.NewReader([]byte{0, 0}))
	if !errors.Is(err, ErrEmptyMessage) {
		t.Fatalf("read an empty frame: %v", err)
	}
}

func TestAMessageTooLongForThePrefixIsRefused(t *testing.T) {
	err := WriteFramed(io.Discard, make([]byte, MaxFramed+1))
	if err == nil || !strings.Contains(err.Error(), "does not fit") {
		t.Fatalf("write a message past the prefix: %v", err)
	}
}

func TestAFrameCutShortIsRefused(t *testing.T) {
	if _, err := ReadFramed(bytes.NewReader([]byte{0, 4, 1, 2})); err == nil {
		t.Fatal("read a frame cut short without an error")
	}
}

type refusingWrites struct{ reads int }

func (s *refusingWrites) Write([]byte) (int, error) { return 0, io.ErrClosedPipe }

func (s *refusingWrites) Read([]byte) (int, error) {
	s.reads++
	return 0, io.EOF
}

func TestAnExchangeWhoseQueryIsRefusedReadsNothing(t *testing.T) {
	stream := &refusingWrites{}
	if _, err := ExchangeFramed(stream, []byte("query")); !errors.Is(err, io.ErrClosedPipe) {
		t.Fatalf("exchange over a stream refusing writes: %v", err)
	}
	if stream.reads != 0 {
		t.Fatalf("the stream was read %d times", stream.reads)
	}
}
