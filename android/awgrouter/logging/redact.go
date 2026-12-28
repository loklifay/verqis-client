// Package logging is the one seam every message of this artifact leaves through.
//
// The classifier sees the names a user opens, so nothing it handles may be written down.
// The messages given here carry none, and Redact removes what the library underneath writes: peer keys and endpoints.
package logging

import (
	"fmt"
	"regexp"
	"sync/atomic"

	"verqis.local/netkit/redact"
)

// sensitive is [redact.Default] and stricter where the device writes endpoints with ports and names peers in parentheses.
var sensitive = []redact.Rule{
	redact.OAuthToken,
	redact.S3Key,
	redact.KeyBase64,
	redact.KeyHex,

	// `peer(AbCd...WxYz)` is how the device names a peer in its errors.
	{Pattern: regexp.MustCompile(`peer\([^)<]*\)`), Alias: redact.None},

	// Not written by this artifact, kept as the corpus is one contract for every half of the seam.
	redact.AccessID,
	redact.Link,

	redact.Address4AndPort,
	redact.Address6Collapsed,
	redact.Address6,
}

// aliasKey is the phone's log key, nil until handed over, which writes [redact.Placeholder].
var aliasKey atomic.Pointer[[]byte]

func SetAliasKey(key []byte) {
	if len(key) == 0 {
		aliasKey.Store(nil)
		return
	}
	kept := append([]byte(nil), key...)
	aliasKey.Store(&kept)
}

// Redact strips keys and addresses, leaving the same alias wherever the same value was.
func Redact(message string) string {
	var key []byte
	if kept := aliasKey.Load(); kept != nil {
		key = *kept
	}
	return redact.Apply(message, sensitive, key)
}

func Redactf(format string, arguments ...any) string {
	return Redact(fmt.Sprintf(format, arguments...))
}
