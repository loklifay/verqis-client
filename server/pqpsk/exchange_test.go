package pqpsk

import (
	"bytes"
	"crypto/mlkem"
	"crypto/mlkem/mlkemtest"
	"encoding/hex"
	"testing"
)

func sequence(length int, next func(int) byte) []byte {
	out := make([]byte, length)
	for index := range out {
		out[index] = next(index)
	}
	return out
}

// The expected keys were computed apart from this package, with Python's hmac
// and hashlib over the same inputs.
func TestDeriveMatchesAnIndependentHKDF(t *testing.T) {
	encapsulationKey := sequence(mlkem.EncapsulationKeySize768, func(i int) byte { return byte(i % 251) })
	ciphertext := sequence(mlkem.CiphertextSize768, func(i int) byte { return byte(i * 7) })
	shared := sequence(32, func(i int) byte { return byte(0x40 + i) })
	installation := Key(sequence(KeySize, func(i int) byte { return byte(i) }))

	for _, test := range []struct {
		name         string
		installation Key
		want         string
	}{
		{"with an installation key", installation, "39bd293080011e1d5b1050c1d9c87b17db77d53470550cb2daac8e3970fc913a"},
		{"without one", Key{}, "299ae2c3efc1c55c1f83216b72b1a182043370e18ef2da75a4e5a43fbfa62c49"},
	} {
		t.Run(test.name, func(t *testing.T) {
			key, err := Derive(test.installation, shared, encapsulationKey, ciphertext)
			if err != nil {
				t.Fatal(err)
			}
			if got := key.Hex(); got != test.want {
				t.Fatalf("Derive = %s, want %s", got, test.want)
			}
		})
	}
}

// Pins ML-KEM and the derivation together: the three builds of this package
// compile with different toolchains, and a drift in either would show here
// before it showed as a handshake that never completes.
func TestAFixedExchangeGivesAFixedKey(t *testing.T) {
	decapsulation, err := mlkem.NewDecapsulationKey768(sequence(mlkem.SeedSize, func(i int) byte { return byte(i) }))
	if err != nil {
		t.Fatal(err)
	}
	offer := &Offer{decapsulation: decapsulation}
	_, ciphertext, err := mlkemtest.Encapsulate768(
		decapsulation.EncapsulationKey(),
		sequence(32, func(i int) byte { return byte(0xa0 + i) }),
	)
	if err != nil {
		t.Fatal(err)
	}
	key, err := offer.Finish(ciphertext, Key(sequence(KeySize, func(i int) byte { return byte(i) })))
	if err != nil {
		t.Fatal(err)
	}
	const want = "78feed662f566dab2a14e6d9ef1c083ed06fc1057c92c22c8fc4c6888737ec56"
	if got := key.Hex(); got != want {
		t.Fatalf("key = %s, want %s", got, want)
	}
}

func TestBothSidesDeriveTheSameKey(t *testing.T) {
	installation := Key(sequence(KeySize, func(i int) byte { return byte(3 * i) }))
	offer, err := NewOffer()
	if err != nil {
		t.Fatal(err)
	}
	answering, ciphertext, err := Accept(offer.EncapsulationKey(), installation)
	if err != nil {
		t.Fatal(err)
	}
	offering, err := offer.Finish(ciphertext, installation)
	if err != nil {
		t.Fatal(err)
	}
	if offering != answering {
		t.Fatalf("the two sides disagree: %s and %s", offering, answering)
	}
	if offering == installation || offering.IsZero() {
		t.Fatalf("the derived key is %s", offering)
	}
}

func TestEveryExchangeGivesANewKey(t *testing.T) {
	installation := Key(sequence(KeySize, func(i int) byte { return byte(i) }))
	seen := map[Key]bool{}
	for range 3 {
		offer, err := NewOffer()
		if err != nil {
			t.Fatal(err)
		}
		key, _, err := Accept(offer.EncapsulationKey(), installation)
		if err != nil {
			t.Fatal(err)
		}
		if seen[key] {
			t.Fatalf("key %s came twice", key)
		}
		seen[key] = true
	}
}

func TestADifferentInstallationKeyGivesADifferentKey(t *testing.T) {
	offer, err := NewOffer()
	if err != nil {
		t.Fatal(err)
	}
	answering, ciphertext, err := Accept(offer.EncapsulationKey(), Key{1})
	if err != nil {
		t.Fatal(err)
	}
	offering, err := offer.Finish(ciphertext, Key{2})
	if err != nil {
		t.Fatal(err)
	}
	if offering == answering {
		t.Fatal("two installation keys derived one key")
	}
}

func TestATamperedCiphertextGivesADifferentKeyRatherThanAnError(t *testing.T) {
	offer, err := NewOffer()
	if err != nil {
		t.Fatal(err)
	}
	answering, ciphertext, err := Accept(offer.EncapsulationKey(), Key{})
	if err != nil {
		t.Fatal(err)
	}
	tampered := bytes.Clone(ciphertext)
	tampered[0] ^= 1
	offering, err := offer.Finish(tampered, Key{})
	if err != nil {
		t.Fatal(err)
	}
	if offering == answering {
		t.Fatal("a tampered ciphertext derived the same key")
	}
}

func TestMalformedInputIsRefused(t *testing.T) {
	if _, _, err := Accept(make([]byte, 100), Key{}); err != ErrEncapsulationKey {
		t.Fatalf("Accept on a short key = %v", err)
	}
	offer, err := NewOffer()
	if err != nil {
		t.Fatal(err)
	}
	if _, err := offer.Finish(make([]byte, mlkem.CiphertextSize768-1), Key{}); err != ErrCiphertext {
		t.Fatalf("Finish on a short ciphertext = %v", err)
	}
}

func TestKeysReadBothForms(t *testing.T) {
	key := Key(sequence(KeySize, func(i int) byte { return byte(i) }))
	fromBase64, err := ParseKey(key.String())
	if err != nil || fromBase64 != key {
		t.Fatalf("ParseKey = %s, %v", fromBase64, err)
	}
	fromHex, err := ParseHexKey(hex.EncodeToString(key[:]))
	if err != nil || fromHex != key {
		t.Fatalf("ParseHexKey = %s, %v", fromHex, err)
	}
	for _, bad := range []string{"", "AAAA", key.Hex()} {
		if _, err := ParseKey(bad); err == nil {
			t.Fatalf("ParseKey(%q) took it", bad)
		}
	}
}
