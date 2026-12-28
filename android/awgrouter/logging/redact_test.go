package logging

import (
	"regexp"
	"strings"
	"testing"

	"verqis.local/netkit/redact/redacttest"
)

func TestKeysAddressesAndPeersAreStripped(t *testing.T) {
	for name, message := range map[string]string{
		"a base64 key": "handshake with mHtE6X3vKQ5rTzJ1oYb2WcNdF7gLpQrStUvWxYz0A1E=",
		"a hex key":    "static 9f8e7d6c5b4a39281706f5e4d3c2b1a0918273645546372819a0b1c2d3e4f506",
		"a peer":       "peer(mHtE…xYz0) - Handshake did not complete",
		"an endpoint":  "sending to 203.0.113.10:51820 failed",
		"a subnet":     "route 198.51.100.0/24 is unreachable",
		"an IPv6 host": "sending to 2001:db8::a failed",
	} {
		redacted := Redact(message)
		if !strings.Contains(redacted, "<redacted>") {
			t.Errorf("%s: %q kept its secret", name, redacted)
		}
	}
}

func TestTheMessageItselfSurvives(t *testing.T) {
	redacted := Redact("sending to 203.0.113.10:51820 failed")
	if !strings.HasPrefix(redacted, "sending to ") || !strings.HasSuffix(redacted, " failed") {
		t.Errorf("redacted = %q", redacted)
	}
}

func TestFormattingHappensBeforeStripping(t *testing.T) {
	redacted := Redactf("peer(%s) is silent", "mHtE…xYz0")
	if strings.Contains(redacted, "mHtE") {
		t.Errorf("redacted = %q", redacted)
	}
}

// corpusPath is the file shared with the client, service and phone redaction tests.
// The contract is that these lines lose these things, not the expressions: this half also eats endpoint ports and peer parentheses.
// `output` is not asserted, as hiding more than the others is the safe direction.
const corpusPath = "../../../test/core/logging/redaction_cases.json"

func TestTheSharedCorpusLosesTheSameThingsHere(t *testing.T) {
	for _, one := range redacttest.Read(t, corpusPath).Cases {
		one.CheckParts(t, Redact(one.Line))
	}
}

// Ports and peers are eaten here, so only the aliases of `output` are matched.
func TestTheAliasesAgreeWithTheOtherHalves(t *testing.T) {
	corpus := redacttest.Read(t, corpusPath)
	SetAliasKey(corpus.Key)
	t.Cleanup(func() { SetAliasKey(nil) })

	alias := regexp.MustCompile(`<(?:key|id|ip):[0-9a-f]{6}>`)
	for _, one := range corpus.Aliased {
		got := Redact(one.Line)
		for _, wanted := range alias.FindAllString(one.Output, -1) {
			if !strings.Contains(got, wanted) {
				t.Errorf("%q\n  got  %q\n  without %s", one.Line, got, wanted)
			}
		}
	}
}

func TestWithoutAKeyNothingIsAliased(t *testing.T) {
	SetAliasKey(nil)

	if got := Redact("sending to 203.0.113.10:51820 failed"); got != "sending to <redacted> failed" {
		t.Errorf("redacted = %q", got)
	}
}

// Three groups are a clock, never a whole IPv6 address.
func TestAClockSurvives(t *testing.T) {
	if got := Redact("the handshake was last heard at 15:04:05"); got != "the handshake was last heard at 15:04:05" {
		t.Errorf("redacted = %q", got)
	}
}
