package awgrouter

import (
	"context"
	"encoding/json"
	"errors"
	"net"
	"net/netip"
	"slices"
	"strings"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"verqis-awg-router/direct"
	"verqis.local/dpi"
	"verqis.local/dpiprobe"
)

func TestEveryCandidateComesBackInTheOrderItWasGiven(t *testing.T) {
	probe := NewStrategyProbe(nil, nil)

	// A name nothing answers on, so every candidate fails.
	answer, err := probe.Run(
		begin(t, probe, 0),
		"invalid.invalid",
		`[{}, {"tls": {"split": ["midsld"]}}, {"tls": {"split": ["1"]}}]`,
		300,
		false,
		wholeRun,
	)
	if err != nil {
		t.Fatalf("the search refused to run: %v", err)
	}

	var parsed probeAnswer
	if err := json.Unmarshal([]byte(answer), &parsed); err != nil {
		t.Fatalf("the answer is not readable: %v", err)
	}
	if len(parsed.Results) != 3 {
		t.Fatalf("results = %d, want 3", len(parsed.Results))
	}
	for index, result := range parsed.Results {
		if result.Index != index {
			t.Errorf("result %d carries index %d", index, result.Index)
		}
		if result.OK {
			t.Errorf("candidate %d was answered by a name nothing answers on", index)
		}
		if result.Error == "" {
			t.Errorf("candidate %d failed without saying why", index)
		}
	}
}

func TestASearchRefusesACandidateItCannotRead(t *testing.T) {
	probe := NewStrategyProbe(nil, nil)

	for name, candidates := range map[string]string{
		"a document that is not a strategy": `[{"tls": {"split": 5}}]`,
		"a position the router refuses":     `[{"tls": {"split": ["tld"]}}]`,
		"a list that is not a list":         `{"tls": {}}`,
		"nothing at all":                    `[]`,
	} {
		t.Run(name, func(t *testing.T) {
			if _, err := probe.Run(begin(t, probe, 0), "example.com", candidates, 100, false, wholeRun); err == nil {
				t.Error("the search was expected to refuse")
			}
		})
	}
}

func TestASearchNeedsANameAndTime(t *testing.T) {
	probe := NewStrategyProbe(nil, nil)

	run := begin(t, probe, 0)

	if _, err := probe.Run(run, "", `[{}]`, 100, false, wholeRun); err == nil {
		t.Error("a search without a name was expected to refuse")
	}
	if _, err := probe.Run(run, "example.com", `[{}]`, 0, false, wholeRun); err == nil {
		t.Error("a search without a timeout was expected to refuse")
	}
	if _, err := probe.Run(run, "example.com", `[{}]`, 100, false, 0); err == nil {
		t.Error("a call without a budget was expected to refuse")
	}
	if _, err := probe.Begin(0, 0); err == nil {
		t.Error("a search without a budget was expected to refuse")
	}
}

func TestAStoppedSearchAnswersWithWhatItHadTried(t *testing.T) {
	probe := NewStrategyProbe(nil, nil)
	run := begin(t, probe, 0)

	go func() {
		for probe.walking() == 0 {
		}
		probe.Stop()
	}()

	answer, err := probe.Run(
		run,
		"invalid.invalid",
		`[{}, {"tls": {"split": ["midsld"]}}, {"tls": {"split": ["2"]}}]`,
		2000,
		false,
		wholeRun,
	)
	if err != nil {
		t.Fatalf("a stopped search answered with an error: %v", err)
	}
	var parsed probeAnswer
	if err := json.Unmarshal([]byte(answer), &parsed); err != nil {
		t.Fatalf("the answer is not readable: %v", err)
	}
	if len(parsed.Results) > 3 {
		t.Errorf("results = %d, want at most 3", len(parsed.Results))
	}
	if probe.walking() != 0 {
		t.Error("the search is still running after it answered")
	}
}

func TestASecondSearchOfTheSameNameIsRefusedWhileOneIsWalking(t *testing.T) {
	probe := NewStrategyProbe(nil, nil)
	run := begin(t, probe, 0)

	done := make(chan struct{})
	go func() {
		defer close(done)
		_, _ = probe.Run(run, "invalid.invalid", `[{}, {}, {}]`, 1500, false, wholeRun)
	}()
	for probe.walking() == 0 {
	}

	_, err := probe.Run(run, "INVALID.invalid", `[{}]`, 100, false, wholeRun)
	probe.Stop()
	<-done

	if err == nil || !strings.Contains(err.Error(), "already running") {
		t.Errorf("the second search answered with %v", err)
	}
}

func TestSearchesOfDifferentNamesRunBesideEachOther(t *testing.T) {
	probe := NewStrategyProbe(nil, nil)
	run := begin(t, probe, 0)

	done := make(chan struct{})
	go func() {
		defer close(done)
		_, _ = probe.Run(run, "first.invalid", `[{}, {}, {}]`, 1500, false, wholeRun)
	}()
	for probe.walking() == 0 {
	}

	_, err := probe.Run(run, "second.invalid", `[{}]`, 100, false, wholeRun)
	probe.Stop()
	<-done

	if err != nil {
		t.Errorf("a search of another name was refused: %v", err)
	}
	if probe.walking() != 0 {
		t.Error("a search is still running after both answered")
	}
}

func (p *StrategyProbe) walking() int {
	p.mutex.Lock()
	defer p.mutex.Unlock()
	return len(p.names)
}

// begin starts a run of a minute, ended with the test.
func begin(t *testing.T, probe *StrategyProbe, network int64) int64 {
	t.Helper()
	run, err := probe.Begin(network, 60_000)
	if err != nil {
		t.Fatalf("the search would not begin: %v", err)
	}
	t.Cleanup(func() { probe.End(run) })
	return run
}

// wholeRun is the budget of a call that only its run ends.
const wholeRun = 60_000

// loopbackIsReal lets a closed port of this machine stand for a site.
func loopbackIsReal([]netip.Addr) bool { return false }

func TestANameAnsweredOnlyWithReservedAddressesIsSpoofed(t *testing.T) {
	probe, attempts := scripted(t, func(context.Context, netip.Addr, dpi.Strategy) (bool, error) {
		return true, nil
	}, "0.0.0.0")

	answer, err := probe.Run(begin(t, probe, 0), "blocked.example", `[{}, {"tls": {"split": ["midsld"]}}]`, 300, false, wholeRun)
	if err != nil {
		t.Fatalf("the search refused to run: %v", err)
	}
	var parsed probeAnswer
	if err := json.Unmarshal([]byte(answer), &parsed); err != nil {
		t.Fatal(err)
	}
	for _, result := range parsed.Results {
		if result.OK || !result.Unreachable || !result.Spoofed {
			t.Errorf("result %+v, want the name told as answered with reserved addresses", result)
		}
	}
	if attempts.Load() != 0 {
		t.Errorf("%d handshakes went to a reserved address", attempts.Load())
	}
}

func TestANameOutOfReachFailsEveryCandidateAlike(t *testing.T) {
	probe := NewStrategyProbe(nil, nil)
	probe.resolve = func(context.Context, int64, string) ([]netip.Addr, error) {
		return []netip.Addr{netip.MustParseAddr("2001:db8::1")}, nil
	}
	probe.families = func(*direct.Dialer) (bool, bool) { return true, false }

	answer, err := probe.Run(begin(t, probe, 0), "v6only.example", `[{}, {"tls": {"split": ["midsld"]}}]`, 300, false, wholeRun)
	if err != nil {
		t.Fatalf("the search refused to run: %v", err)
	}
	var parsed probeAnswer
	if err := json.Unmarshal([]byte(answer), &parsed); err != nil {
		t.Fatal(err)
	}
	if len(parsed.Results) != 2 || parsed.Results[0].OK || parsed.Results[0].Error != parsed.Results[1].Error {
		t.Errorf("results = %+v, want both failing alike", parsed.Results)
	}
	for _, result := range parsed.Results {
		if !result.Unreachable {
			t.Errorf("result %+v blames the candidate for the name", result)
		}
	}
}

func TestAQUICProbeNeedsANameAndTime(t *testing.T) {
	probe := NewStrategyProbe(nil, nil)
	run := begin(t, probe, 0)
	if _, err := probe.TryQUIC(run, "", 300); err == nil {
		t.Error("a probe without a name ran")
	}
	if _, err := probe.TryQUIC(run, "example.com", 0); err == nil {
		t.Error("a probe without time ran")
	}
}

func TestAQUICProbeOfANameOutOfReachSaysWhy(t *testing.T) {
	probe := NewStrategyProbe(nil, nil)
	probe.resolve = func(context.Context, int64, string) ([]netip.Addr, error) {
		return []netip.Addr{netip.MustParseAddr("2001:db8::1")}, nil
	}
	probe.families = func(*direct.Dialer) (bool, bool) { return true, false }

	answer, err := probe.TryQUIC(begin(t, probe, 0), "v6only.example", 300)
	if err != nil {
		t.Fatalf("the probe refused to run: %v", err)
	}
	var parsed quicResult
	if err := json.Unmarshal([]byte(answer), &parsed); err != nil {
		t.Fatal(err)
	}
	if parsed.OK || !strings.Contains(parsed.Error, "family") {
		t.Errorf("result = %+v, want a failure naming the family", parsed)
	}
}

// searchNetwork stands in for the network under the tunnel: it answers every
// name with [addresses] and records which network each call named. [moveAfter]
// sockets in, the device stands on network 9 instead.
type searchNetwork struct {
	addresses string
	current   int64
	moveAfter int

	asked []string
	named []int64
	bound int
}

func (n *searchNetwork) Current() int64 { return n.current }

func (n *searchNetwork) Protect(network int64, _ int32) bool {
	n.named = append(n.named, network)
	n.bound++
	if n.bound == n.moveAfter {
		n.current = 9
	}
	return true
}

func (n *searchNetwork) Cancel(int64) {}

func (n *searchNetwork) Resolve(network int64, name string, _ int64) (string, error) {
	n.named = append(n.named, network)
	n.asked = append(n.asked, name)
	return n.addresses, nil
}

func TestASearchRunsOnTheNetworkItWasGiven(t *testing.T) {
	network := &searchNetwork{addresses: "127.0.0.1\nfe80::1%wlan0\nnot an address\n", current: 7}
	probe := NewStrategyProbe(nil, network)
	probe.spoofed = loopbackIsReal

	answer, err := probe.Run(begin(t, probe, 7), "example.com", `[{}]`, 300, false, wholeRun)
	if err != nil {
		t.Fatalf("the search refused to run: %v", err)
	}
	var parsed probeAnswer
	if err := json.Unmarshal([]byte(answer), &parsed); err != nil {
		t.Fatal(err)
	}
	if len(parsed.Results) != 1 || parsed.Results[0].OK || !parsed.Results[0].Unreachable || parsed.Moved {
		t.Errorf("answer = %+v, want the closed port out of reach where the search began", parsed)
	}
	if len(network.asked) != 1 || network.asked[0] != "example.com" {
		t.Errorf("the network was asked %q", network.asked)
	}
	if network.bound < 2 {
		t.Errorf("%d sockets were tied to the network, want the family check's and the handshake's", network.bound)
	}
	for _, named := range network.named {
		if named != 7 {
			t.Errorf("a call named network %d, want 7", named)
		}
	}
}

func TestASearchThatOutlivesItsNetworkSaysItMoved(t *testing.T) {
	network := &searchNetwork{addresses: "127.0.0.1\n", current: 7, moveAfter: 3}
	probe := NewStrategyProbe(nil, network)
	probe.spoofed = loopbackIsReal

	answer, err := probe.Run(begin(t, probe, 7), "example.com", `[{}, {}, {}, {}]`, 300, false, wholeRun)
	if err != nil {
		t.Fatalf("the search refused to run: %v", err)
	}
	var parsed probeAnswer
	if err := json.Unmarshal([]byte(answer), &parsed); err != nil {
		t.Fatal(err)
	}
	if !parsed.Moved {
		t.Errorf("answer = %+v, want it to say the device moved", parsed)
	}
	if len(parsed.Results) >= 4 {
		t.Errorf("%d candidates were walked after the move", len(parsed.Results))
	}
	for _, named := range network.named {
		if named != 7 {
			t.Errorf("a call named network %d, want 7", named)
		}
	}
}

func TestAQUICProbeThatOutlivesItsNetworkSaysItMoved(t *testing.T) {
	network := &searchNetwork{addresses: "127.0.0.1\n", current: 7, moveAfter: 1}
	probe := NewStrategyProbe(nil, network)
	probe.spoofed = loopbackIsReal

	answer, err := probe.TryQUIC(begin(t, probe, 7), "example.com", 300)
	if err != nil {
		t.Fatalf("the probe refused to run: %v", err)
	}
	var parsed quicResult
	if err := json.Unmarshal([]byte(answer), &parsed); err != nil {
		t.Fatal(err)
	}
	if !parsed.Moved {
		t.Errorf("result = %+v, want it to say the device moved", parsed)
	}
}

func TestOnlyAConnectionMadeCountsAgainstTheCandidate(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("no listener: %v", err)
	}
	open := listener.Addr().String()
	go func() {
		for {
			connection, err := listener.Accept()
			if err != nil {
				return
			}
			_ = connection.Close()
		}
	}()
	closed, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("no listener: %v", err)
	}
	shut := closed.Addr().String()
	_ = closed.Close()
	defer listener.Close()

	dialer := direct.NewDialer(nil)
	for _, attempt := range []struct {
		address string
		want    bool
	}{{open, true}, {shut, false}} {
		var socket probeSocket
		connection, _ := segmentedDial(context.Background(), dialer, dpi.Strategy{}, &socket)(context.Background(), "tcp", attempt.address)
		if connection != nil {
			_ = connection.Close()
		}
		if socket.connected != attempt.want {
			t.Errorf("%s: connected = %v, want %v", attempt.address, socket.connected, attempt.want)
		}
	}
}

func TestTheEndOfARunClosesOnlyTheSocketsStillHeld(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("no listener: %v", err)
	}
	defer listener.Close()
	go func() {
		for {
			connection, err := listener.Accept()
			if err != nil {
				return
			}
			defer connection.Close()
		}
	}()
	run, cancel := context.WithCancel(context.Background())
	defer cancel()
	dialer := direct.NewDialer(nil)
	open := func(socket *probeSocket) net.Conn {
		connection, err := segmentedDial(run, dialer, dpi.Strategy{}, socket)(context.Background(), "tcp", listener.Addr().String())
		if err != nil {
			t.Fatalf("the probe did not connect: %v", err)
		}
		t.Cleanup(func() { _ = connection.Close() })
		return connection
	}
	finished := make([]net.Conn, 3)
	for index := range finished {
		var socket probeSocket
		finished[index] = open(&socket)
		socket.release()
	}
	var reading probeSocket
	held := open(&reading)
	interrupted := make(chan error, 1)
	go func() {
		_, err := held.Read(make([]byte, 1))
		interrupted <- err
	}()

	cancel()
	select {
	case err := <-interrupted:
		if !errors.Is(err, net.ErrClosed) {
			t.Errorf("the read ended with %v, want the socket closed", err)
		}
	case <-time.After(time.Second):
		t.Fatal("the end of the run did not interrupt the read")
	}
	for index, connection := range finished {
		if _, err := connection.Write([]byte{0}); err != nil {
			t.Errorf("socket %d of a finished attempt was closed by the end of the run: %v", index, err)
		}
	}
}

// scripted stands in for the network: every name has addresses, and each attempt is answered by answer.
func scripted(
	t *testing.T,
	answer func(ctx context.Context, target netip.Addr, strategy dpi.Strategy) (connected bool, err error),
	addresses ...string,
) (*StrategyProbe, *atomic.Int32) {
	t.Helper()
	attempts := &atomic.Int32{}
	probe := NewStrategyProbe(nil, nil)
	probe.resolve = func(context.Context, int64, string) ([]netip.Addr, error) {
		parsed := make([]netip.Addr, 0, len(addresses))
		for _, address := range addresses {
			parsed = append(parsed, netip.MustParseAddr(address))
		}
		return parsed, nil
	}
	probe.families = func(*direct.Dialer) (bool, bool) { return true, true }
	probe.attempt = func(
		ctx, _ context.Context, _ *direct.Dialer, target netip.Addr, _ string, strategy dpi.Strategy,
	) (time.Duration, dpiprobe.Reply, bool, error) {
		attempts.Add(1)
		connected, err := answer(ctx, target, strategy)
		return time.Millisecond, dpiprobe.Reply{}, connected, err
	}
	return probe, attempts
}

// blackHole takes the connection and never answers on it.
func blackHole(ctx context.Context, _ netip.Addr, _ dpi.Strategy) (bool, error) {
	<-ctx.Done()
	return true, ctx.Err()
}

// reading reads what Run answered and may be called off the test's goroutine.
func reading(t *testing.T) func(string, error) probeAnswer {
	return func(answer string, err error) probeAnswer {
		var parsed probeAnswer
		if err != nil {
			t.Errorf("the search refused to run: %v", err)
		} else if err := json.Unmarshal([]byte(answer), &parsed); err != nil {
			t.Errorf("the answer is not readable: %v", err)
		}
		return parsed
	}
}

const tenCandidates = `[{}, {}, {}, {}, {}, {}, {}, {}, {}, {}]`

func TestSeveralBlackHolesEndAtTheBudget(t *testing.T) {
	probe, _ := scripted(t, blackHole, "203.0.113.1")
	run, err := probe.Begin(0, 500)
	if err != nil {
		t.Fatal(err)
	}
	defer probe.End(run)

	started := time.Now()
	answers := make(chan probeAnswer, 3)
	for _, name := range []string{"a.example", "b.example", "c.example"} {
		go func() {
			answer, err := probe.Run(run, name, tenCandidates, 200, true, wholeRun)
			answers <- reading(t)(answer, err)
		}()
	}
	for range 3 {
		answer := <-answers
		if !answer.Over {
			t.Errorf("answer %+v, want the run over", answer)
		}
		if len(answer.Results) > 2 {
			t.Errorf("%d candidates answered in a budget of two timeouts", len(answer.Results))
		}
		for _, result := range answer.Results {
			if result.OK || result.Unreachable {
				t.Errorf("result %+v, want a timeout of the candidate's own", result)
			}
		}
	}
	if elapsed := time.Since(started); elapsed > 2*time.Second {
		t.Errorf("the run went on %s past a budget of 500ms", elapsed)
	}

	answer := reading(t)(probe.Run(run, "d.example", `[{}]`, 200, true, wholeRun))
	if !answer.Over || len(answer.Results) != 0 {
		t.Errorf("answer %+v after the budget, want nothing tried", answer)
	}
}

func TestEndingARunMidwayStopsItAlone(t *testing.T) {
	probe, attempts := scripted(t, blackHole, "203.0.113.1")
	ended := begin(t, probe, 0)
	other := begin(t, probe, 0)

	answers := make(chan probeAnswer, 2)
	go func() {
		answers <- reading(t)(probe.Run(ended, "a.example", tenCandidates, 5_000, true, wholeRun))
	}()
	go func() {
		answers <- reading(t)(probe.Run(other, "b.example", tenCandidates, 5_000, true, wholeRun))
	}()
	for attempts.Load() < 2 {
		time.Sleep(time.Millisecond)
	}
	started := time.Now()
	probe.End(ended)

	select {
	case answer := <-answers:
		if !answer.Over || len(answer.Results) != 0 {
			t.Errorf("answer %+v, want the end and no candidate it cut", answer)
		}
	case <-time.After(time.Second):
		t.Fatal("the ended run did not come back")
	}
	if elapsed := time.Since(started); elapsed > time.Second {
		t.Errorf("the ended run took %s to come back", elapsed)
	}
	select {
	case answer := <-answers:
		t.Errorf("the other run came back with %+v when only one was ended", answer)
	case <-time.After(100 * time.Millisecond):
	}
	probe.End(other)
	<-answers
}

func TestASecondAddressFailingFailsTheConfirmation(t *testing.T) {
	second := netip.MustParseAddr("203.0.113.2")
	probe, _ := scripted(t, func(_ context.Context, target netip.Addr, _ dpi.Strategy) (bool, error) {
		if target == second {
			return true, errors.New("the connection froze mid-body")
		}
		return true, nil
	}, "203.0.113.1", "203.0.113.2")
	run := begin(t, probe, 0)

	quick := reading(t)(probe.Run(run, "edge.example", `[{"tls": {"split": ["1"]}}]`, 300, true, wholeRun))
	confirmed := reading(t)(probe.Run(run, "edge.example", `[{"tls": {"split": ["1"]}}]`, 300, false, wholeRun))

	if len(quick.Results) != 1 || !quick.Results[0].OK {
		t.Errorf("quick pass %+v, want answered on the first address", quick.Results)
	}
	if len(confirmed.Results) != 1 || confirmed.Results[0].OK || confirmed.Results[0].Unreachable {
		t.Fatalf("confirmation %+v, want the candidate failed", confirmed.Results)
	}
	if !strings.HasPrefix(confirmed.Results[0].Error, "IPv4: ") {
		t.Errorf("the failure reads %q", confirmed.Results[0].Error)
	}
}

func TestASearchBegunRightAfterOneWasEndedIsNotRefused(t *testing.T) {
	var answering atomic.Bool
	probe, attempts := scripted(t, func(ctx context.Context, target netip.Addr, strategy dpi.Strategy) (bool, error) {
		if answering.Load() {
			return true, nil
		}
		return blackHole(ctx, target, strategy)
	}, "203.0.113.1")
	first := begin(t, probe, 0)
	done := make(chan struct{})
	go func() {
		defer close(done)
		_, _ = probe.Run(first, "same.example", tenCandidates, 5_000, true, wholeRun)
	}()
	for attempts.Load() == 0 {
		time.Sleep(time.Millisecond)
	}

	probe.End(first)
	answering.Store(true)
	second := begin(t, probe, 0)
	answer := reading(t)(probe.Run(second, "same.example", `[{}]`, 300, true, wholeRun))
	<-done

	if len(answer.Results) != 1 || !answer.Results[0].OK || answer.Over {
		t.Errorf("answer %+v, want the new search measured", answer)
	}
}

// stalledNetwork answers every name, the first time only once release is closed.
// A cancel of that first lookup closes cancelled.
type stalledNetwork struct {
	asking    chan struct{}
	release   chan struct{}
	cancelled chan struct{}
	asks      atomic.Int32
	stalled   atomic.Int64
}

func (n *stalledNetwork) Current() int64 { return 7 }

func (n *stalledNetwork) Protect(int64, int32) bool { return true }

func (n *stalledNetwork) Resolve(_ int64, _ string, query int64) (string, error) {
	if n.asks.Add(1) == 1 {
		n.stalled.Store(query)
		close(n.asking)
		<-n.release
	}
	return "203.0.113.1\n", nil
}

func (n *stalledNetwork) Cancel(query int64) {
	if n.cancelled != nil && query == n.stalled.Load() {
		close(n.cancelled)
	}
}

func TestASearchEndedDuringASilentLookupLetsGoOfTheNameAtOnce(t *testing.T) {
	network := &stalledNetwork{asking: make(chan struct{}), release: make(chan struct{})}
	t.Cleanup(func() { close(network.release) })
	probe := NewStrategyProbe(nil, network)
	probe.families = func(*direct.Dialer) (bool, bool) { return true, true }
	probe.attempt = func(
		context.Context, context.Context, *direct.Dialer, netip.Addr, string, dpi.Strategy,
	) (time.Duration, dpiprobe.Reply, bool, error) {
		return time.Millisecond, dpiprobe.Reply{}, true, nil
	}
	first := begin(t, probe, 7)
	done := make(chan struct{})
	go func() {
		defer close(done)
		_, _ = probe.Run(first, "same.example", `[{}]`, 5_000, true, wholeRun)
	}()
	<-network.asking

	probe.End(first)
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("the ended search still waits for the resolver")
	}
	answer := reading(t)(probe.Run(begin(t, probe, 7), "same.example", `[{}]`, 300, true, wholeRun))

	if len(answer.Results) != 1 || !answer.Results[0].OK || answer.Over {
		t.Errorf("answer %+v, want the new search measured", answer)
	}
}

func TestASearchEndedDuringASilentLookupCallsItOff(t *testing.T) {
	network := &stalledNetwork{
		asking:    make(chan struct{}),
		release:   make(chan struct{}),
		cancelled: make(chan struct{}),
	}
	t.Cleanup(func() { close(network.release) })
	probe := NewStrategyProbe(nil, network)
	probe.families = func(*direct.Dialer) (bool, bool) { return true, true }
	run := begin(t, probe, 7)
	go func() { _, _ = probe.Run(run, "same.example", `[{}]`, 5_000, true, wholeRun) }()
	<-network.asking

	probe.End(run)

	select {
	case <-network.cancelled:
	case <-time.After(2 * time.Second):
		t.Fatal("the lookup of the ended search was not called off")
	}
}

func TestEveryPlatformLookupIsEndedOnce(t *testing.T) {
	slots := make(chan struct{}, 1)
	var ends atomic.Int32
	end := func() { ends.Add(1) }

	if _, err := askPlatform(context.Background(), slots, func() (string, error) { return "203.0.113.1\n", nil }, end); err != nil {
		t.Fatalf("the answered lookup failed: %v", err)
	}
	slots <- struct{}{}
	<-slots
	if ends.Load() != 1 {
		t.Errorf("an answered lookup was ended %d times, want once", ends.Load())
	}

	ends.Store(0)
	asking, release := make(chan struct{}), make(chan struct{})
	ctx, cancel := context.WithCancel(context.Background())
	go func() { <-asking; cancel() }()
	_, err := askPlatform(ctx, slots, func() (string, error) {
		close(asking)
		<-release
		return "203.0.113.1\n", nil
	}, end)
	if !errors.Is(err, context.Canceled) {
		t.Fatalf("err = %v, want the cancel", err)
	}
	if ends.Load() != 1 {
		t.Errorf("a lookup called off was ended %d times, want once", ends.Load())
	}
	close(release)
	slots <- struct{}{}
	<-slots
	if ends.Load() != 1 {
		t.Errorf("a lookup called off was ended %d times once it came back, want once", ends.Load())
	}
}

func TestAnAddressAPlainConnectionMissedCostsNoLaterCandidate(t *testing.T) {
	broken := netip.MustParseAddr("2001:db8::1")
	asked := &atomic.Int32{}
	probe, _ := scripted(t, func(_ context.Context, target netip.Addr, _ dpi.Strategy) (bool, error) {
		if target == broken {
			asked.Add(1)
			return false, errors.New("i/o timeout")
		}
		return true, nil
	}, "203.0.113.1", "2001:db8::1")
	run := begin(t, probe, 0)

	answer := reading(t)(probe.Run(run, "v6broken.example", `[{}, {"tls": {"split": ["1"]}}]`, 300, false, wholeRun))

	for _, result := range answer.Results {
		if !result.OK {
			t.Errorf("result %+v, want answered on the address reached", result)
		}
	}
	if asked.Load() != 1 {
		t.Errorf("the address no connection reached was asked %d times", asked.Load())
	}
}

// A box dropping a SYN with an unusual segment fails the candidate, not the name.
func TestACandidateMissingAConnectionTheControlMadeHasFailed(t *testing.T) {
	probe, _ := scripted(t, func(_ context.Context, _ netip.Addr, strategy dpi.Strategy) (bool, error) {
		if strategy.MaxSegment > 0 {
			return false, errors.New("i/o timeout")
		}
		return true, errors.New("connection reset by peer")
	}, "203.0.113.1")
	run := begin(t, probe, 0)

	answer := reading(t)(probe.Run(run, "mss.example", `[{}, {"maxSegment": 536}]`, 300, false, wholeRun))

	if len(answer.Results) != 2 {
		t.Fatalf("results %+v", answer.Results)
	}
	if answer.Results[0].Unreachable || answer.Results[1].Unreachable {
		t.Errorf("results %+v, want both failures the candidates' own", answer.Results)
	}
}

func TestANameNoConnectionReachesIsOutOfReachForTheRun(t *testing.T) {
	probe, attempts := scripted(t, func(context.Context, netip.Addr, dpi.Strategy) (bool, error) {
		return false, errors.New("connection refused")
	}, "203.0.113.1", "2001:db8::1")
	run := begin(t, probe, 0)

	answer := reading(t)(probe.Run(run, "gone.example", `[{}, {"tls": {"split": ["1"]}}]`, 300, false, wholeRun))
	later := reading(t)(probe.Run(run, "gone.example", `[{"tls": {"split": ["2"]}}]`, 300, true, wholeRun))

	for _, result := range append(answer.Results, later.Results...) {
		if result.OK || !result.Unreachable {
			t.Errorf("result %+v, want the name out of reach", result)
		}
	}
	if attempts.Load() != 2 {
		t.Errorf("%d attempts, want the control's two alone", attempts.Load())
	}
}

func TestALookupThatTimedOutIsAskedAgainWithinTheCall(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		probe, attempts := scripted(t, func(context.Context, netip.Addr, dpi.Strategy) (bool, error) {
			return true, nil
		})
		var networks []int64
		probe.resolve = func(ctx context.Context, network int64, _ string) ([]netip.Addr, error) {
			networks = append(networks, network)
			if len(networks) == 1 {
				<-ctx.Done()
				return nil, ctx.Err()
			}
			return []netip.Addr{netip.MustParseAddr("203.0.113.1")}, nil
		}

		answer := reading(t)(probe.Run(begin(t, probe, 7), "slow.example", `[{}]`, 10_000, true, wholeRun))

		if len(answer.Results) != 1 || !answer.Results[0].OK || attempts.Load() != 1 {
			t.Errorf("answer %+v after %d attempts, want the candidate measured", answer, attempts.Load())
		}
		if !slices.Equal(networks, []int64{7, 7}) {
			t.Errorf("asked on %v, want the run's network twice", networks)
		}
	})
}

func TestAFailingNameIsAskedAFewTimesWithinOneLimitAndNoMore(t *testing.T) {
	const limit = 10 * time.Second
	refused := func(err error) func(context.Context) error {
		return func(context.Context) error { return err }
	}
	silent := func(ctx context.Context) error {
		<-ctx.Done()
		return ctx.Err()
	}
	for _, tc := range []struct {
		name   string
		failed func(context.Context) error
		asked  int
	}{
		{"failing", refused(errors.New("the resolver failed: 1")), lookupsAtMost},
		{"silent", silent, lookupsAtMost},
		{"without an address", refused(errNoAddress), 1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				probe, _ := scripted(t, func(context.Context, netip.Addr, dpi.Strategy) (bool, error) {
					return true, nil
				})
				asked := 0
				probe.resolve = func(ctx context.Context, _ int64, _ string) ([]netip.Addr, error) {
					asked++
					return nil, tc.failed(ctx)
				}
				run := begin(t, probe, 0)
				started := time.Now()

				for range 2 {
					answer := reading(t)(probe.Run(run, "failing.example", `[{}]`, int32(limit.Milliseconds()), true, wholeRun))
					if len(answer.Results) != 1 || !answer.Results[0].Unreachable || answer.Over {
						t.Fatalf("answer %+v, want the name out of reach", answer)
					}
				}

				if asked != tc.asked {
					t.Errorf("asked %d times, want %d", asked, tc.asked)
				}
				if elapsed := time.Since(started); elapsed > limit {
					t.Errorf("the lookups took %s of a limit of %s", elapsed, limit)
				}
			})
		})
	}
}

func TestAnEndBetweenLookupsAsksNoMoreAndBlamesNobody(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		probe, _ := scripted(t, blackHole)
		run := begin(t, probe, 0)
		asked := 0
		probe.resolve = func(context.Context, int64, string) ([]netip.Addr, error) {
			asked++
			time.AfterFunc(lookupPause/2, func() { probe.End(run) })
			return nil, errors.New("the resolver failed: 1")
		}

		answer := reading(t)(probe.Run(run, "failing.example", `[{}]`, 10_000, true, wholeRun))

		if asked != 1 || !answer.Over || len(answer.Results) != 0 {
			t.Errorf("answer %+v after %d lookups, want the run over with nothing measured", answer, asked)
		}
	})
}

func TestACallEndsAtItsOwnBudgetAndTheRunGoesOn(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		hung := true
		probe, _ := scripted(t, func(ctx context.Context, target netip.Addr, strategy dpi.Strategy) (bool, error) {
			if hung {
				return blackHole(ctx, target, strategy)
			}
			return true, nil
		}, "203.0.113.1", "203.0.113.2", "2001:db8::1")
		run := begin(t, probe, 0)
		started := time.Now()

		cut := reading(t)(probe.Run(run, "a.example", `[{}]`, 10_000, false, 3_000))
		elapsed := time.Since(started)
		hung = false
		later := reading(t)(probe.Run(run, "a.example", `[{}]`, 10_000, false, wholeRun))

		if !cut.Over || len(cut.Results) != 0 || elapsed != 3*time.Second {
			t.Errorf("answer %+v after %s, want the candidate left out at the budget", cut, elapsed)
		}
		if later.Over || len(later.Results) != 1 || !later.Results[0].OK {
			t.Errorf("answer %+v, want the run still measuring", later)
		}
	})
}

func TestAQUICProbeOfARunThatEndedSaysSo(t *testing.T) {
	probe := NewStrategyProbe(nil, nil)
	run := begin(t, probe, 0)
	probe.End(run)

	answer, err := probe.TryQUIC(run, "example.com", 300)
	if err != nil {
		t.Fatal(err)
	}
	var parsed quicResult
	if err := json.Unmarshal([]byte(answer), &parsed); err != nil {
		t.Fatal(err)
	}
	if !parsed.Over || parsed.OK || parsed.Error != "" {
		t.Errorf("result %+v, want the run said over and no verdict", parsed)
	}
}
