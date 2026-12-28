package pqpsk

import (
	"encoding/binary"
	"errors"
	"fmt"
	"io"
)

type Kind byte

const (
	// KindOffer carries the version, the ephemeral public key and the
	// encapsulation key.
	KindOffer Kind = 1
	// KindAnswer carries the ciphertext.
	KindAnswer Kind = 2
	// KindConfirm is sent under the ephemeral key, KindConfirmed answers it
	// once the addresses of the client are on the ephemeral peer.
	KindConfirm   Kind = 3
	KindConfirmed Kind = 4
	// KindRefusal carries one byte of [Refusal].
	KindRefusal Kind = 0x7f
)

// Refusal is why the answering side would not take part.
type Refusal byte

const (
	RefusedVersion Refusal = 1
	RefusedUnknown Refusal = 2
	RefusedExpired Refusal = 3
)

// maxFrame bounds what a reader allocates for a peer it has not trusted yet.
// The largest real frame is an offer, 1217 bytes.
const maxFrame = 2048

var ErrFrameSize = errors.New("pqpsk: frame too large")

// WriteFrame sends one frame: the kind, a big-endian length and the payload.
func WriteFrame(writer io.Writer, kind Kind, payload []byte) error {
	if len(payload) > maxFrame {
		return ErrFrameSize
	}
	frame := make([]byte, 3, 3+len(payload))
	frame[0] = byte(kind)
	binary.BigEndian.PutUint16(frame[1:], uint16(len(payload)))
	frame = append(frame, payload...)
	_, err := writer.Write(frame)
	return err
}

// ReadFrame reads one frame. A short read is an error, never a partial frame.
func ReadFrame(reader io.Reader) (Kind, []byte, error) {
	var head [3]byte
	if _, err := io.ReadFull(reader, head[:]); err != nil {
		return 0, nil, fmt.Errorf("pqpsk: read a frame: %w", err)
	}
	length := int(binary.BigEndian.Uint16(head[1:]))
	if length > maxFrame {
		return 0, nil, ErrFrameSize
	}
	payload := make([]byte, length)
	if _, err := io.ReadFull(reader, payload); err != nil {
		return 0, nil, fmt.Errorf("pqpsk: read a frame: %w", err)
	}
	return Kind(head[0]), payload, nil
}
