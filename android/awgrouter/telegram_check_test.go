package awgrouter

import (
	"context"
	"errors"
	"net/netip"
	"testing"
	"time"
)

// A check the platform lets go of ends at once, with its lookups and dials called off.
func TestStoppingTheProbeEndsATelegramCheck(t *testing.T) {
	probe := NewStrategyProbe(nil, nil)
	asking := make(chan struct{}, 64)
	probe.resolve = func(ctx context.Context, _ int64, _ string) ([]netip.Addr, error) {
		asking <- struct{}{}
		<-ctx.Done()
		return nil, ctx.Err()
	}
	run, err := probe.Begin(0, TelegramCheckMillis)
	if err != nil {
		t.Fatal(err)
	}

	answered := make(chan error, 1)
	go func() {
		_, err := probe.CheckTelegram(run, `{"fronting": ["example.test"]}`)
		answered <- err
	}()
	<-asking
	probe.Stop()

	select {
	case err := <-answered:
		if !errors.Is(err, errCheckEnded) {
			t.Errorf("err = %v, want the check ended", err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("the check outlived the probe that ran it")
	}
}

func TestATelegramCheckOfARunThatEndedAsksNothing(t *testing.T) {
	probe := NewStrategyProbe(nil, nil)
	probe.resolve = func(context.Context, int64, string) ([]netip.Addr, error) {
		t.Error("a check of an ended run asked a name")
		return nil, errors.New("not asked")
	}
	run, err := probe.Begin(0, TelegramCheckMillis)
	if err != nil {
		t.Fatal(err)
	}
	probe.End(run)

	if _, err := probe.CheckTelegram(run, `{"fronting": ["example.test"]}`); !errors.Is(err, errCheckEnded) {
		t.Errorf("err = %v, want the check ended", err)
	}
}
