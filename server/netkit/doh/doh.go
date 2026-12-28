// Package doh holds what the two DNS-over-HTTPS clients must agree on. The
// HTTP client, its dialer and the side of the tunnel it leaves by stay with
// each of them.
package doh

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
)

// Path is where a resolver takes questions, as RFC 8484 suggests.
const Path = "/dns-query"

// MediaType is the wire format RFC 8484 posts and expects back.
const MediaType = "application/dns-message"

// MostBytes is the longest DNS message: two bytes of length say no more.
const MostBytes = 65535

// Exchange posts [query] to the resolver at [host] through [client] and answers
// the body of a 200, at most [MostBytes] of it. Any other answer is read to the
// end first, or its connection could not carry the next question.
func Exchange(ctx context.Context, client *http.Client, host string, query []byte) ([]byte, error) {
	request, err := http.NewRequestWithContext(ctx,
		http.MethodPost, "https://"+host+Path, bytes.NewReader(query))
	if err != nil {
		return nil, err
	}
	request.Header.Set("Content-Type", MediaType)
	request.Header.Set("Accept", MediaType)

	response, err := client.Do(request)
	if err != nil {
		return nil, err
	}
	defer response.Body.Close()
	body := io.LimitReader(response.Body, MostBytes)
	if response.StatusCode != http.StatusOK {
		_, _ = io.Copy(io.Discard, body)
		return nil, fmt.Errorf("doh: the resolver answered %s", response.Status)
	}
	return io.ReadAll(body)
}

// MostRedirects is where a resolver redirecting to itself is taken for a loop.
const MostRedirects = 10

var (
	ErrTooManyRedirects = errors.New("too many DNS redirects")
	ErrRedirectLeaves   = errors.New("DNS redirect leaves the encrypted resolver")
)

// CheckRedirect is an [http.Client.CheckRedirect] that follows a resolver
// only to itself, as the query is the body and a redirect elsewhere would hand it to another host.
// The updater's policy differs on purpose, as it is sent to a CDN.
func CheckRedirect(request *http.Request, via []*http.Request) error {
	if len(via) >= MostRedirects {
		return ErrTooManyRedirects
	}
	original := via[0].URL
	if request.URL.Scheme != "https" || request.URL.User != nil ||
		!strings.EqualFold(request.URL.Hostname(), original.Hostname()) ||
		portOf(request) != portOf(via[0]) {
		return ErrRedirectLeaves
	}
	return nil
}

func portOf(request *http.Request) string {
	if port := request.URL.Port(); port != "" {
		return port
	}
	return "443"
}
