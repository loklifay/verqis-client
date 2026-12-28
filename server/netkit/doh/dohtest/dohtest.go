// Package dohtest holds a DNS-over-HTTPS client to the redirect policy of doh,
// for the tests of the desktop service and of the Android router.
package dohtest

import (
	"bytes"
	"io"
	"net/http"
	"strings"
	"testing"
)

// redirectTransport answers every question with a redirect but the one at /answer.
type redirectTransport struct {
	location string
	status   int
	seen     []*http.Request
	bodies   []string
}

func (r *redirectTransport) RoundTrip(request *http.Request) (*http.Response, error) {
	r.seen = append(r.seen, request)
	payload, err := io.ReadAll(request.Body)
	if err != nil {
		return nil, err
	}
	r.bodies = append(r.bodies, string(payload))
	response := &http.Response{StatusCode: http.StatusOK, Header: make(http.Header), Body: io.NopCloser(strings.NewReader("answer")), Request: request}
	if request.URL.Path != "/answer" {
		response.StatusCode = r.status
		response.Header.Set("Location", r.location)
	}
	return response, nil
}

// RedirectsStayAtTheResolver checks that the redirect policy of a client for
// https://192.0.2.1 follows it only to itself. The client's transport is replaced.
func RedirectsStayAtTheResolver(t *testing.T, newClient func(t *testing.T) *http.Client) {
	t.Helper()
	for _, status := range []int{http.StatusTemporaryRedirect, http.StatusPermanentRedirect} {
		for _, tc := range []struct {
			name, location string
			allowed        bool
		}{
			{"path", "/answer", true},
			{"explicit default port", "https://192.0.2.1:443/answer", true},
			{"clear text", "http://192.0.2.1/answer", false},
			{"other host", "https://192.0.2.2/answer", false},
			{"other port", "https://192.0.2.1:444/answer", false},
			{"credentials", "https://user:secret@192.0.2.1/answer", false},
			{"loop", "/dns-query", false},
		} {
			t.Run(http.StatusText(status)+"/"+tc.name, func(t *testing.T) {
				client := newClient(t)
				transport := &redirectTransport{location: tc.location, status: status}
				client.Transport = transport
				request, err := http.NewRequest(http.MethodPost, "https://192.0.2.1/dns-query", bytes.NewReader([]byte("private DNS question")))
				if err != nil {
					t.Fatal(err)
				}
				response, err := client.Do(request)
				if response != nil {
					response.Body.Close()
				}
				if tc.allowed {
					if err != nil {
						t.Fatalf("same-resolver redirect failed: %v", err)
					}
					if len(transport.seen) != 2 || transport.seen[1].Method != http.MethodPost || transport.bodies[1] != transport.bodies[0] {
						t.Fatalf("redirect changed the DNS POST: %v", transport.bodies)
					}
				} else {
					if err == nil {
						t.Fatal("unsafe or looping redirect was followed")
					}
					if tc.name != "loop" && len(transport.seen) != 1 {
						t.Fatalf("DNS was sent to the redirect target: %v", transport.seen)
					}
					if tc.name == "loop" && len(transport.seen) > 10 {
						t.Fatal("redirect loop exceeded its limit")
					}
				}
			})
		}
	}
}
