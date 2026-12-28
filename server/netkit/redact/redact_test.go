package redact

import (
	"encoding/base64"
	"encoding/hex"
	"testing"

	"verqis.local/netkit/redact/redacttest"
)

// corpusPath is the file the Dart, Kotlin and both Go halves of the seam read.
const corpusPath = "../../../test/core/logging/redaction_cases.json"

func TestTheDefaultRulesWriteTheCorpusOutput(t *testing.T) {
	for _, one := range redacttest.Read(t, corpusPath).Cases {
		one.Check(t, Apply(one.Line, Default, nil))
	}
}

func TestTheAliasesAreTheCorpusAliases(t *testing.T) {
	corpus := redacttest.Read(t, corpusPath)
	for _, one := range corpus.Aliased {
		one.Check(t, Apply(one.Line, Default, corpus.Key))
	}
}

// An endpoint with and without its port, and a key in either spelling, is one
// value: the alias is what lets a reader follow it across lines.
func TestOneValueKeepsOneAliasAcrossItsSpellings(t *testing.T) {
	key := []byte("a key for the test")
	rules := []Rule{KeyBase64, KeyHex, Address4AndPort}
	same := func(first, second string) {
		t.Helper()
		if a, b := Apply(first, rules, key), Apply(second, rules, key); a != b {
			t.Errorf("%q and %q came out as %q and %q", first, second, a, b)
		}
	}
	same("203.0.113.10:51820", "203.0.113.10")
	same("203.0.113.10/32", "203.0.113.10")
	raw := make([]byte, 32)
	raw[0] = 0x9f
	same(hex.EncodeToString(raw), base64.StdEncoding.EncodeToString(raw))
}

// A clock has three groups, and a pause that ends at one is worth reading.
func TestAClockIsNotAnAddress(t *testing.T) {
	if got := Apply("the tunnel is down until 15:04:05", Default, nil); got != "the tunnel is down until 15:04:05" {
		t.Errorf("redacted = %q", got)
	}
}
