// Package xrayprobe asks XRay entrances for a page through the core, as a
// client that shows a ping does. The Android probe process and the Windows
// service both measure by it, so the two read one entrance alike.
package xrayprobe

import (
	"bufio"
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"sync"
	"time"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/core"
	"verqis.local/dpiprobe"
)

var (
	// ErrNoAnswer is an entrance that got no page back: it refused, the exit
	// could not reach the page, or the time ran out.
	ErrNoAnswer = errors.New("nothing answered through the core")

	// ErrFrozen is an entrance whose connection stalled or was cut inside an
	// answer: what a filter counting the bytes of a connection to a foreign
	// host does past 16-24 KB, while the handshake and a short page still pass.
	ErrFrozen = errors.New("the entrance froze past the first kilobytes")

	// ErrInvalidDocument is a document with no outbound to ask.
	ErrInvalidDocument = errors.New("no entrance to ask in the document")

	// ErrStartFailed is a core that refused the document.
	ErrStartFailed = errors.New("the core did not start")
)

// page is what an entrance is asked for: any exit reaches it, and it answers
// with next to no body.
type page struct {
	host  string
	port  int
	path  string
	roots *x509.CertPool
}

// probePages are asked together, and the first answer is the figure. Some exits stall
// a connection that hands them a name, so one page is reached by an address its certificate covers.
var probePages = []page{
	{host: "www.gstatic.com", port: 443, path: "/generate_204"},
	{host: "1.1.1.1", port: 443, path: "/cdn-cgi/trace"},
}

// freezePort and freezeRoots are what a freeze question dials and trusts, a
// test points them at a page of its own.
var (
	freezePort  = 443
	freezeRoots *x509.CertPool
)

const (
	// Entrances asked together when the caller names no number, each is a connection and a handshake.
	asksAtOnce     = 32
	mostAsksAtOnce = 128

	// Cores raised together once one shared core was refused, each is a whole instance.
	coresApart = 8
)

// ProbeAll asks each document's first outbound under its own [timeout],
// [atOnce] together, and answers in their order, a failed one as its error. Every entrance is an outbound of
// one core, so a hundred servers cost one core. A [freezeHost] is asked past the freeze threshold.
func ProbeAll(
	ctx context.Context,
	documents [][]byte,
	timeout time.Duration,
	atOnce int,
	freezeHost string,
) ([]time.Duration, []error) {
	elapsed := make([]time.Duration, len(documents))
	merged, tags, failures := merge(documents)
	if merged == nil {
		return elapsed, failures
	}
	if err := ctx.Err(); err != nil {
		for index := range failures {
			if failures[index] == nil {
				failures[index] = fmt.Errorf("%w: %v", ErrNoAnswer, err)
			}
		}
		return elapsed, failures
	}
	instance, err := start(merged)
	if err != nil {
		// One outbound the core refuses would leave every other unasked.
		apart(ctx, documents, elapsed, failures, timeout, freezeHost)
		return elapsed, failures
	}
	defer instance.Close()

	eachUnanswered(ctx, failures, asksAtOnceFor(atOnce), func(index int) {
		one, cancel := context.WithTimeout(ctx, timeout)
		defer cancel()
		elapsed[index], failures[index] = ask(one, instance.Instance, tags[index], freezeHost)
	})
	return elapsed, failures
}

// AskRunning asks the page through each of [tags] of a core already carrying a
// session, together, and answers the first that gets it back: a session behind
// a balancer is alive while any of its entrances is.
func AskRunning(ctx context.Context, instance *core.Instance, tags []string) (time.Duration, error) {
	if len(tags) == 0 {
		return 0, fmt.Errorf("%w: no outbound named", ErrInvalidDocument)
	}
	elapsed, failures := firstAnswer(ctx, len(tags), func(ctx context.Context, index int) (time.Duration, error) {
		return askPage(ctx, instance, tags[index])
	})
	if failures != nil {
		return 0, errors.Join(failures...)
	}
	return elapsed, nil
}

// firstAnswer runs [ask] for each of [count] together and answers the first
// that succeeds, cancelling the rest, or else every failure in its place.
func firstAnswer(
	ctx context.Context,
	count int,
	ask func(ctx context.Context, index int) (time.Duration, error),
) (time.Duration, []error) {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	type answer struct {
		index   int
		elapsed time.Duration
		err     error
	}
	answers := make(chan answer, count)
	for index := range count {
		go func() {
			elapsed, err := ask(ctx, index)
			answers <- answer{index, elapsed, err}
		}()
	}
	failures := make([]error, count)
	for range count {
		got := <-answers
		if got.err == nil {
			return got.elapsed, nil
		}
		failures[got.index] = got.err
	}
	return 0, failures
}

// apart asks each document still unanswered on a core of its own.
func apart(
	ctx context.Context,
	documents [][]byte,
	elapsed []time.Duration,
	failures []error,
	timeout time.Duration,
	freezeHost string,
) {
	eachUnanswered(ctx, failures, coresApart, func(index int) {
		merged, tags, refused := merge([][]byte{documents[index]})
		if refused[0] != nil {
			failures[index] = refused[0]
			return
		}
		instance, err := start(merged)
		if err != nil {
			failures[index] = err
			return
		}
		defer instance.Close()
		one, cancel := context.WithTimeout(ctx, timeout)
		defer cancel()
		elapsed[index], failures[index] = ask(one, instance.Instance, tags[0], freezeHost)
	})
}

// eachUnanswered runs [probe] for every index without a failure yet, [atOnce]
// together. One still waiting for its turn when [ctx] ends fails unasked.
func eachUnanswered(ctx context.Context, failures []error, atOnce int, probe func(index int)) {
	slots := make(chan struct{}, atOnce)
	var waiting sync.WaitGroup
	for index := range failures {
		if failures[index] != nil {
			continue
		}
		waiting.Add(1)
		go func() {
			defer waiting.Done()
			select {
			case slots <- struct{}{}:
				defer func() { <-slots }()
			case <-ctx.Done():
			}
			// A select picks at random among the ready, so a slot free at the end comes here too.
			if err := ctx.Err(); err != nil {
				failures[index] = fmt.Errorf("%w: %v", ErrNoAnswer, err)
				return
			}
			probe(index)
		}()
	}
	waiting.Wait()
}

func asksAtOnceFor(asked int) int {
	if asked < 1 {
		return asksAtOnce
	}
	return min(asked, mostAsksAtOnce)
}

// Raised, where set, is told each core a probe raises with the document it was
// raised from, and answers what to call once that core is closed.
var Raised func(instance *core.Instance, document []byte) (closed func())

// raisedCore closes with what [Raised] answered for it.
type raisedCore struct {
	*core.Instance
	closed func()
}

func (r raisedCore) Close() error {
	err := r.Instance.Close()
	if r.closed != nil {
		r.closed()
	}
	return err
}

func start(document map[string]any) (raisedCore, error) {
	encoded, err := json.Marshal(document)
	if err != nil {
		return raisedCore{}, fmt.Errorf("%w: %v", ErrInvalidDocument, err)
	}
	instance, err := core.StartInstance("json", encoded)
	if err != nil {
		return raisedCore{}, fmt.Errorf("%w: %v", ErrStartFailed, err)
	}
	raised := raisedCore{Instance: instance}
	if Raised != nil {
		raised.closed = Raised(instance, encoded)
	}
	return raised, nil
}

func ask(ctx context.Context, instance *core.Instance, tag, freezeHost string) (time.Duration, error) {
	if freezeHost != "" {
		return askPastFreeze(ctx, instance, tag, freezeHost)
	}
	return askPage(ctx, instance, tag)
}

// dial reaches [host] through the outbound [tag] alone, past any routing.
func dial(ctx context.Context, instance *core.Instance, tag, host string, port int) (net.Conn, error) {
	return core.Dial(session.SetForcedOutboundTagToContext(ctx, tag), instance,
		xnet.TCPDestination(xnet.ParseAddress(host), xnet.Port(port)))
}

func askPage(ctx context.Context, instance *core.Instance, tag string) (time.Duration, error) {
	pages := probePages
	elapsed, failures := firstAnswer(ctx, len(pages), func(ctx context.Context, index int) (time.Duration, error) {
		return askPageAt(ctx, instance, tag, pages[index])
	})
	if failures != nil {
		return 0, silence{pages: pages, failures: failures}
	}
	return elapsed, nil
}

// askPageAt opens one TLS connection to [page] and asks twice. The better
// answer is the figure, which is the second as a rule: the round trip through
// an entrance already open, as a client that shows a ping reads it.
func askPageAt(ctx context.Context, instance *core.Instance, tag string, page page) (time.Duration, error) {
	connection, err := dial(ctx, instance, tag, page.host, page.port)
	if err != nil {
		return 0, noAnswer(ctx, err)
	}
	// The core's connection has no deadlines, closing it ends a waiting read.
	stop := context.AfterFunc(ctx, func() { _ = connection.Close() })
	defer stop()
	client := tls.Client(connection, &tls.Config{
		ServerName: page.host,
		RootCAs:    page.roots,
		NextProtos: []string{"http/1.1"},
	})
	defer client.Close()

	reader := bufio.NewReader(client)
	best := time.Duration(-1)
	for range 2 {
		elapsed, err := askOnce(client, reader, page.host, page.path)
		if err != nil {
			if best >= 0 {
				return best, nil
			}
			return 0, noAnswer(ctx, err)
		}
		if best < 0 || elapsed < best {
			best = elapsed
		}
	}
	return best, nil
}

// askPastFreeze sends a request padded past the freeze threshold to [host]
// and reads the answer as the DPI probe does. A failed handshake through the entrance
// is [ErrNoAnswer], not a freeze.
func askPastFreeze(ctx context.Context, instance *core.Instance, tag, host string) (time.Duration, error) {
	started := time.Now()
	connection, err := dial(ctx, instance, tag, host, freezePort)
	if err != nil {
		return 0, fmt.Errorf("%w: %v", ErrNoAnswer, err)
	}
	timed := dpiprobe.Deadlined(connection)
	stop := context.AfterFunc(ctx, func() { _ = timed.Close() })
	defer stop()
	client := tls.Client(timed, &tls.Config{
		ServerName: host,
		RootCAs:    freezeRoots,
		NextProtos: []string{"http/1.1"},
	})
	defer client.Close()
	if err := client.HandshakeContext(ctx); err != nil {
		return 0, fmt.Errorf("%w: %v", ErrNoAnswer, err)
	}
	switch _, err := dpiprobe.ReadPastFreeze(ctx, client, host); {
	case err == nil:
		return time.Since(started), nil
	case errors.Is(err, dpiprobe.ErrFrozen), errors.Is(err, dpiprobe.ErrCutShort):
		return 0, fmt.Errorf("%w: %v", ErrFrozen, err)
	default:
		return 0, fmt.Errorf("%w: %v", ErrNoAnswer, err)
	}
}

// askOnce times one request on a connection kept open for the next. The first
// also carries the TLS handshake.
func askOnce(client io.Writer, reader *bufio.Reader, host, path string) (time.Duration, error) {
	started := time.Now()
	request := "GET " + path + " HTTP/1.1\r\nHost: " + host + "\r\n" +
		"User-Agent: Mozilla/5.0\r\nAccept: */*\r\nConnection: keep-alive\r\n\r\n"
	if _, err := io.WriteString(client, request); err != nil {
		return 0, err
	}
	response, err := http.ReadResponse(reader, nil)
	if err != nil {
		return 0, err
	}
	_, err = io.Copy(io.Discard, response.Body)
	_ = response.Body.Close()
	if err != nil {
		return 0, err
	}
	elapsed := time.Since(started)
	// An exit's error page came back through the entrance, but says it leads nowhere.
	if response.StatusCode >= 400 {
		return 0, fmt.Errorf("%w %d", errErrorPage, response.StatusCode)
	}
	return elapsed, nil
}
