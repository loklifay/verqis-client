package enginecommon

import (
	"encoding/binary"
	"errors"
	"fmt"
	"io"
)

// MaxFramed is what a two-byte length prefix can describe, and therefore the
// largest message this framing carries.
const MaxFramed = 65535

// ErrEmptyMessage is a frame that announces no bytes. An empty DNS message is
// neither a query nor an answer, and reading on would block for the next frame.
var ErrEmptyMessage = errors.New("enginecommon: an empty message")

// ReadFramed reads one message out of the two-byte big-endian length prefix DNS
// over a stream is framed with (RFC 7766 §4.2.2).
func ReadFramed(reader io.Reader) ([]byte, error) {
	var length [2]byte
	if _, err := io.ReadFull(reader, length[:]); err != nil {
		return nil, fmt.Errorf("read the length of a message: %w", err)
	}
	size := int(binary.BigEndian.Uint16(length[:]))
	if size == 0 {
		return nil, ErrEmptyMessage
	}
	message := make([]byte, size)
	if _, err := io.ReadFull(reader, message); err != nil {
		return nil, fmt.Errorf("read a message: %w", err)
	}
	return message, nil
}

// WriteFramed writes one message with that prefix, in one call: two writes
// would let a reader see a length with nothing behind it yet.
func WriteFramed(writer io.Writer, message []byte) error {
	if len(message) > MaxFramed {
		return fmt.Errorf("a message of %d bytes does not fit a length prefix", len(message))
	}
	framed := make([]byte, 2+len(message))
	binary.BigEndian.PutUint16(framed[:2], uint16(len(message)))
	copy(framed[2:], message)
	if _, err := writer.Write(framed); err != nil {
		return fmt.Errorf("write a message: %w", err)
	}
	return nil
}

// ExchangeFramed writes one query and reads one answer. Deadline, cancellation and the stream stay the caller's.
func ExchangeFramed(stream io.ReadWriter, query []byte) ([]byte, error) {
	if err := WriteFramed(stream, query); err != nil {
		return nil, err
	}
	return ReadFramed(stream)
}
