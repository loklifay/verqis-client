package pqpsk

import (
	"bytes"
	"errors"
	"testing"
)

func TestFramesSurviveTheTrip(t *testing.T) {
	var stream bytes.Buffer
	offer := append([]byte{Version}, bytes.Repeat([]byte{7}, 1184)...)
	if err := WriteFrame(&stream, KindOffer, offer); err != nil {
		t.Fatal(err)
	}
	if err := WriteFrame(&stream, KindRefusal, []byte{byte(RefusedExpired)}); err != nil {
		t.Fatal(err)
	}

	kind, payload, err := ReadFrame(&stream)
	if err != nil || kind != KindOffer || !bytes.Equal(payload, offer) {
		t.Fatalf("first frame = %d, %d bytes, %v", kind, len(payload), err)
	}
	kind, payload, err = ReadFrame(&stream)
	if err != nil || kind != KindRefusal || !bytes.Equal(payload, []byte{byte(RefusedExpired)}) {
		t.Fatalf("second frame = %d, %v, %v", kind, payload, err)
	}
}

func TestAFrameTooLargeIsNeitherWrittenNorRead(t *testing.T) {
	if err := WriteFrame(&bytes.Buffer{}, KindAnswer, make([]byte, maxFrame+1)); !errors.Is(err, ErrFrameSize) {
		t.Fatalf("WriteFrame = %v", err)
	}
	head := []byte{byte(KindAnswer), 0xff, 0xff}
	if _, _, err := ReadFrame(bytes.NewReader(head)); !errors.Is(err, ErrFrameSize) {
		t.Fatalf("ReadFrame = %v", err)
	}
}

func TestATruncatedFrameIsAnError(t *testing.T) {
	var stream bytes.Buffer
	if err := WriteFrame(&stream, KindAnswer, make([]byte, 64)); err != nil {
		t.Fatal(err)
	}
	if _, _, err := ReadFrame(bytes.NewReader(stream.Bytes()[:40])); err == nil {
		t.Fatal("a truncated frame was read")
	}
}
