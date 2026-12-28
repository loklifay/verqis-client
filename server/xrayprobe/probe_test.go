package xrayprobe

import (
	"context"
	"crypto/x509"
	"errors"
	"net"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/core"
	"verqis.local/dpiprobe"
)

// One outbound straight out, so a test covers the dial and the page.
const directDocument = `{
  "log": {"loglevel": "none"},
  "outbounds": [{"protocol": "freedom", "tag": "proxy"}]
}`

const silentDocument = `{
  "log": {"loglevel": "none"},
  "outbounds": [{"protocol": "blackhole", "tag": "proxy"}]
}`

// servingPage points the probe at a loopback page answering with [status] after
// [delay], and counts the connections and requests it gets.
func servingPage(t *testing.T, status int, delay time.Duration) (connections, requests *atomic.Int32) {
	t.Helper()
	only, connections, requests := loopbackPage(t, status, delay)
	askingPages(t, only)
	return connections, requests
}

// askingPages points the probe at [pages] for the length of the test.
func askingPages(t *testing.T, pages ...page) {
	t.Helper()
	earlier := probePages
	probePages = pages
	t.Cleanup(func() { probePages = earlier })
}

// loopbackPage serves a page answering with [status] after [delay], and counts
// the connections and requests it gets.
func loopbackPage(t *testing.T, status int, delay time.Duration) (served page, connections, requests *atomic.Int32) {
	t.Helper()
	connections, requests = &atomic.Int32{}, &atomic.Int32{}
	server := httptest.NewUnstartedServer(http.HandlerFunc(func(writer http.ResponseWriter, _ *http.Request) {
		requests.Add(1)
		time.Sleep(delay)
		writer.WriteHeader(status)
	}))
	server.Config.ConnState = func(_ net.Conn, state http.ConnState) {
		if state == http.StateNew {
			connections.Add(1)
		}
	}
	server.StartTLS()
	t.Cleanup(server.Close)

	host, port, _ := net.SplitHostPort(server.Listener.Addr().String())
	number, _ := strconv.Atoi(port)
	roots := x509.NewCertPool()
	roots.AddCert(server.Certificate())
	return page{host: host, port: number, path: "/generate_204", roots: roots}, connections, requests
}

func probeOne(t *testing.T, timeout time.Duration, document string) (time.Duration, error) {
	t.Helper()
	elapsed, failures := ProbeAll(context.Background(), [][]byte{[]byte(document)}, timeout, 0, "")
	return elapsed[0], failures[0]
}

func TestProbeAsksThePageTwiceOverOneConnection(t *testing.T) {
	connections, requests := servingPage(t, http.StatusNoContent, 0)

	elapsed, err := probeOne(t, 10*time.Second, directDocument)

	if err != nil {
		t.Fatalf("no answer: %v", err)
	}
	if elapsed < 0 {
		t.Errorf("elapsed = %v, want a duration", elapsed)
	}
	if connections.Load() != 1 || requests.Load() != 2 {
		t.Errorf("%d connections and %d requests, want one and two", connections.Load(), requests.Load())
	}
}

func TestProbeCallsSilenceNoAnswerWhenTheTimeRunsOut(t *testing.T) {
	servingPage(t, http.StatusNoContent, 5*time.Second)

	started := time.Now()
	_, err := probeOne(t, 500*time.Millisecond, directDocument)

	if !errors.Is(err, ErrNoAnswer) {
		t.Fatalf("error = %v, want %v", err, ErrNoAnswer)
	}
	if waited := time.Since(started); waited > 3*time.Second {
		t.Errorf("the probe waited %v past its deadline", waited)
	}
}

// An exit that stalls the page it is handed by name still answers by address.
func TestAnEntranceAnswersByWhicheverPageComesBack(t *testing.T) {
	stalled, _, _ := loopbackPage(t, http.StatusNoContent, 5*time.Second)
	answering, _, _ := loopbackPage(t, http.StatusNoContent, 0)
	askingPages(t, stalled, answering)

	started := time.Now()
	_, err := probeOne(t, 3*time.Second, directDocument)

	if err != nil {
		t.Fatalf("no answer: %v", err)
	}
	if waited := time.Since(started); waited > 2*time.Second {
		t.Errorf("the probe waited %v for the stalled page", waited)
	}
}

func TestOnePageIsReachedByAnAddress(t *testing.T) {
	for _, each := range probePages {
		if xnet.ParseAddress(each.host).Family().IsIP() {
			return
		}
	}
	t.Errorf("every page is named: an exit stalling names answers none")
}

func TestAnErrorPageIsNoAnswer(t *testing.T) {
	servingPage(t, http.StatusBadGateway, 0)

	if _, err := probeOne(t, 10*time.Second, directDocument); !errors.Is(err, ErrNoAnswer) {
		t.Fatalf("error = %v, want %v", err, ErrNoAnswer)
	}
}

func TestProbeRefusesADocumentWithNothingToDial(t *testing.T) {
	for name, document := range map[string]string{
		"not JSON":     `outbounds`,
		"no outbounds": `{"log": {}}`,
	} {
		t.Run(name, func(t *testing.T) {
			if _, err := probeOne(t, time.Second, document); !errors.Is(err, ErrInvalidDocument) {
				t.Fatalf("error = %v, want %v", err, ErrInvalidDocument)
			}
		})
	}
}

func TestProbeAllAnswersEachDocumentInItsPlace(t *testing.T) {
	servingPage(t, http.StatusNoContent, 0)
	documents := [][]byte{[]byte(directDocument), []byte(`{"log": {}}`), []byte(directDocument)}

	_, failures := ProbeAll(context.Background(), documents, 10*time.Second, 0, "")

	if failures[0] != nil || failures[2] != nil {
		t.Errorf("the working documents failed: %v, %v", failures[0], failures[2])
	}
	if !errors.Is(failures[1], ErrInvalidDocument) {
		t.Errorf("the empty document answered %v, want %v", failures[1], ErrInvalidDocument)
	}
}

// The Android wrapper shapes what a probe core dials by the fields the app
// writes into the outbounds, so it has to see the core and the document it ran.
func TestRaisedHearsOfEachProbeCoreUntilItCloses(t *testing.T) {
	servingPage(t, http.StatusNoContent, 0)
	var raised, closed atomic.Int32
	var dialled atomic.Pointer[core.Instance]
	earlier := Raised
	Raised = func(instance *core.Instance, document []byte) func() {
		raised.Add(1)
		dialled.Store(instance)
		if !strings.Contains(string(document), `"verqisDpi"`) {
			t.Errorf("the core was raised from %s, without the field of its outbound", document)
		}
		return func() { closed.Add(1) }
	}
	t.Cleanup(func() { Raised = earlier })
	document := `{
  "log": {"loglevel": "none"},
  "outbounds": [{"protocol": "freedom", "tag": "proxy", "verqisDpi": {"tls": {}}}]
}`

	_, failures := ProbeAll(context.Background(), [][]byte{[]byte(document)}, 10*time.Second, 0, "")

	if failures[0] != nil {
		t.Errorf("the document failed: %v", failures[0])
	}
	if raised.Load() != 1 || closed.Load() != 1 || dialled.Load() == nil {
		t.Errorf("raised %d, closed %d, want one of each", raised.Load(), closed.Load())
	}
}

// A session's document names the tun inbound, which reads the descriptor the
// process environment holds. A probe core raising it would read the session's.
func TestAProbeCoreRaisesNoneOfTheSessionsInbounds(t *testing.T) {
	servingPage(t, http.StatusNoContent, 0)
	session := `{
  "log": {"loglevel": "none"},
  "inbounds": [{"protocol": "tun", "tag": "tun-in", "settings": {"name": "verqis", "MTU": 1280}}],
  "outbounds": [{"protocol": "freedom", "tag": "proxy"}],
  "routing": {"rules": [{"type": "field", "inboundTag": ["tun-in"], "outboundTag": "proxy"}]}
}`

	_, failures := ProbeAll(context.Background(), [][]byte{[]byte(session)}, 10*time.Second, 0, "")

	if failures[0] != nil {
		t.Errorf("the session's document was not asked on a core of its own: %v", failures[0])
	}
}

// Were the core to route the page, every document would leave by the first
// outbound of the merged core and the silent one would answer too.
func TestEachDocumentIsAskedThroughItsOwnFirstOutbound(t *testing.T) {
	servingPage(t, http.StatusNoContent, 0)
	documents := [][]byte{[]byte(directDocument), []byte(silentDocument)}

	_, failures := ProbeAll(context.Background(), documents, 2*time.Second, 0, "")

	if failures[0] != nil {
		t.Errorf("the open entrance failed: %v", failures[0])
	}
	if !errors.Is(failures[1], ErrNoAnswer) {
		t.Errorf("the silent entrance answered %v, want %v", failures[1], ErrNoAnswer)
	}
}

// Both documents name their hop alike, and each has to dial through its own.
func TestAnEntranceDialsThroughItsOwnDocumentsHop(t *testing.T) {
	servingPage(t, http.StatusNoContent, 0)
	through := func(hop string) []byte {
		return []byte(`{"log": {"loglevel": "none"}, "outbounds": [
  {"protocol": "freedom", "tag": "exit", "streamSettings": {"sockopt": {"dialerProxy": "hop"}}},
  {"protocol": "` + hop + `", "tag": "hop"}
]}`)
	}

	_, failures := ProbeAll(context.Background(), [][]byte{through("blackhole"), through("freedom")}, 2*time.Second, 0, "")

	if !errors.Is(failures[0], ErrNoAnswer) {
		t.Errorf("the entrance behind a silent hop answered %v, want %v", failures[0], ErrNoAnswer)
	}
	if failures[1] != nil {
		t.Errorf("the entrance behind an open hop failed: %v", failures[1])
	}
}

func TestAnOutboundTheCoreRefusesLeavesTheOthersAsked(t *testing.T) {
	servingPage(t, http.StatusNoContent, 0)
	refused := `{"outbounds": [{"protocol": "freedom", "settings": {"domainStrategy": "nonsense"}}]}`
	documents := [][]byte{[]byte(directDocument), []byte(refused), []byte(directDocument)}

	_, failures := ProbeAll(context.Background(), documents, 10*time.Second, 0, "")

	if failures[0] != nil || failures[2] != nil {
		t.Errorf("the working documents failed: %v, %v", failures[0], failures[2])
	}
	if !errors.Is(failures[1], ErrStartFailed) {
		t.Errorf("the refused document answered %v, want %v", failures[1], ErrStartFailed)
	}
}

// servingFreeze points a freeze question at a loopback page whose handler is
// [answer], and returns the host to ask.
func servingFreeze(t *testing.T, answer http.HandlerFunc) string {
	t.Helper()
	server := httptest.NewTLSServer(answer)
	t.Cleanup(server.Close)
	host, port, _ := net.SplitHostPort(server.Listener.Addr().String())
	number, _ := strconv.Atoi(port)
	roots := x509.NewCertPool()
	roots.AddCert(server.Certificate())
	earlierPort, earlierRoots := freezePort, freezeRoots
	freezePort, freezeRoots = number, roots
	t.Cleanup(func() { freezePort, freezeRoots = earlierPort, earlierRoots })
	return host
}

func freezeOne(host string) error {
	_, failures := ProbeAll(context.Background(), [][]byte{[]byte(directDocument)}, 15*time.Second, 0, host)
	return failures[0]
}

func TestAPageThatEndsIsNoFreeze(t *testing.T) {
	host := servingFreeze(t, func(writer http.ResponseWriter, _ *http.Request) {
		_, _ = writer.Write([]byte(strings.Repeat("a", 2048)))
	})

	if err := freezeOne(host); err != nil {
		t.Fatalf("a short page through the core was read as %v", err)
	}
}

// The core's connection ignores deadlines, so without them the stall would be
// read as the probe's own time running out rather than a freeze.
func TestABodyThatStopsThroughTheCoreIsAFreeze(t *testing.T) {
	host := servingFreeze(t, func(writer http.ResponseWriter, _ *http.Request) {
		writer.Header().Set("Content-Length", "40000")
		_, _ = writer.Write([]byte(strings.Repeat("a", 4096)))
		writer.(http.Flusher).Flush()
		time.Sleep(dpiprobe.StallTimeout + 2*time.Second)
	})

	if err := freezeOne(host); !errors.Is(err, ErrFrozen) {
		t.Fatalf("a stalled body through the core was read as %v", err)
	}
}

func TestTheEntrancesAskedTogetherAreTheCallersUpToACap(t *testing.T) {
	for asked, want := range map[int]int{0: asksAtOnce, -1: asksAtOnce, 12: 12, 500: mostAsksAtOnce} {
		if got := asksAtOnceFor(asked); got != want {
			t.Errorf("asksAtOnceFor(%d) = %d, want %d", asked, got, want)
		}
	}
}

// A running session's core, with an open and a silent entrance.
func runningCore(t *testing.T) *core.Instance {
	t.Helper()
	instance, err := start(map[string]any{
		"log": map[string]any{"loglevel": "none"},
		"outbounds": []any{
			map[string]any{"protocol": "freedom", "tag": "open"},
			map[string]any{"protocol": "blackhole", "tag": "silent"},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = instance.Close() })
	return instance.Instance
}

func TestARunningCoreAnswersWhileAnyEntranceDoes(t *testing.T) {
	servingPage(t, http.StatusNoContent, 0)
	instance := runningCore(t)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	if _, err := AskRunning(ctx, instance, []string{"silent", "open"}); err != nil {
		t.Errorf("a balancer with one live entrance answered %v", err)
	}
}

func TestARunningCoreWithOnlySilentEntrancesIsNoAnswer(t *testing.T) {
	servingPage(t, http.StatusNoContent, 0)
	instance := runningCore(t)
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()

	if _, err := AskRunning(ctx, instance, []string{"silent"}); !errors.Is(err, ErrNoAnswer) {
		t.Errorf("error = %v, want %v", err, ErrNoAnswer)
	}
	if _, err := AskRunning(ctx, instance, nil); !errors.Is(err, ErrInvalidDocument) {
		t.Errorf("no tags answered %v, want %v", err, ErrInvalidDocument)
	}
}

func TestACancelledProbeEndsBeforeItsTimeout(t *testing.T) {
	servingPage(t, http.StatusNoContent, 5*time.Second)
	ctx, cancel := context.WithCancel(context.Background())
	time.AfterFunc(300*time.Millisecond, cancel)

	started := time.Now()
	_, failures := ProbeAll(ctx, [][]byte{[]byte(directDocument), []byte(silentDocument)}, 20*time.Second, 1, "")

	if waited := time.Since(started); waited > 3*time.Second {
		t.Errorf("the probe went on %v past its cancel", waited)
	}
	for index, err := range failures {
		if !errors.Is(err, ErrNoAnswer) {
			t.Errorf("document %d answered %v, want %v", index, err, ErrNoAnswer)
		}
	}
}

func TestAProbeCancelledBeforeItStartsAsksNothing(t *testing.T) {
	connections, _ := servingPage(t, http.StatusNoContent, 0)
	ctx, cancel := context.WithCancel(context.Background())
	cancel()

	_, failures := ProbeAll(ctx, [][]byte{[]byte(directDocument)}, 10*time.Second, 0, "")

	if !errors.Is(failures[0], ErrNoAnswer) {
		t.Errorf("answered %v, want %v", failures[0], ErrNoAnswer)
	}
	if connections.Load() != 0 {
		t.Errorf("%d connections, want none", connections.Load())
	}
}
