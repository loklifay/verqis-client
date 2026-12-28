package pqpsk

import (
	"bytes"
	"errors"
	"net"
	"testing"
)

func TestTheTwoHalvesAgreeOverAConnection(t *testing.T) {
	client, server := net.Pipe()
	defer client.Close()
	defer server.Close()
	installation := Key{7, 7, 7}

	offered := make(chan Offered, 1)
	failed := make(chan error, 1)
	go func() {
		result, err := Answer(server, installation)
		if err != nil {
			failed <- err
			return
		}
		offered <- result
		if err := AwaitConfirm(server); err != nil {
			failed <- err
			return
		}
		failed <- Confirmed(server)
	}()

	proposal, err := Propose(client, installation)
	if err != nil {
		t.Fatal(err)
	}
	answered := <-offered
	if answered.PSK != proposal.PSK {
		t.Fatalf("the preshared keys differ: %s and %s", proposal.PSK, answered.PSK)
	}
	public, err := PublicKeyOf(proposal.Private)
	if err != nil || public != answered.Public {
		t.Fatalf("the server learned %s for a private key whose public key is %s", answered.Public, public)
	}
	if err := Confirm(client); err != nil {
		t.Fatal(err)
	}
	if err := <-failed; err != nil {
		t.Fatal(err)
	}
}

func TestARefusalReachesTheOfferingSide(t *testing.T) {
	client, server := net.Pipe()
	defer client.Close()
	defer server.Close()
	go func() {
		_, _, _ = ReadFrame(server)
		_ = Refuse(server, RefusedUnknown)
	}()

	_, err := Propose(client, Key{})
	var refused RefusedError
	if !errors.As(err, &refused) || refused.Reason != RefusedUnknown {
		t.Fatalf("Propose = %v", err)
	}
}

func TestAnOfferOfAnotherVersionIsRefused(t *testing.T) {
	var stream bytes.Buffer
	if err := WriteFrame(&stream, KindOffer, []byte{Version + 1}); err != nil {
		t.Fatal(err)
	}
	if _, err := Answer(&stream, Key{}); !errors.Is(err, ErrVersion) {
		t.Fatalf("Answer = %v", err)
	}
	kind, payload, err := ReadFrame(&stream)
	if err != nil || kind != KindRefusal || payload[0] != byte(RefusedVersion) {
		t.Fatalf("the reply = %d, %v, %v", kind, payload, err)
	}
}

func TestAShortOfferIsNotAnswered(t *testing.T) {
	var stream bytes.Buffer
	if err := WriteFrame(&stream, KindOffer, []byte{Version, 1, 2, 3}); err != nil {
		t.Fatal(err)
	}
	if _, err := Answer(&stream, Key{}); !errors.Is(err, ErrEncapsulationKey) {
		t.Fatalf("Answer = %v", err)
	}
	if stream.Len() != 0 {
		t.Fatalf("%d bytes were answered", stream.Len())
	}
}

func TestAFrameOutOfOrderIsAProtocolError(t *testing.T) {
	var stream bytes.Buffer
	if err := WriteFrame(&stream, KindConfirmed, nil); err != nil {
		t.Fatal(err)
	}
	if err := AwaitConfirm(&stream); !errors.Is(err, ErrProtocol) {
		t.Fatalf("AwaitConfirm = %v", err)
	}
}

func TestWireGuardKeysAreClampedAndFresh(t *testing.T) {
	first, firstPublic, err := NewWireGuardKey()
	if err != nil {
		t.Fatal(err)
	}
	second, _, err := NewWireGuardKey()
	if err != nil {
		t.Fatal(err)
	}
	if first == second {
		t.Fatal("two draws gave one key")
	}
	if first[0]&7 != 0 || first[31]&128 != 0 || first[31]&64 == 0 {
		t.Fatalf("%x is not clamped", first)
	}
	if again, _ := PublicKeyOf(first); again != firstPublic {
		t.Fatal("the public key is not a function of the private one")
	}
}
