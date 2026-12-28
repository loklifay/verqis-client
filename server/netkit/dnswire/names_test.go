package dnswire

import (
	"testing"

	"golang.org/x/net/dns/dnsmessage"
)

// A name that only mentions the zone is an ordinary name.
func TestOnlyTheSpecialNamesAndTheirSubdomainsAreSpecial(t *testing.T) {
	for name, want := range map[string]bool{
		"onion.":             true,
		"a.b.OnIoN.":         true,
		"onion.example.com.": false,
		"myonion.":           false,
	} {
		if got := IsOnion(name); got != want {
			t.Errorf("IsOnion(%q) = %v, want %v", name, got, want)
		}
	}
	for name, want := range map[string]bool{
		"use-application-dns.net":       true,
		"Use-Application-DNS.net.":      true,
		"x.use-application-dns.net.":    true,
		"notuse-application-dns.net.":   false,
		"use-application-dns.net.evil.": false,
		"application-dns.net.":          false,
	} {
		if got := IsCanary(name); got != want {
			t.Errorf("IsCanary(%q) = %v, want %v", name, got, want)
		}
	}
}

// A zone the session names covers the names below it and nothing that merely
// ends the same way. The onion zone stays whatever the session names.
func TestTheNamedZonesAndTheOnionZoneAreAskedInTheOpen(t *testing.T) {
	open := NewInTheOpen([]string{"ChatGPT.com.", "", "gemini.google.com"})
	for name, want := range map[string]bool{
		"chatgpt.com.":       true,
		"cdn.ChatGPT.com.":   true,
		"notchatgpt.com.":    false,
		"chatgpt.com.evil.":  false,
		"gemini.google.com.": true,
		"google.com.":        false,
		"site.onion.":        true,
		"example.com.":       false,
		".":                  false,
	} {
		if got := open.Has(name); got != want {
			t.Errorf("Has(%q) = %v, want %v", name, got, want)
		}
	}
	if !(InTheOpen{}).Has("site.onion.") || (InTheOpen{}).Has("chatgpt.com.") {
		t.Error("the zero value is not the onion zone alone")
	}
}

func TestOnlyAnHTTPSQuestionAboutAPortStandsForItsSite(t *testing.T) {
	for _, test := range []struct {
		name string
		kind dnsmessage.Type
		want string
	}{
		{"_8443._https.api.example.", dnsmessage.TypeHTTPS, "api.example."},
		{"_8443._HTTPS.API.example", dnsmessage.TypeHTTPS, "API.example"},
		{"api.example.", dnsmessage.TypeHTTPS, "api.example."},
		{"_8443._https.api.example.", dnsmessage.TypeA, "_8443._https.api.example."},
		{"_853._dot.api.example.", dnsmessage.TypeHTTPS, "_853._dot.api.example."},
		{"_https.api.example.", dnsmessage.TypeHTTPS, "_https.api.example."},
		{"_0._https.api.example.", dnsmessage.TypeHTTPS, "_0._https.api.example."},
		{"_65536._https.api.example.", dnsmessage.TypeHTTPS, "_65536._https.api.example."},
		{"_8443._https.", dnsmessage.TypeHTTPS, "_8443._https."},
	} {
		if got := Site(test.name, test.kind); got != test.want {
			t.Errorf("%s %v stands for %q, want %q", test.name, test.kind, got, test.want)
		}
	}
}
