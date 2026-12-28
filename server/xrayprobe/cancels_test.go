package xrayprobe

import (
	"testing"
)

func TestACancelBeforeTheStartEndsTheProbeAtOnce(t *testing.T) {
	var cancels Cancels
	id := cancels.Open()

	cancels.Cancel(id)
	ctx, done := cancels.Start(id)
	defer done()

	if ctx.Err() == nil {
		t.Error("the probe runs under a live context")
	}
	if held := cancels.held(); held != 0 {
		t.Errorf("%d numbers held, want none", held)
	}
}

func TestACancelEndsARunningProbe(t *testing.T) {
	var cancels Cancels
	id := cancels.Open()
	ctx, done := cancels.Start(id)
	defer done()

	cancels.Cancel(id)

	if ctx.Err() == nil {
		t.Error("the probe still runs")
	}
}

func TestAProbeOverLeavesNothingForALateCancel(t *testing.T) {
	var cancels Cancels
	id := cancels.Open()
	ctx, done := cancels.Start(id)

	done()
	cancels.Cancel(id)

	if ctx.Err() == nil {
		t.Error("the context of a finished probe was left alive")
	}
	if held := cancels.held(); held != 0 {
		t.Errorf("%d numbers held, want none", held)
	}
}

func TestANumberStartsOnceAndOnlyWhenOpened(t *testing.T) {
	var cancels Cancels
	id := cancels.Open()
	_, done := cancels.Start(id)
	defer done()

	again, _ := cancels.Start(id)
	unknown, _ := cancels.Start(id + 1)

	if again.Err() == nil || unknown.Err() == nil {
		t.Error("a number started twice or never opened got a live context")
	}
}

func TestANumberOpenedAndNeverStartedIsForgottenByItsCancel(t *testing.T) {
	var cancels Cancels
	first, second := cancels.Open(), cancels.Open()

	cancels.Cancel(first)
	cancels.Cancel(second)

	if first == second {
		t.Errorf("two probes share the number %d", first)
	}
	if held := cancels.held(); held != 0 {
		t.Errorf("%d numbers held, want none", held)
	}
}
