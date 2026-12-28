package dpiprobe

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"verqis.local/dpiprobe/censortest"
)

// browsing stands in for a site that speaks HTTP/2 when [h2] says so, and
// answers the probe's browser hello through [between] when it is given.
func browsing(
	t *testing.T,
	h2 bool,
	between func(t *testing.T, upstream string) string,
	handler http.HandlerFunc,
) (string, Reply, error) {
	t.Helper()
	certificate, root := selfSigned(t)
	server := httptest.NewUnstartedServer(handler)
	server.EnableHTTP2 = h2
	server.TLS = &tls.Config{Certificates: []tls.Certificate{certificate}}
	server.StartTLS()
	t.Cleanup(server.Close)

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	address := server.Listener.Addr().String()
	if between != nil {
		address = between(t, address)
	}
	raw, err := net.Dial("tcp", address)
	if err != nil {
		t.Fatalf("no connection: %v", err)
	}
	defer raw.Close()
	roots := x509.NewCertPool()
	roots.AddCert(root)
	client, err := HandshakeAsBrowser(ctx, raw, &tls.Config{ServerName: probedName, RootCAs: roots})
	if err != nil {
		t.Fatalf("no handshake: %v", err)
	}
	reply, err := ReadPastFreezeAsBrowser(ctx, client, probedName)
	return client.ConnectionState().NegotiatedProtocol, reply, err
}

func TestABrowserHelloIsAnsweredOverHTTP2(t *testing.T) {
	var asked string
	protocol, _, err := browsing(t, true, nil, func(writer http.ResponseWriter, request *http.Request) {
		asked = request.Header.Get("Range")
		_, _ = writer.Write([]byte("a short page"))
	})

	if protocol != "h2" || err != nil {
		t.Fatalf("over %q the page was read as %v", protocol, err)
	}
	if asked != "bytes=0-65535" {
		t.Errorf("the server was asked for %q", asked)
	}
}

func TestAPageOverHTTP2LongerThanTheThresholdIsAnAnswer(t *testing.T) {
	_, _, err := browsing(t, true, nil, func(writer http.ResponseWriter, _ *http.Request) {
		_, _ = writer.Write([]byte(strings.Repeat("a", 2*Threshold)))
	})

	if err != nil {
		t.Fatalf("a long page was read as %v", err)
	}
}

func TestAnHTTP2AnswerThatStopsIsFrozen(t *testing.T) {
	t.Parallel()
	_, _, err := browsing(t, true, nil, func(writer http.ResponseWriter, request *http.Request) {
		writer.Header().Set("Content-Length", "40000")
		_, _ = writer.Write([]byte(strings.Repeat("a", 4096)))
		writer.(http.Flusher).Flush()
		select {
		case <-request.Context().Done():
		case <-time.After(stallBound):
		}
	})

	if !errors.Is(err, ErrFrozen) {
		t.Fatalf("a stalled answer was read as %v", err)
	}
}

// The padding frames are bytes on the wire a freeze counts, as headers were.
func TestAShortPageOverHTTP2BehindTheFreezeIsNotAnAnswer(t *testing.T) {
	t.Parallel()
	censor := func(t *testing.T, upstream string) string { return censortest.Counting(t, upstream, 16*1024) }

	_, _, err := browsing(t, true, censor, func(writer http.ResponseWriter, _ *http.Request) {
		_, _ = writer.Write([]byte(strings.Repeat("a", 2048)))
	})

	if !errors.Is(err, ErrFrozen) {
		t.Fatalf("a freeze was read as %v", err)
	}
}

func TestAServerWithoutHTTP2IsAskedOverHTTP1(t *testing.T) {
	protocol, _, err := browsing(t, false, nil, func(writer http.ResponseWriter, _ *http.Request) {
		_, _ = writer.Write([]byte("a short page"))
	})

	if protocol == "h2" || err != nil {
		t.Fatalf("over %q the page was read as %v", protocol, err)
	}
}

// The head says whether the server takes HTTP/3, over either protocol: only
// then is a QUIC Initial it leaves unanswered one the network silenced.
func TestAnAnswerSaysWhetherItOffersHTTP3(t *testing.T) {
	for name, test := range map[string]struct {
		altSvc string
		offers bool
	}{
		"the final version":  {altSvc: `h3=":443"; ma=86400`, offers: true},
		"among drafts":       {altSvc: `h3-29=":443", h3=":443"`, offers: true},
		"drafts alone":       {altSvc: `h3-29=":443"; ma=86400`},
		"nothing but HTTP/2": {altSvc: `h2="alt.example:443"`},
		"cleared":            {altSvc: "clear"},
		"no header":          {},
	} {
		for _, h2 := range []bool{false, true} {
			_, reply, err := browsing(t, h2, nil, func(writer http.ResponseWriter, _ *http.Request) {
				if test.altSvc != "" {
					writer.Header().Set("Alt-Svc", test.altSvc)
				}
				_, _ = writer.Write([]byte("a short page"))
			})
			if err != nil {
				t.Fatalf("%s, h2 %v: the page was read as %v", name, h2, err)
			}
			if reply.HTTP3 != test.offers {
				t.Errorf("%s, h2 %v: offers HTTP/3 = %v", name, h2, reply.HTTP3)
			}
		}
	}
}
