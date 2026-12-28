package pqpsk

import (
	"crypto/ecdh"
	"crypto/mlkem"
	"crypto/rand"
	"errors"
	"fmt"
	"io"
)

// Port is where the peer listens, on the address of the server inside the
// tunnel and nowhere else.
const Port = 51830

var (
	ErrProtocol = errors.New("pqpsk: unexpected frame")
	ErrVersion  = errors.New("pqpsk: unsupported version")
)

// RefusedError is a refusal the other side sent.
type RefusedError struct{ Reason Refusal }

func (e RefusedError) Error() string {
	return fmt.Sprintf("pqpsk: refused (%d)", e.Reason)
}

// Proposal is what the offering side switches its interface to: a private key
// nobody has seen before and the preshared key that goes with it.
type Proposal struct {
	Private Key
	PSK     Key
}

// Propose runs the offering half up to the answer. The caller then switches
// its interface to the proposal and calls [Confirm] under it.
func Propose(connection io.ReadWriter, installation Key) (Proposal, error) {
	private, public, err := NewWireGuardKey()
	if err != nil {
		return Proposal{}, err
	}
	offer, err := NewOffer()
	if err != nil {
		return Proposal{}, err
	}
	payload := make([]byte, 0, 1+KeySize+mlkem.EncapsulationKeySize768)
	payload = append(payload, Version)
	payload = append(payload, public[:]...)
	payload = append(payload, offer.EncapsulationKey()...)
	if err := WriteFrame(connection, KindOffer, payload); err != nil {
		return Proposal{}, err
	}

	answer, err := expect(connection, KindAnswer)
	if err != nil {
		return Proposal{}, err
	}
	psk, err := offer.Finish(answer, installation)
	if err != nil {
		return Proposal{}, err
	}
	return Proposal{Private: private, PSK: psk}, nil
}

// Confirm asks, under the new keys, whether the server has moved the
// addresses of this client to them.
func Confirm(connection io.ReadWriter) error {
	if err := WriteFrame(connection, KindConfirm, nil); err != nil {
		return err
	}
	_, err := expect(connection, KindConfirmed)
	return err
}

// Offered is what the answering side learned from an offer.
type Offered struct {
	Public Key
	PSK    Key
}

// Answer runs the answering half of the exchange. installation is the
// preshared key of the peer the connection came from.
func Answer(connection io.ReadWriter, installation Key) (Offered, error) {
	payload, err := expect(connection, KindOffer)
	if err != nil {
		return Offered{}, err
	}
	if len(payload) == 0 || payload[0] != Version {
		_ = Refuse(connection, RefusedVersion)
		return Offered{}, ErrVersion
	}
	if len(payload) != 1+KeySize+mlkem.EncapsulationKeySize768 {
		return Offered{}, ErrEncapsulationKey
	}
	public := Key(payload[1 : 1+KeySize])
	psk, ciphertext, err := Accept(payload[1+KeySize:], installation)
	if err != nil {
		return Offered{}, err
	}
	if err := WriteFrame(connection, KindAnswer, ciphertext); err != nil {
		return Offered{}, err
	}
	return Offered{Public: public, PSK: psk}, nil
}

// AwaitConfirm reads the confirmation the client sends under its new keys.
func AwaitConfirm(connection io.Reader) error {
	_, err := expect(connection, KindConfirm)
	return err
}

func Confirmed(connection io.Writer) error {
	return WriteFrame(connection, KindConfirmed, nil)
}

func Refuse(connection io.Writer, reason Refusal) error {
	return WriteFrame(connection, KindRefusal, []byte{byte(reason)})
}

func expect(connection io.Reader, want Kind) ([]byte, error) {
	kind, payload, err := ReadFrame(connection)
	if err != nil {
		return nil, err
	}
	if kind == KindRefusal && len(payload) == 1 {
		return nil, RefusedError{Reason: Refusal(payload[0])}
	}
	if kind != want {
		return nil, ErrProtocol
	}
	return payload, nil
}

// NewWireGuardKey draws a private key, clamped as WireGuard clamps it, and
// the public key the engine will derive from it.
func NewWireGuardKey() (private, public Key, err error) {
	if _, err = rand.Read(private[:]); err != nil {
		return Key{}, Key{}, err
	}
	private[0] &= 248
	private[31] = private[31]&127 | 64
	public, err = PublicKeyOf(private)
	return private, public, err
}

func PublicKeyOf(private Key) (Key, error) {
	key, err := ecdh.X25519().NewPrivateKey(private[:])
	if err != nil {
		return Key{}, err
	}
	return Key(key.PublicKey().Bytes()), nil
}
