// Package socks5 is the wire of SOCKS5 (RFC 1928) and of the only
// authentication method the proxy port offers (RFC 1929). What a request means
// is the business of whoever reads it.
package socks5

import (
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strconv"
)

const (
	Version5            = 0x05
	AuthVersion         = 0x01
	MethodUserPassword  = 0x02
	MethodNotAcceptable = 0xFF

	CommandConnect   = 0x01
	CommandAssociate = 0x03

	addressIPv4 = 0x01
	addressName = 0x03
	addressIPv6 = 0x04
)

// The answers to a request, in the numbers the caller expects to read.
const (
	ReplySucceeded       = 0x00
	ReplyGeneralFailure  = 0x01
	ReplyNotAllowed      = 0x02
	ReplyHostUnreachable = 0x04
	ReplyCommandUnknown  = 0x07
)

var ErrMalformed = errors.New("the request is not SOCKS5")

// Target is where a request points. Exactly one of the two halves is filled:
// `socks5h` hands over the name and lets this side resolve it, `socks5` has
// resolved it already and hands over an address.
type Target struct {
	Name    string
	Address netip.Addr
	Port    uint16
}

// Named answers whether this target is still a name. It is the difference the
// whole mode turns on: a rule about a name can only act on one of these.
func (t Target) Named() bool { return t.Name != "" }

func (t Target) String() string {
	if t.Named() {
		return fmt.Sprintf("%s:%d", t.Name, t.Port)
	}
	return netip.AddrPortFrom(t.Address, t.Port).String()
}

// HostPort is the target in the form every dialer takes it, name and all.
func (t Target) HostPort() string {
	if t.Named() {
		return net.JoinHostPort(t.Name, strconv.Itoa(int(t.Port)))
	}
	return netip.AddrPortFrom(t.Address, t.Port).String()
}

// ReadGreeting reads the methods the caller offers.
func ReadGreeting(reader io.Reader) ([]byte, error) {
	header := make([]byte, 2)
	if _, err := io.ReadFull(reader, header); err != nil {
		return nil, err
	}
	if header[0] != Version5 || header[1] == 0 {
		return nil, ErrMalformed
	}
	methods := make([]byte, header[1])
	if _, err := io.ReadFull(reader, methods); err != nil {
		return nil, err
	}
	return methods, nil
}

// ReadCredentials reads the user name and the password of RFC 1929.
func ReadCredentials(reader io.Reader) (string, string, error) {
	header := make([]byte, 2)
	if _, err := io.ReadFull(reader, header); err != nil {
		return "", "", err
	}
	if header[0] != AuthVersion {
		return "", "", ErrMalformed
	}
	user := make([]byte, header[1])
	if _, err := io.ReadFull(reader, user); err != nil {
		return "", "", err
	}
	length := make([]byte, 1)
	if _, err := io.ReadFull(reader, length); err != nil {
		return "", "", err
	}
	password := make([]byte, length[0])
	if _, err := io.ReadFull(reader, password); err != nil {
		return "", "", err
	}
	return string(user), string(password), nil
}

// ReadRequest reads the command and where it points.
func ReadRequest(reader io.Reader) (byte, Target, error) {
	header := make([]byte, 4)
	if _, err := io.ReadFull(reader, header); err != nil {
		return 0, Target{}, err
	}
	if header[0] != Version5 {
		return 0, Target{}, ErrMalformed
	}
	where, err := readAddress(reader, header[3])
	if err != nil {
		return 0, Target{}, err
	}
	return header[1], where, nil
}

func readAddress(reader io.Reader, kind byte) (Target, error) {
	var where Target
	switch kind {
	case addressIPv4, addressIPv6:
		size := 4
		if kind == addressIPv6 {
			size = 16
		}
		raw := make([]byte, size)
		if _, err := io.ReadFull(reader, raw); err != nil {
			return where, err
		}
		address, ok := netip.AddrFromSlice(raw)
		if !ok {
			return where, ErrMalformed
		}
		where.Address = address.Unmap()
	case addressName:
		length := make([]byte, 1)
		if _, err := io.ReadFull(reader, length); err != nil {
			return where, err
		}
		if length[0] == 0 {
			return where, ErrMalformed
		}
		name := make([]byte, length[0])
		if _, err := io.ReadFull(reader, name); err != nil {
			return where, err
		}
		// An address in the name field is taken as an address: no name rule matches it, and resolving it asks the network to repeat it.
		if address, err := netip.ParseAddr(string(name)); err == nil {
			where.Address = address.Unmap()
		} else {
			where.Name = string(name)
		}
	default:
		return where, ErrMalformed
	}
	port := make([]byte, 2)
	if _, err := io.ReadFull(reader, port); err != nil {
		return where, err
	}
	where.Port = binary.BigEndian.Uint16(port)
	return where, nil
}

// WriteReply answers a request, the bound address matters only after an association.
func WriteReply(writer io.Writer, code byte, bound netip.AddrPort) error {
	answer := []byte{Version5, code, 0x00}
	answer = appendAddress(answer, Target{Address: bound.Addr(), Port: bound.Port()})
	_, err := writer.Write(answer)
	return err
}

func appendAddress(encoded []byte, where Target) []byte {
	switch {
	case where.Named():
		encoded = append(encoded, addressName, byte(len(where.Name)))
		encoded = append(encoded, where.Name...)
	case where.Address.Is6():
		encoded = append(encoded, addressIPv6)
		address := where.Address.As16()
		encoded = append(encoded, address[:]...)
	default:
		encoded = append(encoded, addressIPv4)
		// The zero address is what a reply carries when there is nothing to point at, and `As4` refuses it.
		address := [4]byte{}
		if where.Address.Is4() {
			address = where.Address.As4()
		}
		encoded = append(encoded, address[:]...)
	}
	return binary.BigEndian.AppendUint16(encoded, where.Port)
}

// ParseDatagram splits a datagram of an association into where it goes and
// what is inside it. A fragment is refused, as nothing that uses the port
// fragments and reassembly would be an unbounded queue.
func ParseDatagram(payload []byte) (Target, []byte, error) {
	if len(payload) < 4 || payload[2] != 0 {
		return Target{}, nil, ErrMalformed
	}
	if where, rest, ok := numericDatagram(payload); ok {
		return where, rest, nil
	}
	reader := &countingReader{payload: payload[4:]}
	where, err := readAddress(reader, payload[3])
	if err != nil {
		return Target{}, nil, err
	}
	return where, payload[4+reader.read:], nil
}

// numericDatagram reads a datagram addressed by number straight out of its
// bytes, as nothing in it needs a copy. A name, and a header cut short, are left
// to [readAddress], which answers them.
func numericDatagram(payload []byte) (where Target, body []byte, ok bool) {
	size := 0
	switch payload[3] {
	case addressIPv4:
		size = 4
	case addressIPv6:
		size = 16
	default:
		return Target{}, nil, false
	}
	end := 4 + size + 2
	if len(payload) < end {
		return Target{}, nil, false
	}
	address, _ := netip.AddrFromSlice(payload[4 : 4+size])
	return Target{Address: address.Unmap(), Port: binary.BigEndian.Uint16(payload[4+size : end])}, payload[end:], true
}

// EncodeDatagram prefixes an answer with where it came from.
func EncodeDatagram(from Target, body []byte) []byte {
	return AppendDatagram(make([]byte, 0, DatagramHeadroom+len(body)), from, body)
}

// AppendDatagram is [EncodeDatagram] written after [datagram], so a sender that
// keeps a buffer pays no allocation per packet.
func AppendDatagram(datagram []byte, from Target, body []byte) []byte {
	return append(appendAddress(append(datagram, 0x00, 0x00, 0x00), from), body...)
}

// DatagramHeadroom is room for the header of an answer from an address of
// either family, kept free in front of where its body is read.
const DatagramHeadroom = 3 + 1 + 16 + 2

// PrefixDatagram writes the header for an answer from [from] into the headroom
// of [buffer], whose [count] bytes of body were read at [DatagramHeadroom], and
// answers the whole datagram: the body is not copied, as [EncodeDatagram] does.
func PrefixDatagram(buffer []byte, from netip.AddrPort, count int) []byte {
	address := from.Addr().Unmap()
	kind, size := byte(addressIPv4), 4
	if address.Is6() {
		kind, size = addressIPv6, 16
	}
	start := DatagramHeadroom - (3 + 1 + size + 2)
	header := buffer[start:DatagramHeadroom]
	header[0], header[1], header[2], header[3] = 0, 0, 0, kind
	if size == 4 {
		bytes := address.As4()
		copy(header[4:], bytes[:])
	} else {
		bytes := address.As16()
		copy(header[4:], bytes[:])
	}
	binary.BigEndian.PutUint16(header[4+size:], from.Port())
	return buffer[start : DatagramHeadroom+count]
}

// countingReader reads out of a slice and remembers how far it got, which is
// what tells the header of a datagram from its body.
type countingReader struct {
	payload []byte
	read    int
}

func (c *countingReader) Read(into []byte) (int, error) {
	if c.read >= len(c.payload) {
		return 0, io.EOF
	}
	count := copy(into, c.payload[c.read:])
	c.read += count
	return count, nil
}
