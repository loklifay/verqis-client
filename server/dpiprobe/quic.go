package dpiprobe

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"time"

	"verqis.local/netkit/quicinitial"
)

// ErrSilenced is a QUIC Initial nothing answered: the shape a censor that
// reads the name in the Initial leaves, and the one blockQuic exists for.
var ErrSilenced = errors.New("nothing answered the QUIC Initial")

const (
	// minimumDatagram is what RFC 9000 asks of a client's first datagram, a conforming server drops a shorter one.
	minimumDatagram = 1200

	connectionIDLength = 8
	packetNumberLength = 4
	sampleLength       = 16

	// resendEvery is a client's probe timeout. A repeat on the same 4-tuple is refused again by a box that remembers refusals.
	resendEvery = time.Second
)

// QUICVersion is what an Initial of one version is written and answered with.
type QUICVersion struct {
	number uint32
	keys   quicinitial.Version
	// The long header packet types, which version 2 renumbered.
	initialType, retryType byte
}

// Number is the version as the long header carries it.
func (v QUICVersion) Number() uint32 { return v.number }

// The versions a probe writes: RFC 9000 and RFC 9369.
var (
	QUICv1 = QUICVersion{number: 1, keys: quicinitial.V1, initialType: 0, retryType: 3}
	QUICv2 = QUICVersion{number: 0x6b3343cf, keys: quicinitial.V2, initialType: 1, retryType: 0}
)

// QUICAnswer is what the server's first packet was. Each proves the Initial
// reached it, they differ in what they say about HTTP/3 there.
type QUICAnswer string

const (
	// AnsweredInitial is the handshake going on: the server speaks the version.
	AnsweredInitial QUICAnswer = "initial"
	// AnsweredRetry is the server asking for the Initial again with a token.
	AnsweredRetry QUICAnswer = "retry"
	// AnsweredNegotiation is the server not speaking the version at all.
	AnsweredNegotiation QUICAnswer = "negotiation"
)

type QUICReply struct {
	Elapsed time.Duration
	Answer  QUICAnswer
}

// TryQUIC sends an Initial of [version] for [name] down a connected UDP
// [connection] and waits for the server's first packet: any long header packet
// addressed to the connection ID the Initial chose. Silence until [ctx] ends is [ErrSilenced].
func TryQUIC(ctx context.Context, connection net.Conn, name string, version QUICVersion) (QUICReply, error) {
	return tryQUIC(ctx, connection, name, version, false)
}

// TryQUICAfterPrelude is [TryQUIC] of version 1 with a [reservedPrelude]
// written before every Initial, as Outline's quicprelude does.
func TryQUICAfterPrelude(ctx context.Context, connection net.Conn, name string) (QUICReply, error) {
	return tryQUIC(ctx, connection, name, QUICv1, true)
}

func tryQUIC(ctx context.Context, connection net.Conn, name string, version QUICVersion, prelude bool) (QUICReply, error) {
	datagram, source, err := buildInitial(name, version, rand.Reader)
	if err != nil {
		return QUICReply{}, err
	}
	started := time.Now()
	type outcome struct {
		answer QUICAnswer
		err    error
	}
	answered := make(chan outcome, 1)
	go func() {
		answer, err := awaitAnswer(connection, source, version)
		answered <- outcome{answer, err}
	}()
	defer func() {
		_ = connection.SetReadDeadline(time.Now())
		<-answered
	}()

	resend := time.NewTicker(resendEvery)
	defer resend.Stop()
	for {
		if prelude {
			first, err := reservedPrelude(len(datagram), rand.Reader)
			if err != nil {
				return QUICReply{}, err
			}
			if _, err := connection.Write(first); err != nil {
				return QUICReply{}, err
			}
		}
		if _, err := connection.Write(datagram); err != nil {
			return QUICReply{}, err
		}
		select {
		case got := <-answered:
			answered <- got
			if got.err != nil {
				return QUICReply{}, got.err
			}
			return QUICReply{Elapsed: time.Since(started), Answer: got.answer}, nil
		case <-ctx.Done():
			return QUICReply{}, ErrSilenced
		case <-resend.C:
		}
	}
}

func awaitAnswer(connection net.Conn, source []byte, version QUICVersion) (QUICAnswer, error) {
	buffer := make([]byte, 2048)
	for {
		count, err := connection.Read(buffer)
		if err != nil {
			var timeout net.Error
			if errors.As(err, &timeout) && timeout.Timeout() {
				return "", ErrSilenced
			}
			return "", err
		}
		if answer, ok := answerOf(buffer[:count], source, version); ok {
			return answer, nil
		}
	}
}

// answerOf reads a long header packet whose destination is [source], a stray
// datagram on the port is not an answer.
func answerOf(datagram, source []byte, version QUICVersion) (QUICAnswer, bool) {
	if len(datagram) < 6+len(source) || datagram[0]&0x80 == 0 {
		return "", false
	}
	length := int(datagram[5])
	if length != len(source) || !bytes.Equal(datagram[6:6+length], source) {
		return "", false
	}
	switch {
	case binary.BigEndian.Uint32(datagram[1:]) == 0:
		return AnsweredNegotiation, true
	case datagram[0]>>4&0x03 == version.retryType:
		return AnsweredRetry, true
	default:
		return AnsweredInitial, true
	}
}

// reservedPrelude is an Initial header of a reserved version 0x?a?a?a?a, fresh on every call, with connection IDs
// of its own and a random body [length] long. A server drops it, and its version negotiation goes to IDs no Initial
// carries. A box that classifies a flow by its first packet may give up on the flow before the Initial.
func reservedPrelude(length int, random io.Reader) ([]byte, error) {
	datagram := make([]byte, max(length, minimumDatagram))
	if _, err := io.ReadFull(random, datagram); err != nil {
		return nil, err
	}
	datagram[0] = 0xc0 | datagram[0]&0x0f
	version := binary.BigEndian.Uint32(datagram[1:5])&0xf0f0f0f0 | 0x0a0a0a0a
	binary.BigEndian.PutUint32(datagram[1:5], version)
	datagram[5] = connectionIDLength
	datagram[6+connectionIDLength] = connectionIDLength
	const tokenAt = 7 + 2*connectionIDLength
	datagram[tokenAt] = 0
	binary.BigEndian.PutUint16(datagram[tokenAt+1:], 0x4000|uint16(len(datagram)-tokenAt-3))
	return datagram, nil
}

// buildInitial answers the datagram and the connection ID the server will
// address its reply to.
func buildInitial(name string, version QUICVersion, random io.Reader) ([]byte, []byte, error) {
	destination := make([]byte, connectionIDLength)
	source := make([]byte, connectionIDLength)
	for _, id := range [][]byte{destination, source} {
		if _, err := io.ReadFull(random, id); err != nil {
			return nil, nil, err
		}
	}
	hello, err := clientHello(name, source, random)
	if err != nil {
		return nil, nil, err
	}
	keys, err := quicinitial.Client(version.keys, destination)
	if err != nil {
		return nil, nil, err
	}

	frame := []byte{0x06, 0x00}
	frame = appendVarint(frame, uint64(len(hello)))
	frame = append(frame, hello...)

	header := []byte{0xc0 | version.initialType<<4 | (packetNumberLength - 1)}
	header = binary.BigEndian.AppendUint32(header, version.number)
	header = append(header, byte(len(destination)))
	header = append(header, destination...)
	header = append(header, byte(len(source)))
	header = append(header, source...)
	header = append(header, 0)

	// The payload is padded to the minimum, the length field takes two bytes so the header size is known first.
	overhead := len(header) + 2 + packetNumberLength + keys.AEAD.Overhead()
	payload := frame
	if pad := minimumDatagram - overhead - len(payload); pad > 0 {
		payload = append(payload, make([]byte, pad)...)
	}
	length := packetNumberLength + len(payload) + keys.AEAD.Overhead()
	header = binary.BigEndian.AppendUint16(header, 0x4000|uint16(length))
	numberOffset := len(header)
	header = append(header, make([]byte, packetNumberLength)...)

	nonce := make([]byte, len(keys.IV))
	copy(nonce, keys.IV)
	sealed := keys.AEAD.Seal(nil, nonce, payload, header)

	datagram := append(header, sealed...)
	mask := make([]byte, sampleLength)
	sample := datagram[numberOffset+4 : numberOffset+4+sampleLength]
	keys.Header.Encrypt(mask, sample)
	datagram[0] ^= mask[0] & 0x0f
	for index := range packetNumberLength {
		datagram[numberOffset+index] ^= mask[1+index]
	}
	return datagram, source, nil
}

// clientHello is a TLS 1.3 ClientHello as a browser's HTTP/3 opens with: the
// name, h3, an X25519 share and the transport parameters QUIC requires.
func clientHello(name string, source []byte, random io.Reader) ([]byte, error) {
	share, err := ecdh.X25519().GenerateKey(random)
	if err != nil {
		return nil, err
	}
	hello := make([]byte, 32)
	if _, err := io.ReadFull(random, hello); err != nil {
		return nil, err
	}
	body := []byte{0x03, 0x03}
	body = append(body, hello...)
	body = append(body, 0)
	body = append(body, 0x00, 0x06, 0x13, 0x01, 0x13, 0x02, 0x13, 0x03)
	body = append(body, 0x01, 0x00)

	var extensions []byte
	serverName := lengthPrefixed16(append([]byte{0}, lengthPrefixed16([]byte(name))...))
	extensions = appendExtension(extensions, 0x0000, serverName)
	extensions = appendExtension(extensions, 0x000a, lengthPrefixed16([]byte{0x00, 0x1d, 0x00, 0x17}))
	extensions = appendExtension(extensions, 0x000d, lengthPrefixed16([]byte{
		0x04, 0x03, 0x08, 0x04, 0x04, 0x01, 0x05, 0x03, 0x08, 0x05, 0x05, 0x01, 0x08, 0x06, 0x06, 0x01,
	}))
	extensions = appendExtension(extensions, 0x0010, lengthPrefixed16([]byte{0x02, 'h', '3'}))
	extensions = appendExtension(extensions, 0x002b, []byte{0x02, 0x03, 0x04})
	extensions = appendExtension(extensions, 0x002d, []byte{0x01, 0x01})
	keyShare := append([]byte{0x00, 0x1d}, lengthPrefixed16(share.PublicKey().Bytes())...)
	extensions = appendExtension(extensions, 0x0033, lengthPrefixed16(keyShare))
	extensions = appendExtension(extensions, 0x0039, transportParameters(source))
	body = append(body, lengthPrefixed16(extensions)...)

	message := []byte{0x01, byte(len(body) >> 16), byte(len(body) >> 8), byte(len(body))}
	return append(message, body...), nil
}

// transportParameters carries initial_source_connection_id, which a server
// must find, and limits a server expects to see before it opens streams.
func transportParameters(source []byte) []byte {
	var parameters []byte
	parameters = appendParameter(parameters, 0x0f, source)
	parameters = appendParameter(parameters, 0x01, appendVarint(nil, 30_000))
	parameters = appendParameter(parameters, 0x04, appendVarint(nil, 1<<20))
	parameters = appendParameter(parameters, 0x05, appendVarint(nil, 1<<18))
	parameters = appendParameter(parameters, 0x06, appendVarint(nil, 1<<18))
	parameters = appendParameter(parameters, 0x07, appendVarint(nil, 1<<18))
	parameters = appendParameter(parameters, 0x08, appendVarint(nil, 100))
	parameters = appendParameter(parameters, 0x09, appendVarint(nil, 100))
	return parameters
}

func appendParameter(parameters []byte, id uint64, value []byte) []byte {
	parameters = appendVarint(parameters, id)
	parameters = appendVarint(parameters, uint64(len(value)))
	return append(parameters, value...)
}

func appendExtension(extensions []byte, kind uint16, data []byte) []byte {
	extensions = binary.BigEndian.AppendUint16(extensions, kind)
	return append(extensions, lengthPrefixed16(data)...)
}

func lengthPrefixed16(data []byte) []byte {
	return append(binary.BigEndian.AppendUint16(nil, uint16(len(data))), data...)
}

// appendVarint is the variable-length integer of RFC 9000 section 16.
func appendVarint(data []byte, value uint64) []byte {
	switch {
	case value < 1<<6:
		return append(data, byte(value))
	case value < 1<<14:
		return binary.BigEndian.AppendUint16(data, 0x4000|uint16(value))
	case value < 1<<30:
		return binary.BigEndian.AppendUint32(data, 0x80000000|uint32(value))
	default:
		return binary.BigEndian.AppendUint64(data, 0xc000000000000000|value)
	}
}
