// Package pqpsk is the post-quantum half of a WireGuard session: an ML-KEM-768 exchange run inside a tunnel that is
// already up, and the preshared key both ends derive from it. One implementation serves the service, the router and
// the server peer. Standard library only, as the module joins three module graphs and moves no version in them.
package pqpsk

import (
	"crypto/hkdf"
	"crypto/mlkem"
	"crypto/sha256"
	"errors"
	"fmt"
)

// Version is the one exchange this package speaks. A peer that hears another
// refuses it instead of deriving something the other end does not.
const Version = 1

// label separates this derivation from every other use of the same secrets.
const label = "verqis pq-psk v1"

var (
	// ErrEncapsulationKey is an offer whose key is not an ML-KEM-768 key.
	ErrEncapsulationKey = errors.New("pqpsk: not an ML-KEM-768 encapsulation key")

	// ErrCiphertext is an answer whose ciphertext is not ML-KEM-768 sized.
	ErrCiphertext = errors.New("pqpsk: not an ML-KEM-768 ciphertext")
)

// Offer is the side that starts an exchange: it holds the decapsulation key
// until the answer arrives, and nothing else.
type Offer struct {
	decapsulation *mlkem.DecapsulationKey768
}

// NewOffer draws a fresh key pair, one per exchange, never reused.
func NewOffer() (*Offer, error) {
	decapsulation, err := mlkem.GenerateKey768()
	if err != nil {
		return nil, fmt.Errorf("pqpsk: generate a key pair: %w", err)
	}
	return &Offer{decapsulation: decapsulation}, nil
}

// EncapsulationKey is what goes to the other side.
func (o *Offer) EncapsulationKey() []byte {
	return o.decapsulation.EncapsulationKey().Bytes()
}

// Finish turns the answer into the key both sides now hold. A tampered
// ciphertext is not an error: ML-KEM rejects implicitly with an unrelated
// secret, and the handshake under the two different keys is what finds out.
func (o *Offer) Finish(ciphertext []byte, installation Key) (Key, error) {
	if len(ciphertext) != mlkem.CiphertextSize768 {
		return Key{}, ErrCiphertext
	}
	shared, err := o.decapsulation.Decapsulate(ciphertext)
	if err != nil {
		return Key{}, fmt.Errorf("pqpsk: decapsulate: %w", err)
	}
	return Derive(installation, shared, o.EncapsulationKey(), ciphertext)
}

// Accept is the answering side: it encapsulates to the offered key and derives
// the same key [Offer.Finish] will.
func Accept(encapsulationKey []byte, installation Key) (Key, []byte, error) {
	encapsulation, err := mlkem.NewEncapsulationKey768(encapsulationKey)
	if err != nil {
		return Key{}, nil, ErrEncapsulationKey
	}
	shared, ciphertext := encapsulation.Encapsulate()
	key, err := Derive(installation, shared, encapsulationKey, ciphertext)
	if err != nil {
		return Key{}, nil, err
	}
	return key, ciphertext, nil
}

// Derive mixes the installation key into the shared secret as the HKDF salt,
// so the result stays secret while either input does. The transcript in the
// info binds it to this exchange alone.
func Derive(installation Key, shared, encapsulationKey, ciphertext []byte) (Key, error) {
	transcript := sha256.New()
	transcript.Write(encapsulationKey)
	transcript.Write(ciphertext)
	info := label + string(transcript.Sum(nil))

	derived, err := hkdf.Key(sha256.New, shared, installation[:], info, KeySize)
	if err != nil {
		return Key{}, fmt.Errorf("pqpsk: derive: %w", err)
	}
	return Key(derived), nil
}
