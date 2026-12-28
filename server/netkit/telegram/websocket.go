package telegram

import (
	"bufio"
	"crypto/rand"
	"crypto/tls"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"slices"
	"strconv"
	"strings"
	"sync/atomic"
	"time"

	"verqis.local/netkit/failover"
)

const (
	opContinuation = 0x0
	opText         = 0x1
	opBinary       = 0x2
	opClose        = 0x8
	opPing         = 0x9
	opPong         = 0xa

	// A message larger than this is refused, as the endpoint carries MTProto packets.
	maxMessage = 16 * 1024 * 1024

	// How long a peer that takes nothing more holds up the end of a connection.
	closeTimeout = 5 * time.Second
)

// errRedirect is what a handshake answered with a 3xx carries, so the caller can
// tell a datacenter that moved from one that refused: the research on these
// endpoints is that an all-redirect answer means this datacenter has no relay.
var errRedirect = errors.New("the WebSocket endpoint answered with a redirect")

// webSocket is one client connection to a WebSocket endpoint over a stream the
// caller has already secured. A client masks what it sends, as the protocol
// requires, and unmasks nothing: a server never masks.
type webSocket struct {
	connection net.Conn
	reader     *bufio.Reader
	fragment   []byte
	closed     atomic.Bool

	outgoing []byte

	// The endpoint this connection reached, so one that carries nothing can be retired by name.
	endpoint string

	network failover.Generation
}

// dialWebSocket performs the HTTP upgrade over [connection] and returns a ready
// WebSocket, or an error naming why the endpoint refused.
func dialWebSocket(connection net.Conn, host, path string) (*webSocket, error) {
	key := make([]byte, 16)
	if _, err := rand.Read(key); err != nil {
		return nil, err
	}
	request := "GET " + path + " HTTP/1.1\r\n" +
		"Host: " + host + "\r\n" +
		"Upgrade: websocket\r\n" +
		"Connection: Upgrade\r\n" +
		"Sec-WebSocket-Key: " + base64.StdEncoding.EncodeToString(key) + "\r\n" +
		"Sec-WebSocket-Version: 13\r\n" +
		"Sec-WebSocket-Protocol: binary\r\n\r\n"
	if _, err := connection.Write([]byte(request)); err != nil {
		return nil, err
	}

	reader := bufio.NewReader(connection)
	status, err := reader.ReadString('\n')
	if err != nil {
		return nil, err
	}
	fields := strings.SplitN(strings.TrimSpace(status), " ", 3)
	code := 0
	if len(fields) >= 2 {
		code, _ = strconv.Atoi(fields[1])
	}

	for {
		line, err := reader.ReadString('\n')
		if err != nil {
			return nil, err
		}
		if line == "\r\n" || line == "\n" {
			break
		}
	}

	switch {
	case code == 101:
		return &webSocket{connection: connection, reader: reader}, nil
	case code >= 300 && code < 400:
		return nil, errRedirect
	default:
		return nil, fmt.Errorf("the WebSocket endpoint answered %q", strings.TrimSpace(status))
	}
}

// sendBinary writes one masked binary frame. It has one caller at a time.
func (w *webSocket) sendBinary(payload []byte) error {
	if w.closed.Load() {
		return net.ErrClosed
	}
	w.outgoing = appendFrame(slices.Grow(w.outgoing[:0], frameHeadMost+len(payload)), opBinary, payload)
	_, err := w.connection.Write(w.outgoing)
	w.outgoing = reusable(w.outgoing)
	return err
}

// receive returns the next complete binary message, reassembling fragments and
// answering pings, or nil when the peer has closed.
func (w *webSocket) receive() ([]byte, error) {
	for !w.closed.Load() {
		opcode, payload, final, err := w.readFrame()
		if err != nil {
			return nil, err
		}
		switch opcode {
		case opClose:
			w.closed.Store(true)
			_ = w.sayClosed()
			return nil, nil
		case opPing:
			if _, err := w.connection.Write(buildFrame(opPong, payload)); err != nil {
				return nil, err
			}
		case opPong:
		case opContinuation, opText, opBinary:
			if final && len(w.fragment) == 0 {
				return payload, nil
			}
			w.fragment = append(w.fragment, payload...)
			if len(w.fragment) > maxMessage {
				return nil, errors.New("a WebSocket message grew past the limit")
			}
			if final {
				message := w.fragment
				w.fragment = nil
				return message, nil
			}
		}
	}
	return nil, nil
}

// close always closes the socket: a peer's Close frame marks the WebSocket
// closed without releasing it.
func (w *webSocket) close() {
	if !w.closed.Swap(true) && w.sayClosed() != nil {
		w.cut()
		return
	}
	_ = w.connection.Close()
}

func (w *webSocket) sayClosed() error {
	w.hurry()
	_, err := w.connection.Write(buildFrame(opClose, nil))
	return err
}

// hurry bounds every write from here on, one already blocked included.
func (w *webSocket) hurry() {
	_ = w.connection.SetWriteDeadline(time.Now().Add(closeTimeout))
}

// cut closes the socket with no word to the peer. The one under TLS goes first, as TLS writes an alert on its way out.
func (w *webSocket) cut() {
	w.closed.Store(true)
	if secured, ok := w.connection.(*tls.Conn); ok {
		_ = secured.NetConn().Close()
	}
	_ = w.connection.Close()
}

func (w *webSocket) readFrame() (opcode byte, payload []byte, final bool, err error) {
	header := make([]byte, 2)
	if _, err = io.ReadFull(w.reader, header); err != nil {
		return 0, nil, false, err
	}
	final = header[0]&0x80 != 0
	opcode = header[0] & 0x0f
	masked := header[1]&0x80 != 0
	length := uint64(header[1] & 0x7f)
	switch length {
	case 126:
		extended := make([]byte, 2)
		if _, err = io.ReadFull(w.reader, extended); err != nil {
			return 0, nil, false, err
		}
		length = uint64(binary.BigEndian.Uint16(extended))
	case 127:
		extended := make([]byte, 8)
		if _, err = io.ReadFull(w.reader, extended); err != nil {
			return 0, nil, false, err
		}
		length = binary.BigEndian.Uint64(extended)
	}
	if length > maxMessage {
		return 0, nil, false, errors.New("a WebSocket frame is larger than the limit")
	}
	var mask []byte
	if masked {
		mask = make([]byte, 4)
		if _, err = io.ReadFull(w.reader, mask); err != nil {
			return 0, nil, false, err
		}
	}
	payload = make([]byte, length)
	if _, err = io.ReadFull(w.reader, payload); err != nil {
		return 0, nil, false, err
	}
	if masked {
		for index := range payload {
			payload[index] ^= mask[index%4]
		}
	}
	return opcode, payload, final, nil
}

// reusable empties [buffer] for the next packet, or drops one that a rare large packet grew.
func reusable(buffer []byte) []byte {
	if cap(buffer) > 2*relayBuffer {
		return nil
	}
	return buffer[:0]
}

func buildFrame(opcode byte, payload []byte) []byte {
	return appendFrame(make([]byte, 0, frameHeadMost+len(payload)), opcode, payload)
}

const frameHeadMost = 2 + 8 + 4

// appendFrame appends a client frame to [frame]: the fin bit set, the mask bit
// set, and the payload masked with a fresh key.
func appendFrame(frame []byte, opcode byte, payload []byte) []byte {
	length := len(payload)
	frame = append(frame, 0x80|opcode)
	switch {
	case length < 126:
		frame = append(frame, 0x80|byte(length))
	case length < 65536:
		frame = append(frame, 0x80|126, byte(length>>8), byte(length))
	default:
		frame = append(frame, 0x80|127)
		frame = binary.BigEndian.AppendUint64(frame, uint64(length))
	}
	body := len(frame) + 4
	frame = append(frame, 0, 0, 0, 0)
	_, _ = rand.Read(frame[body-4 : body])
	mask := [4]byte(frame[body-4 : body])
	frame = append(frame, payload...)
	masked := frame[body:]
	for index := range masked {
		masked[index] ^= mask[index%4]
	}
	return frame
}
