package wgextras

import (
	"testing"
	"testing/synctest"
	"time"
)

func TestCoverEchoHearsAReplyReadWhileItWasSent(t *testing.T) {
	var echo CoverEcho

	answered := echo.Await(func() (uint16, bool) {
		echo.Deliver(7)
		return 7, true
	}, time.Second, nil)

	if !answered {
		t.Fatal("a reply that came back inside the send was lost")
	}
}

func TestCoverEchoWaitsPastAnotherSequence(t *testing.T) {
	var echo CoverEcho

	answered := echo.Await(func() (uint16, bool) {
		echo.Deliver(6)
		go echo.Deliver(7)
		return 7, true
	}, time.Second, nil)

	if !answered {
		t.Fatal("a stale reply ended the wait for the right one")
	}
}

func TestCoverEchoIsNotAnsweredWhenNothingWasSent(t *testing.T) {
	var echo CoverEcho

	answered := echo.Await(func() (uint16, bool) {
		echo.Deliver(7)
		return 7, false
	}, time.Second, nil)

	if answered {
		t.Fatal("a probe that never went out was answered")
	}
}

func TestCoverEchoGivesUpAtItsDeadline(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var echo CoverEcho

		started := time.Now()
		answered := echo.Await(func() (uint16, bool) {
			echo.Deliver(6)
			return 7, true
		}, 20*time.Millisecond, nil)

		if answered {
			t.Fatal("another sequence answered the probe")
		}
		if waited := time.Since(started); waited != 20*time.Millisecond {
			t.Errorf("the deadline of 20ms took %v", waited)
		}
	})
}

func TestCoverEchoStopsWaitingWhenTheSessionCloses(t *testing.T) {
	var echo CoverEcho
	closed := make(chan struct{})
	close(closed)

	answered := echo.Await(func() (uint16, bool) { return 7, true }, time.Minute, closed)

	if answered {
		t.Fatal("a closed session was answered")
	}
}

func TestCoverEchoDropsWhatNobodyWaitsFor(t *testing.T) {
	var echo CoverEcho
	echo.Deliver(7)

	answered := echo.Await(func() (uint16, bool) { return 7, true }, 20*time.Millisecond, nil)

	if answered {
		t.Fatal("a reply from before the probe answered it")
	}
}
