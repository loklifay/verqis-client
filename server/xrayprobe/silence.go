package xrayprobe

import (
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"strings"
	"syscall"

	xnet "github.com/xtls/xray-core/common/net"
)

// errErrorPage is a page that came back through the entrance with an error
// status: the exit was reached, but led nowhere.
var errErrorPage = errors.New("the page answered")

// silence is an entrance none of whose pages answered, each failure in the
// place of its page.
type silence struct {
	pages    []page
	failures []error
}

func (s silence) Error() string { return errors.Join(s.failures...).Error() }

func (s silence) Unwrap() []error { return s.failures }

// noAnswer is [err] as [ErrNoAnswer], or the end of [ctx] where that came
// first: a connection closed at the deadline reads as closed otherwise.
func noAnswer(ctx context.Context, err error) error {
	if ended := ctx.Err(); ended != nil {
		return fmt.Errorf("%w: %w", ErrNoAnswer, ended)
	}
	return fmt.Errorf("%w: %w", ErrNoAnswer, err)
}

// Silence says why a probe got no answer in words a log may carry, page by
// page as `name=timeout address=closed`: the error's own text names servers.
func Silence(err error) string {
	var pages silence
	if !errors.As(err, &pages) {
		return silenceKind(err)
	}
	words := make([]string, len(pages.failures))
	for index, failure := range pages.failures {
		reached := "name"
		if xnet.ParseAddress(pages.pages[index].host).Family().IsIP() {
			reached = "address"
		}
		words[index] = reached + "=" + silenceKind(failure)
	}
	return strings.Join(words, " ")
}

// silenceKind is one of timeout, cancelled, status, tls, closed and other.
func silenceKind(err error) string {
	var alert tls.AlertError
	var record tls.RecordHeaderError
	var certificate *tls.CertificateVerificationError
	switch {
	case errors.Is(err, context.DeadlineExceeded), errors.Is(err, os.ErrDeadlineExceeded):
		return "timeout"
	case errors.Is(err, context.Canceled):
		return "cancelled"
	case errors.Is(err, errErrorPage):
		return "status"
	case errors.As(err, &alert), errors.As(err, &record), errors.As(err, &certificate):
		return "tls"
	case errors.Is(err, io.EOF), errors.Is(err, io.ErrUnexpectedEOF), errors.Is(err, io.ErrClosedPipe),
		errors.Is(err, net.ErrClosed), errors.Is(err, syscall.ECONNRESET):
		return "closed"
	default:
		return "other"
	}
}
