package telegram

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/binary"
	"errors"
)

// The obfuscated MTProto handshake is 64 bytes. The first 56 are random and double as
// the key material, the last 8 carry the protocol tag and, behind a proxy, the datacenter.
// A direct connection carries none, so it is read from the address.
const (
	headerLen = 64
	keyOffset = 8
	keyLen    = 32
	ivLen     = 16
	tagOffset = 56
	dcOffset  = 60
	skipToKey = keyOffset
	keyIVEnd  = keyOffset + keyLen + ivLen // 56
)

// The protocol tags a client may open with. Abridged is what a direct
// connection uses. The others appear behind a proxy secret and are carried so a
// flow that uses one is bridged.
var (
	tagAbridged     = [4]byte{0xef, 0xef, 0xef, 0xef}
	tagIntermediate = [4]byte{0xee, 0xee, 0xee, 0xee}
	tagPadded       = [4]byte{0xdd, 0xdd, 0xdd, 0xdd}
)

// errNotObfuscated is what a header that is not an MTProto handshake answers.
// The flow is then relayed to the datacenter untouched rather than bridged: an
// address in Telegram's range is not a promise that what dialled it is Telegram.
var errNotObfuscated = errors.New("the first bytes are not an obfuscated MTProto handshake")

// keystreams is the pair one side of the bridge is read and written with.
type keystreams struct {
	decrypt cipher.Stream // undoes what the peer wrote
	encrypt cipher.Stream // obfuscates what is written to the peer
}

func newStream(key, iv []byte) (cipher.Stream, error) {
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	return cipher.NewCTR(block, iv), nil
}

// advancePastHeader moves a keystream forward by the 64-byte handshake, which is
// consumed for the keys and never carried as data.
func advancePastHeader(stream cipher.Stream) {
	stream.XORKeyStream(make([]byte, headerLen), make([]byte, headerLen))
}

// clientContext reads a client's obfuscation header and answers the protocol
// tag and the keystreams to read the client with and write back to it. A direct
// connection mixes no secret into its keys (tdesktop's `encryptKeyWithSecret` is a no-op).
func clientContext(header []byte) ([4]byte, keystreams, error) {
	var tag [4]byte
	if len(header) != headerLen {
		return tag, keystreams{}, errNotObfuscated
	}

	decrypt, err := newStream(header[keyOffset:keyOffset+keyLen], header[keyOffset+keyLen:keyIVEnd])
	if err != nil {
		return tag, keystreams{}, err
	}
	// Decrypting the whole header reads the tag and leaves the keystream past the 64 bytes.
	plain := make([]byte, headerLen)
	decrypt.XORKeyStream(plain, header)
	copy(tag[:], plain[tagOffset:tagOffset+4])
	if !knownTag(tag) {
		return tag, keystreams{}, errNotObfuscated
	}

	// The reverse of the key material is what the client decrypts the answer with, so this side encrypts with it.
	reversed := reverseKeyMaterial(header)
	encrypt, err := newStream(reversed[:keyLen], reversed[keyLen:])
	if err != nil {
		return tag, keystreams{}, err
	}
	advancePastHeader(encrypt)

	return tag, keystreams{decrypt: decrypt, encrypt: encrypt}, nil
}

// relayContext builds the handshake sent to the WebSocket endpoint and the
// keystreams the datacenter side is read and written with. The endpoint reads the
// datacenter from this header, so it is written in though a direct connection carries none.
func relayContext(tag [4]byte, dc int) ([]byte, keystreams, error) {
	header, err := relayInit(tag, dc)
	if err != nil {
		return nil, keystreams{}, err
	}

	encrypt, err := newStream(header[keyOffset:keyOffset+keyLen], header[keyOffset+keyLen:keyIVEnd])
	if err != nil {
		return nil, keystreams{}, err
	}
	advancePastHeader(encrypt)

	reversed := reverseKeyMaterial(header)
	decrypt, err := newStream(reversed[:keyLen], reversed[keyLen:])
	if err != nil {
		return nil, keystreams{}, err
	}
	advancePastHeader(decrypt)

	return header, keystreams{decrypt: decrypt, encrypt: encrypt}, nil
}

// relayInit is a fresh handshake: random key material, the protocol tag and the
// datacenter written into the last eight bytes and encrypted in place, so the header
// looks like any other while the endpoint can still read both fields.
func relayInit(tag [4]byte, dc int) ([]byte, error) {
	header := make([]byte, headerLen)
	for {
		if _, err := rand.Read(header); err != nil {
			return nil, err
		}
		if acceptableFirstBytes(header) {
			break
		}
	}

	encrypt, err := newStream(header[keyOffset:keyOffset+keyLen], header[keyOffset+keyLen:keyIVEnd])
	if err != nil {
		return nil, err
	}

	// A signed 16-bit little-endian datacenter, negative for media. An address cannot tell media, so main is written.
	tail := make([]byte, 8)
	copy(tail[:4], tag[:])
	binary.LittleEndian.PutUint16(tail[4:6], uint16(int16(dc)))

	// Encrypt the whole header to recover the keystream, then overwrite only the last eight bytes.
	encrypted := make([]byte, headerLen)
	encrypt.XORKeyStream(encrypted, header)
	for index := range tail {
		header[tagOffset+index] = tail[index] ^ (encrypted[tagOffset+index] ^ header[tagOffset+index])
	}
	return header, nil
}

func knownTag(tag [4]byte) bool {
	return tag == tagAbridged || tag == tagIntermediate || tag == tagPadded
}

// reverseKeyMaterial reverses the 48 bytes of key and iv, which is how the
// answering side's keys are derived from the asking side's.
func reverseKeyMaterial(header []byte) []byte {
	material := make([]byte, keyLen+ivLen)
	copy(material, header[keyOffset:keyIVEnd])
	for left, right := 0, len(material)-1; left < right; left, right = left+1, right-1 {
		material[left], material[right] = material[right], material[left]
	}
	return material
}

// The starts a handshake may not have, so an obfuscated connection is never
// mistaken for one of the framings that begin with these — an abridged tag, an
// HTTP method, another obfuscation tag, or a TLS record.
var reservedStarts = [][]byte{
	{0x48, 0x45, 0x41, 0x44}, // HEAD
	{0x50, 0x4f, 0x53, 0x54}, // POST
	{0x47, 0x45, 0x54, 0x20}, // "GET "
	{0xee, 0xee, 0xee, 0xee},
	{0xdd, 0xdd, 0xdd, 0xdd},
	{0x16, 0x03, 0x01, 0x02},
}

func acceptableFirstBytes(header []byte) bool {
	if header[0] == 0xef {
		return false
	}
	for _, start := range reservedStarts {
		if bytes.Equal(header[:4], start) {
			return false
		}
	}
	// The second four bytes may not be zero, a zero there marks the padded framing's length prefix.
	return binary.BigEndian.Uint32(header[4:8]) != 0
}
