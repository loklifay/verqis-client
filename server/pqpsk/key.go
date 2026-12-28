package pqpsk

import (
	"encoding/base64"
	"encoding/hex"
	"errors"
)

// KeySize is the size of every WireGuard key, preshared ones included.
const KeySize = 32

// Key is a WireGuard key. The zero key is what a config without a preshared
// key means, and WireGuard treats the two the same way.
type Key [KeySize]byte

var errKey = errors.New("pqpsk: not a 32-byte key")

// ParseKey reads the base64 form configs carry.
func ParseKey(text string) (Key, error) {
	decoded, err := base64.StdEncoding.DecodeString(text)
	if err != nil || len(decoded) != KeySize {
		return Key{}, errKey
	}
	return Key(decoded), nil
}

// ParseHexKey reads the hex form the UAPI speaks.
func ParseHexKey(text string) (Key, error) {
	decoded, err := hex.DecodeString(text)
	if err != nil || len(decoded) != KeySize {
		return Key{}, errKey
	}
	return Key(decoded), nil
}

func (k Key) String() string { return base64.StdEncoding.EncodeToString(k[:]) }

// Hex is the form a UAPI `set` takes.
func (k Key) Hex() string { return hex.EncodeToString(k[:]) }

func (k Key) IsZero() bool { return k == Key{} }
