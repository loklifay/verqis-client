package doh

import (
	"bytes"
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

func requestTo(t *testing.T, raw string) *http.Request {
	t.Helper()
	parsed, err := url.Parse(raw)
	if err != nil {
		t.Fatal(err)
	}
	return &http.Request{URL: parsed}
}

func TestARedirectIsFollowedOnlyToTheSameResolver(t *testing.T) {
	cases := []struct {
		name, from, to string
		want           error
	}{
		{"another path", "https://192.0.2.1/dns-query", "https://192.0.2.1/answer", nil},
		{"the default port named", "https://192.0.2.1/dns-query", "https://192.0.2.1:443/answer", nil},
		{"the default port dropped", "https://192.0.2.1:443/dns-query", "https://192.0.2.1/answer", nil},
		{"the host in another case", "https://dns.example/dns-query", "https://DNS.Example/answer", nil},
		{"the same other port", "https://192.0.2.1:8443/dns-query", "https://192.0.2.1:8443/answer", nil},
		{"another port", "https://192.0.2.1/dns-query", "https://192.0.2.1:444/answer", ErrRedirectLeaves},
		{"down to clear text", "https://192.0.2.1/dns-query", "http://192.0.2.1/answer", ErrRedirectLeaves},
		{"another host", "https://192.0.2.1/dns-query", "https://192.0.2.2/answer", ErrRedirectLeaves},
		{"credentials", "https://192.0.2.1/dns-query", "https://user:secret@192.0.2.1/answer", ErrRedirectLeaves},
	}
	for _, c := range cases {
		err := CheckRedirect(requestTo(t, c.to), []*http.Request{requestTo(t, c.from)})
		if !errors.Is(err, c.want) {
			t.Errorf("%s: %v, want %v", c.name, err, c.want)
		}
	}
}

func TestARedirectLoopEndsAtTheLimit(t *testing.T) {
	from := requestTo(t, "https://192.0.2.1/dns-query")
	via := []*http.Request{from}
	for len(via) < MostRedirects {
		if err := CheckRedirect(from, via); err != nil {
			t.Fatalf("redirect %d refused: %v", len(via), err)
		}
		via = append(via, from)
	}

	if err := CheckRedirect(from, via); !errors.Is(err, ErrTooManyRedirects) {
		t.Errorf("redirect %d: %v, want the limit", len(via), err)
	}
}

// resolverAnswering is a resolver that echoes the question back, or answers
// [status] with a body when it is not 200.
func resolverAnswering(t *testing.T, status int, body []byte) *httptest.Server {
	t.Helper()
	server := httptest.NewTLSServer(http.HandlerFunc(func(writer http.ResponseWriter, request *http.Request) {
		if request.Method != http.MethodPost || request.URL.Path != Path ||
			request.Header.Get("Content-Type") != MediaType || request.Header.Get("Accept") != MediaType {
			http.Error(writer, "not a DNS question", http.StatusBadRequest)
			return
		}
		question, _ := io.ReadAll(request.Body)
		writer.WriteHeader(status)
		if status == http.StatusOK {
			_, _ = writer.Write(question)
			return
		}
		_, _ = writer.Write(body)
	}))
	t.Cleanup(server.Close)
	return server
}

func hostOf(server *httptest.Server) string {
	return strings.TrimPrefix(server.URL, "https://")
}

func TestAnAnswerIsTheBodyOfA200(t *testing.T) {
	server := resolverAnswering(t, http.StatusOK, nil)

	answer, err := Exchange(context.Background(), server.Client(), hostOf(server), []byte("question"))
	if err != nil || string(answer) != "question" {
		t.Errorf("answer %q, %v; want the question back", answer, err)
	}
}

func TestARefusalIsAnErrorNamingTheStatus(t *testing.T) {
	server := resolverAnswering(t, http.StatusServiceUnavailable, []byte("busy"))

	answer, err := Exchange(context.Background(), server.Client(), hostOf(server), []byte("question"))
	if err == nil || answer != nil || !strings.Contains(err.Error(), "503") {
		t.Errorf("answer %q, %v; want the refusal named", answer, err)
	}
}

func TestAnAnswerStopsAtTheLongestMessage(t *testing.T) {
	server := resolverAnswering(t, http.StatusOK, nil)

	answer, err := Exchange(context.Background(), server.Client(), hostOf(server), bytes.Repeat([]byte("x"), MostBytes+1))
	if err != nil || len(answer) != MostBytes {
		t.Errorf("read %d bytes, %v; want %d", len(answer), err, MostBytes)
	}
}
