package xrayprobe

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"testing"
	"time"
)

func TestSilenceSaysWhyEachPageWentUnanswered(t *testing.T) {
	stalled, _, _ := loopbackPage(t, http.StatusNoContent, 5*time.Second)
	failing, _, _ := loopbackPage(t, http.StatusBadGateway, 0)
	askingPages(t, stalled, failing)

	_, err := probeOne(t, time.Second, directDocument)

	if got := Silence(err); got != "address=timeout address=status" {
		t.Errorf("Silence = %q, want the stalled page timed out and the other answered an error", got)
	}
}

// The loopback certificate covers its address and not `localhost`.
func TestSilenceTellsAPageReachedByNameFromOneReachedByAddress(t *testing.T) {
	answering, _, _ := loopbackPage(t, http.StatusNoContent, 0)
	named := answering
	named.host = "localhost"
	askingPages(t, named)

	_, err := probeOne(t, 3*time.Second, directDocument)

	if got := Silence(err); got != "name=tls" {
		t.Errorf("Silence = %q, want the named page refused by its certificate", got)
	}
}

func TestSilenceOfAnEntranceThatHangsUpIsClosed(t *testing.T) {
	servingPage(t, http.StatusNoContent, 0)

	_, err := probeOne(t, 3*time.Second, silentDocument)

	if got := Silence(err); got != "address=closed" {
		t.Errorf("Silence = %q, want the connection closed", got)
	}
}

func TestSilenceNamesNoServer(t *testing.T) {
	err := noAnswer(context.Background(), errors.New("dial tcp 203.0.113.7:443: connection refused"))

	if got := Silence(err); got != "other" || strings.Contains(got, "203.0.113.7") {
		t.Errorf("Silence = %q, want a word and no address", got)
	}
}
