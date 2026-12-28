// Package quicinitial derives the keys a QUIC client protects its Initial
// packets with. They come from the connection ID that travels in the clear, so they hide nothing secret.
// The classifier reading an Initial and the probe writing one must still agree on them to the byte.
package quicinitial

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/hkdf"
	"crypto/sha256"
	"encoding/binary"
)

// Version is what a QUIC version derives its Initial keys with.
type Version struct {
	Salt                       []byte
	KeyLabel, IVLabel, HPLabel string
}

// The published constants: RFC 9001 section 5.2 and RFC 9369 section 3.3.1.
var (
	V1 = Version{
		Salt: []byte{
			0x38, 0x76, 0x2c, 0xf7, 0xf5, 0x59, 0x34, 0xb3, 0x4d, 0x17,
			0x9a, 0xe6, 0xa4, 0xc8, 0x0c, 0xad, 0xcc, 0xbb, 0x7f, 0x0a,
		},
		KeyLabel: "quic key", IVLabel: "quic iv", HPLabel: "quic hp",
	}
	V2 = Version{
		Salt: []byte{
			0x0d, 0xed, 0xe3, 0xde, 0xf7, 0x00, 0xa6, 0xdb, 0x81, 0x93,
			0x81, 0xbe, 0x6e, 0x26, 0x9d, 0xcb, 0xf9, 0xbd, 0x2e, 0xd9,
		},
		KeyLabel: "quicv2 key", IVLabel: "quicv2 iv", HPLabel: "quicv2 hp",
	}
)

// Keys protect a client's Initial packets: the payload with [Keys.AEAD] and
// [Keys.IV], the header with [Keys.Header].
type Keys struct {
	AEAD   cipher.AEAD
	IV     []byte
	Header cipher.Block
}

// Client derives the client's Initial keys for the [destination] connection ID.
func Client(version Version, destination []byte) (Keys, error) {
	secret, err := hkdf.Extract(sha256.New, destination, version.Salt)
	if err != nil {
		return Keys{}, err
	}
	client, err := ExpandLabel(secret, "client in", sha256.Size)
	if err != nil {
		return Keys{}, err
	}
	key, err := ExpandLabel(client, version.KeyLabel, 16)
	if err != nil {
		return Keys{}, err
	}
	iv, err := ExpandLabel(client, version.IVLabel, 12)
	if err != nil {
		return Keys{}, err
	}
	protection, err := ExpandLabel(client, version.HPLabel, 16)
	if err != nil {
		return Keys{}, err
	}

	block, err := aes.NewCipher(key)
	if err != nil {
		return Keys{}, err
	}
	aead, err := cipher.NewGCM(block)
	if err != nil {
		return Keys{}, err
	}
	header, err := aes.NewCipher(protection)
	if err != nil {
		return Keys{}, err
	}
	return Keys{AEAD: aead, IV: iv, Header: header}, nil
}

// ExpandLabel is HKDF-Expand-Label of TLS 1.3, which QUIC uses unchanged.
func ExpandLabel(secret []byte, label string, length int) ([]byte, error) {
	full := "tls13 " + label
	info := make([]byte, 0, 4+len(full))
	info = binary.BigEndian.AppendUint16(info, uint16(length))
	info = append(info, byte(len(full)))
	info = append(info, full...)
	info = append(info, 0)
	return hkdf.Expand(sha256.New, secret, string(info), length)
}
