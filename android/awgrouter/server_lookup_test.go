package awgrouter

import (
	"errors"
	"testing"

	"verqis-awg-router/direct"
)

type keptOut struct{}

func (keptOut) Protect(int32) bool { return true }

func TestAServerIsNotAskedAboutFromAnUnprotectedSocket(t *testing.T) {
	if _, err := ResolveServer("vpn.example", "", false, false, 1000, nil); !errors.Is(err, direct.ErrUnprotected) {
		t.Fatalf("got %v", err)
	}
}

func TestAServerAddressIsItsOwnAnswer(t *testing.T) {
	got, err := ResolveServer("203.0.113.7", "tls://dns.example", true, false, 1000, keptOut{})
	if err != nil || got != "203.0.113.7\nliteral" {
		t.Fatalf("got %q, %v", got, err)
	}
}
