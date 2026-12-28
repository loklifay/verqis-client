// Package redact hides keys, access ids, links and addresses in a log line,
// for the desktop service and the Android router alike. Each side picks the rules it applies, and the router
// hides more than [Default]. Every side is held to the corpus in `test/core/logging/redaction_cases.json`.
package redact

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"regexp"
	"strings"
)

// Placeholder stands for a value with no alias: a link, or anything at all
// while no key is set.
const Placeholder = "<redacted>"

// Alias names what a hidden value was, [None] writes [Placeholder].
type Alias string

const (
	None Alias = ""
	Key  Alias = "key"
	ID   Alias = "id"
	IP   Alias = "ip"
)

// Rule is one pattern and what its matches are called. A pattern with a
// capturing group hides only from where the group ends: RE2 has no lookbehind,
// so the group takes the character before the match and puts it back.
type Rule struct {
	Pattern *regexp.Regexp
	Alias   Alias
}

var (
	// Google's OAuth client secret, refresh and access tokens, which an XDRIVE
	// transport carries. First, so a key-shaped run inside one is not aliased.
	OAuthToken = Rule{regexp.MustCompile(`\b(?:GOCSPX-|1//|ya29\.)[0-9A-Za-z_.-]{16,}`), None}

	// S3 keys of a bucket XDRIVE polls, in the forms AWS and Yandex Cloud give
	// them. Other providers' are hidden by field name only.
	S3Key = Rule{regexp.MustCompile(`\b(?:(?:AKIA|ASIA)[0-9A-Z]{16}|YC[A-Za-z0-9_-]{22,})\b`), None}

	// A WireGuard key as the client spells it. Without a lookbehind, a run of
	// 43 inside a longer base64 blob is hidden too.
	KeyBase64 = Rule{regexp.MustCompile(`[A-Za-z0-9+/]{43}=`), Key}

	// The same key as the engines' UAPI spells it.
	KeyHex = Rule{regexp.MustCompile(`\b[0-9A-Fa-f]{64}\b`), Key}

	// An XRay access id: the core quotes it back in errors that are logged whole.
	AccessID = Rule{regexp.MustCompile(`\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b`), ID}

	// The links a config travels as, and web links: a subscription's token
	// rides in the path or query, and Go and Dart quote the URL in errors.
	Link = Rule{regexp.MustCompile(`(?i)\b(?:vpn|amnezia|vless|vmess|ss|trojan|hy2|hysteria2|https?)://\S+`), None}

	// An IPv4 address with its prefix, the port stays readable.
	Address4 = Rule{regexp.MustCompile(`\b\d{1,3}(?:\.\d{1,3}){3}(?:/\d{1,2})?\b`), IP}

	// An IPv4 address with its port too, for lines that name endpoints.
	Address4AndPort = Rule{regexp.MustCompile(`\b\d{1,3}(?:\.\d{1,3}){3}(?::\d{1,5})?(?:/\d{1,2})?\b`), IP}

	// Collapsed IPv6, before the full form, which would take the front of `2001:db8:1:2::3` alone. A leading group keeps `art::Runtime::Abort` a name.
	Address6Collapsed = Rule{regexp.MustCompile(`(^|[^\w:])(?:[0-9A-Fa-f]{1,4}:)*[0-9A-Fa-f]{0,4}::[0-9A-Fa-f:.]{0,39}`), IP}

	// Full IPv6 from four groups: three are what a clock reads like, and a
	// full address has eight.
	Address6 = Rule{regexp.MustCompile(`\b(?:[0-9A-Fa-f]{1,4}:){3,7}[0-9A-Fa-f]{1,4}\b`), IP}
)

// Default is what the corpus's `output` is written in: the service applies it,
// and the Dart and Kotlin halves spell the same list.
var Default = []Rule{OAuthToken, S3Key, KeyBase64, KeyHex, AccessID, Link, Address4, Address6Collapsed, Address6}

// Apply runs [rules] in order, writing an alias keyed by [key] for each match,
// or [Placeholder] with no key.
func Apply(text string, rules []Rule, key []byte) string {
	for _, rule := range rules {
		text = replace(text, rule, key)
	}
	return text
}

func replace(text string, rule Rule, key []byte) string {
	matches := rule.Pattern.FindAllStringSubmatchIndex(text, -1)
	if matches == nil {
		return text
	}
	var result strings.Builder
	last := 0
	for _, match := range matches {
		start := match[0]
		if len(match) > 2 {
			start = match[3]
		}
		result.WriteString(text[last:start])
		result.WriteString(AliasOf(rule.Alias, text[start:match[1]], key))
		last = match[1]
	}
	result.WriteString(text[last:])
	return result.String()
}

// AliasOf is the tag every half of the seam computes the same way, so the same
// value carries the same alias in the client's lines and the service's.
func AliasOf(kind Alias, value string, key []byte) string {
	if kind == None || key == nil {
		return Placeholder
	}
	mac := hmac.New(sha256.New, key)
	mac.Write([]byte(kind))
	mac.Write([]byte{0})
	mac.Write(canonical(kind, value))
	return "<" + string(kind) + ":" + hex.EncodeToString(mac.Sum(nil)[:3]) + ">"
}

// canonical gives both spellings of a key the same bytes, and an address the
// same text with or without its port and prefix.
func canonical(kind Alias, value string) []byte {
	switch kind {
	case Key:
		decode := base64.StdEncoding.DecodeString
		if len(value) == 64 {
			decode = hex.DecodeString
		}
		if raw, err := decode(value); err == nil {
			return raw
		}
		return []byte(value)
	case IP:
		// A colon after the dots is an IPv4 port, before them IPv6.
		if dot, colon := strings.IndexByte(value, '.'), strings.IndexByte(value, ':'); dot >= 0 && dot < colon {
			value = value[:colon]
		}
		value, _, _ = strings.Cut(value, "/")
		return []byte(strings.ToLower(value))
	default:
		return []byte(strings.ToLower(value))
	}
}
