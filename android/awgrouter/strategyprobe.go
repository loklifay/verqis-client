package awgrouter

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"verqis-awg-router/direct"
	"verqis.local/dpi"
	"verqis.local/dpiprobe"
)

// probePort is the port a censor reads names on, where a handshake is tried.
const probePort = 443

// StrategyProbe walks candidate strategies against names and reports what each did.
// It runs outside a session, since a handshake sent through a tunnel would measure the tunnel.
// A search is a run: Begin gives it a budget and a network, later calls name it, End stops it alone.
type StrategyProbe struct {
	mutex   sync.Mutex
	runs    map[int64]*probeRun
	lastRun int64
	names   map[string]*nameHold
	logger  Logger
	network ProbeNetwork

	resolve  func(ctx context.Context, network int64, name string) ([]netip.Addr, error)
	families func(dialer *direct.Dialer) (v4 bool, v6 bool)
	attempt  attemptFunc
	spoofed  func(addresses []netip.Addr) bool
}

// attemptFunc is one handshake of strategy at target. run is the context of the whole
// call, whose end cuts the connection short, and connected says whether a connection was made.
type attemptFunc func(
	ctx, run context.Context, dialer *direct.Dialer, target netip.Addr, name string, strategy dpi.Strategy,
) (elapsed time.Duration, reply dpiprobe.Reply, connected bool, err error)

// ProbeNetwork is the network a search measures: the one under any tunnel, since this process's own sockets go through it.
// A search holds the network Current named when it began, so nothing is measured on one the device moved to.
type ProbeNetwork interface {
	// Current is the handle of the network a search would measure now, or 0 where there is none.
	Current() int64

	// Protect ties descriptor to network and returns false once that network is gone.
	Protect(network int64, descriptor int32) bool

	// Resolve answers the addresses of name on network, one a line.
	Resolve(network int64, name string, query int64) (string, error)

	// Cancel ends query once, whether its Resolve answered, is running or has yet to begin.
	Cancel(query int64)
}

// NewStrategyProbe searches on network, and nil is whatever this process routes by.
func NewStrategyProbe(logger Logger, network ProbeNetwork) *StrategyProbe {
	probe := &StrategyProbe{
		logger:  logger,
		network: network,
		families: func(dialer *direct.Dialer) (bool, bool) {
			return dialer.Reaches("udp4"), dialer.Reaches("udp6")
		},
		attempt: handshake,
		spoofed: dpiprobe.Spoofed,
	}
	if network == nil {
		probe.resolve = func(ctx context.Context, _ int64, name string) ([]netip.Addr, error) {
			return net.DefaultResolver.LookupNetIP(ctx, "ip", name)
		}
	} else {
		slots := make(chan struct{}, platformLookupsAtOnce)
		var queries atomic.Int64
		probe.resolve = func(ctx context.Context, held int64, name string) ([]netip.Addr, error) {
			query := queries.Add(1)
			return askPlatform(
				ctx, slots,
				func() (string, error) { return network.Resolve(held, name, query) },
				func() { network.Cancel(query) },
			)
		}
	}
	return probe
}

// platformLookupsAtOnce bounds the threads held by lookups given up on, since before Android 10 a platform lookup cannot be called off.
// Three names asked to the last time leave room for one more.
const platformLookupsAtOnce = 3*lookupsAtMost + 1

// askPlatform waits for ask no longer than ctx, calling it off and dropping a late answer.
// end runs once whatever happens, which tells the platform a call-off before its lookup began from one after it ended.
func askPlatform(
	ctx context.Context, slots chan struct{}, ask func() (string, error), end func(),
) ([]netip.Addr, error) {
	select {
	case slots <- struct{}{}:
	case <-ctx.Done():
		return nil, ctx.Err()
	}
	type answer struct {
		lines string
		err   error
	}
	end = sync.OnceFunc(end)
	answered := make(chan answer, 1)
	go func() {
		defer func() { <-slots }()
		defer end()
		lines, err := ask()
		answered <- answer{lines, err}
	}()
	select {
	case got := <-answered:
		return addressesOf(got.lines, got.err)
	case <-ctx.Done():
		end()
		return nil, ctx.Err()
	}
}

// heldNetwork ties every socket of one search to the network it began on.
type heldNetwork struct {
	network ProbeNetwork
	handle  int64
}

func (h heldNetwork) Protect(descriptor int) bool {
	return h.network.Protect(h.handle, int32(descriptor))
}

func (p *StrategyProbe) dialerOn(network int64) *direct.Dialer {
	if p.network == nil {
		return direct.NewDialer(nil)
	}
	return direct.NewDialer(heldNetwork{p.network, network})
}

// moved answers whether the device stands on another network than [network]:
// what a search measured then is about a path a session no longer takes.
func (p *StrategyProbe) moved(network int64) bool {
	return p.network != nil && p.network.Current() != network
}

// addressesOf reads what [ProbeNetwork.Resolve] answered.
func addressesOf(lines string, err error) ([]netip.Addr, error) {
	if err != nil {
		return nil, err
	}
	var addresses []netip.Addr
	for line := range strings.Lines(lines) {
		address, err := netip.ParseAddr(strings.TrimSpace(line))
		if err != nil {
			continue
		}
		addresses = append(addresses, address.WithZone("").Unmap())
	}
	if len(addresses) == 0 {
		return nil, errNoAddress
	}
	return addresses, nil
}

var errNoAddress = errors.New("the name has no address")

// errProbeRunning is returned for a second walk of a name while the first runs:
// a burst of handshakes for one name makes a box freeze the address.
var errProbeRunning = errors.New("a search of this name is already running")

// probeRun is one search: its budget, its network, and what it learned of
// each name's addresses.
type probeRun struct {
	ctx     context.Context
	cancel  context.CancelFunc
	network int64
	dialer  *direct.Dialer
	reach   dpiprobe.Reach

	mutex   sync.Mutex
	targets map[string]resolved
	tried   int
}

// resolved is a name's addresses for the whole run.
// err stands for all of them when it has none the device reaches.
type resolved struct {
	addresses []netip.Addr
	err       error
	spoofed   bool
}

// A lookup that failed without an answer is asked again, all of them within the limit of one.
const (
	lookupsAtMost = 3
	lookupPause   = time.Second
)

// settles answers whether a lookup that failed with err said something of the
// name rather than of the resolver or the path to it.
func settles(err error) bool {
	var dnsError *net.DNSError
	return errors.Is(err, errNoAddress) || errors.As(err, &dnsError) && dnsError.IsNotFound
}

// nameHold is the walk of one name now going, and done closes when it ends.
type nameHold struct {
	run  *probeRun
	done chan struct{}
}

// Begin starts a search on [network] that ends [budgetMillis] from now, every
// call of it with it, and answers the run every later call names.
func (p *StrategyProbe) Begin(network int64, budgetMillis int32) (int64, error) {
	if budgetMillis <= 0 {
		return 0, errors.New("the search was given no time to run in")
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(budgetMillis)*time.Millisecond)
	p.mutex.Lock()
	defer p.mutex.Unlock()
	if p.runs == nil {
		p.runs = map[int64]*probeRun{}
	}
	p.lastRun++
	p.runs[p.lastRun] = &probeRun{
		ctx:     ctx,
		cancel:  cancel,
		network: network,
		dialer:  p.dialerOn(network),
		targets: map[string]resolved{},
	}
	return p.lastRun, nil
}

// End stops [run]: a call of it in flight comes back at once with what it
// measured, and a later one answers that the run is over.
func (p *StrategyProbe) End(run int64) {
	p.mutex.Lock()
	ended := p.runs[run]
	delete(p.runs, run)
	p.mutex.Unlock()
	if ended == nil {
		return
	}
	ended.cancel()
	ended.mutex.Lock()
	tried := ended.tried
	ended.mutex.Unlock()
	p.log(fmt.Sprintf("a search ended after %d candidates", tried))
}

// Stop ends every run.
func (p *StrategyProbe) Stop() {
	p.mutex.Lock()
	runs := make([]int64, 0, len(p.runs))
	for run := range p.runs {
		runs = append(runs, run)
	}
	p.mutex.Unlock()
	for _, run := range runs {
		p.End(run)
	}
}

func (p *StrategyProbe) runOf(run int64) *probeRun {
	p.mutex.Lock()
	defer p.mutex.Unlock()
	return p.runs[run]
}

// hold takes name for one call of run, which ctx ends. A name held by an ended run is waited
// for, so a search begun right after another stopped is not refused.
func (p *StrategyProbe) hold(ctx context.Context, name string, run *probeRun) (func(), error) {
	for {
		p.mutex.Lock()
		if p.names == nil {
			p.names = map[string]*nameHold{}
		}
		holder := p.names[name]
		if holder == nil {
			held := &nameHold{run: run, done: make(chan struct{})}
			p.names[name] = held
			p.mutex.Unlock()
			return func() {
				p.mutex.Lock()
				delete(p.names, name)
				p.mutex.Unlock()
				close(held.done)
			}, nil
		}
		p.mutex.Unlock()
		if holder.run.ctx.Err() == nil {
			return nil, errProbeRunning
		}
		select {
		case <-holder.done:
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	}
}

// Run tries each candidate, a JSON array of strategy documents, against name within run, in order, and answers {"results": [{"index": 0, "ok": true, "millis": 128, "h3": true}]}.
// `unreachable` marks a failure of the name, `moved` that the device left the run's network, `over` that the run or the budget of this call ended and a candidate cut short is left out.
// A candidate passes only when every reached address of both families answers, firstOnly tries the first alone, and the walk is sequential so candidates do not race through one box.
func (p *StrategyProbe) Run(
	run int64,
	name string,
	candidates string,
	timeoutMillis int32,
	firstOnly bool,
	budgetMillis int32,
) (string, error) {
	if name == "" {
		return "", errors.New("the search was given no name to try")
	}
	var documents []json.RawMessage
	if err := json.Unmarshal([]byte(candidates), &documents); err != nil {
		return "", fmt.Errorf("the candidates are not readable: %w", err)
	}
	if len(documents) == 0 {
		return "", errors.New("the search was given no candidate to try")
	}
	if timeoutMillis <= 0 {
		return "", errors.New("the search was given no time to try in")
	}
	if budgetMillis <= 0 {
		return "", errors.New("the call was given no time to run in")
	}

	strategies := make([]dpi.Strategy, 0, len(documents))
	for index, document := range documents {
		strategy, err := dpi.ParseStrategy(document)
		if err != nil {
			return "", fmt.Errorf("candidate %d is not readable: %w", index, err)
		}
		strategies = append(strategies, strategy)
	}

	answer := probeAnswer{Results: make([]probeResult, 0, len(strategies))}
	search := p.runOf(run)
	if search == nil || search.ctx.Err() != nil {
		answer.Over = true
		return answer.encode()
	}
	ctx, cancel := context.WithTimeout(search.ctx, time.Duration(budgetMillis)*time.Millisecond)
	defer cancel()
	release, err := p.hold(ctx, strings.ToLower(name), search)
	if err != nil {
		if ctx.Err() != nil {
			answer.Over = true
			return answer.encode()
		}
		return "", err
	}
	defer release()

	limit := time.Duration(timeoutMillis) * time.Millisecond
	targets := p.targets(ctx, search, name, limit)
	for index, strategy := range strategies {
		if ctx.Err() != nil {
			break
		}
		if p.moved(search.network) {
			answer.Moved = true
			break
		}
		result := p.candidate(ctx, search, index, name, strategy, targets, limit, firstOnly)
		// A failure the end cut short was never measured.
		if !result.OK && ctx.Err() != nil {
			break
		}
		answer.Results = append(answer.Results, result)
	}
	search.mutex.Lock()
	search.tried += len(answer.Results)
	search.mutex.Unlock()
	answer.Moved = answer.Moved || p.moved(search.network)
	answer.Over = ctx.Err() != nil
	return answer.encode()
}

// candidate is one strategy over the name's addresses still worth asking.
// A name with no address says so for each candidate, as every candidate failing is also the shape of a censored name.
func (p *StrategyProbe) candidate(
	ctx context.Context, search *probeRun, index int, name string, strategy dpi.Strategy,
	targets resolved, limit time.Duration, firstOnly bool,
) probeResult {
	if targets.err != nil {
		return probeResult{Index: index, Error: targets.err.Error(), Unreachable: true, Spoofed: targets.spoofed}
	}
	usable := search.reach.Usable(targets.addresses)
	if len(usable) == 0 {
		return probeResult{Index: index, Error: errNoneReached.Error(), Unreachable: true}
	}
	if firstOnly {
		usable = usable[:1]
	}
	plain := strategy.MaxSegment == 0
	http3 := false
	verdict := dpiprobe.Walk(ctx, usable, func(_ context.Context, target netip.Addr) (time.Duration, error) {
		attempt, cancel := context.WithTimeout(ctx, limit)
		defer cancel()
		elapsed, reply, connected, err := p.attempt(attempt, ctx, search.dialer, target, name, strategy)
		http3 = http3 || reply.HTTP3
		return elapsed, search.reach.Judge(target, connected, plain, err)
	})
	if !verdict.Answered {
		return probeResult{Index: index, Error: verdict.Problem, HTTP3: http3, Unreachable: verdict.Unreachable}
	}
	return probeResult{Index: index, OK: true, Millis: verdict.Slowest.Milliseconds(), HTTP3: http3}
}

var errNoneReached = errors.New("no address of the name was reached")

// handshake is one attempt as a session's flow past the tunnel makes it.
func handshake(
	ctx, run context.Context, dialer *direct.Dialer, target netip.Addr, name string, strategy dpi.Strategy,
) (time.Duration, dpiprobe.Reply, bool, error) {
	var socket probeSocket
	defer socket.release()
	elapsed, reply, err := dpi.Try(
		ctx,
		segmentedDial(run, dialer, strategy, &socket),
		net.JoinHostPort(target.String(), strconv.Itoa(probePort)),
		name,
		strategy,
		nil,
	)
	return elapsed, reply, socket.connected, err
}

// probeSocket is what [segmentedDial] opened for one attempt. [connected] says
// whether a connection was made at all.
type probeSocket struct {
	connected bool
	stop      func() bool
}

// release drops the run's hold on the socket once its attempt is over, so a
// long run does not keep a callback for each candidate.
func (s *probeSocket) release() {
	if s.stop != nil {
		s.stop()
	}
}

// segmentedDial opens a probe's socket the way a session's flow past the tunnel does, largest segment included.
// A socket whose segment could not be set fails as a session counts it.
// The end of run closes the connection until release.
func segmentedDial(run context.Context, dialer *direct.Dialer, strategy dpi.Strategy, socket *probeSocket) dpi.Dial {
	return func(ctx context.Context, network, address string) (net.Conn, error) {
		unsegmented := false
		connection, err := dialer.DialSegmented(
			ctx, network, address, strategy.MaxSegment, func(string) { unsegmented = true },
		)
		if err != nil {
			return nil, err
		}
		socket.connected = true
		if unsegmented {
			_ = connection.Close()
			return nil, dpi.ShortfallError{Short: dpi.ShortSocket}
		}
		socket.stop = context.AfterFunc(run, func() { _ = connection.Close() })
		return connection, nil
	}
}

// TryQUIC sends one QUIC Initial for name within run to each reachable address and answers {"ok": true, "millis": 84, "answer": "initial"} or {"ok": false, "error": "...", "v2": true, "prelude": false}.
// A name silenced on version 1 is retried on its first address with version 2 and with a reserved prelude, and `moved` and `over` mean what they do in Run.
// One answer is enough and there is no walk, since a refused Initial costs its 4-tuple minutes of silence. It holds the name as a walk does.
func (p *StrategyProbe) TryQUIC(run int64, name string, timeoutMillis int32) (string, error) {
	if name == "" {
		return "", errors.New("the probe was given no name to try")
	}
	if timeoutMillis <= 0 {
		return "", errors.New("the probe was given no time to try in")
	}
	search := p.runOf(run)
	if search == nil || search.ctx.Err() != nil {
		return quicResult{Over: true}.encode()
	}
	ctx := search.ctx
	release, err := p.hold(ctx, strings.ToLower(name), search)
	if err != nil {
		if ctx.Err() != nil {
			return quicResult{Over: true}.encode()
		}
		return "", err
	}
	defer release()

	limit := time.Duration(timeoutMillis) * time.Millisecond
	result := quicResult{}
	resolved := p.targets(ctx, search, name, limit)
	targets := search.reach.Usable(resolved.addresses)
	if resolved.err != nil {
		result.Error = resolved.err.Error()
	}
	for _, target := range targets {
		attempt, cancelAttempt := context.WithTimeout(ctx, limit)
		reply, err := quicAt(attempt, search.dialer, target, name, dpiprobe.QUICv1, false)
		cancelAttempt()
		if err == nil {
			result = quicResult{OK: true, Millis: reply.Elapsed.Milliseconds(), Answer: reply.Answer}
			break
		}
		if result.Error == "" {
			result.Error = dpiprobe.Family(target) + ": " + err.Error()
		}
	}
	again := func(version dpiprobe.QUICVersion, prelude bool) *bool {
		if result.OK || len(targets) == 0 || ctx.Err() != nil {
			return nil
		}
		attempt, cancelAttempt := context.WithTimeout(ctx, limit)
		defer cancelAttempt()
		_, err := quicAt(attempt, search.dialer, targets[0], name, version, prelude)
		passed := err == nil
		return &passed
	}
	result.V2 = again(dpiprobe.QUICv2, false)
	result.Prelude = again(dpiprobe.QUICv1, true)
	if !result.OK && ctx.Err() != nil {
		return quicResult{Over: true}.encode()
	}
	result.Moved = p.moved(search.network)
	return result.encode()
}

func quicAt(
	ctx context.Context, dialer *direct.Dialer, target netip.Addr, name string, version dpiprobe.QUICVersion, prelude bool,
) (dpiprobe.QUICReply, error) {
	connection, err := dialer.DialContext(
		ctx, "udp", net.JoinHostPort(target.String(), strconv.Itoa(probePort)),
	)
	if err != nil {
		return dpiprobe.QUICReply{}, err
	}
	defer func() { _ = connection.Close() }()
	if prelude {
		return dpiprobe.TryQUICAfterPrelude(ctx, connection, name)
	}
	return dpiprobe.TryQUIC(ctx, connection, name, version)
}

// targets are the addresses every candidate of name is tried on, asked once a
// run so that all candidates meet the same CDN node.
func (p *StrategyProbe) targets(ctx context.Context, search *probeRun, name string, limit time.Duration) resolved {
	key := strings.ToLower(name)
	search.mutex.Lock()
	known, ok := search.targets[key]
	search.mutex.Unlock()
	if ok {
		return known
	}
	addresses, err := p.lookUp(ctx, search.network, name, limit)
	switch {
	case err != nil:
		known = resolved{err: err}
	case p.spoofed(addresses):
		known = resolved{err: dpiprobe.ErrSpoofed, spoofed: true}
	default:
		v4, v6 := p.families(search.dialer)
		known = resolved{addresses: dpiprobe.Targets(addresses, v4, v6)}
		if len(known.addresses) == 0 {
			known.err = errors.New("the name has no address of a family this device reaches")
		}
	}
	// An end cutting the question short says nothing of the name.
	if ctx.Err() == nil {
		search.mutex.Lock()
		search.targets[key] = known
		search.mutex.Unlock()
	}
	return known
}

// lookUp gives each lookup an even share of what is left of limit, so a lost question leaves
// time to ask again.
func (p *StrategyProbe) lookUp(
	ctx context.Context, network int64, name string, limit time.Duration,
) ([]netip.Addr, error) {
	ctx, cancel := context.WithTimeout(ctx, limit)
	defer cancel()
	until := time.Now().Add(limit)
	for left := lookupsAtMost; ; left-- {
		asking, answered := context.WithTimeout(ctx, time.Until(until)/time.Duration(left))
		addresses, err := p.resolve(asking, network, name)
		answered()
		if err == nil || settles(err) || left == 1 || p.moved(network) {
			return addresses, err
		}
		select {
		case <-time.After(lookupPause):
		case <-ctx.Done():
			return nil, err
		}
	}
}

func (p *StrategyProbe) log(message string) {
	if p.logger == nil {
		return
	}
	p.logger.Log(message)
}

type probeAnswer struct {
	Results []probeResult `json:"results"`
	Moved   bool          `json:"moved,omitempty"`
	Over    bool          `json:"over,omitempty"`
}

func (a probeAnswer) encode() (string, error) {
	document, err := json.Marshal(a)
	if err != nil {
		return "", err
	}
	return string(document), nil
}

type quicResult struct {
	OK     bool                `json:"ok"`
	Millis int64               `json:"millis,omitempty"`
	Error  string              `json:"error,omitempty"`
	Answer dpiprobe.QUICAnswer `json:"answer,omitempty"`
	// V2 is whether a version 2 Initial got through where version 1 did not.
	// It is absent where version 1 was answered or nothing was reachable.
	V2 *bool `json:"v2,omitempty"`
	// Prelude is the same for a version 1 Initial after a reserved prelude.
	Prelude *bool `json:"prelude,omitempty"`
	Moved   bool  `json:"moved,omitempty"`
	Over    bool  `json:"over,omitempty"`
}

func (r quicResult) encode() (string, error) {
	document, err := json.Marshal(r)
	if err != nil {
		return "", err
	}
	return string(document), nil
}

type probeResult struct {
	Index  int   `json:"index"`
	OK     bool  `json:"ok"`
	Millis int64 `json:"millis,omitempty"`
	// Error is the reason as text with the family first, as a censor's effect has no small set of codes.
	Error string `json:"error,omitempty"`
	// HTTP3 is whether the answer's head offered HTTP/3 in Alt-Svc, a cut one included.
	// It is always present, so the client reads it missing as an engine that does not tell.
	HTTP3 bool `json:"h3"`
	// Unreachable is a failure the candidate had no part in.
	Unreachable bool `json:"unreachable,omitempty"`
	// Spoofed is the unreachable name of [dpiprobe.ErrSpoofed].
	Spoofed bool `json:"spoofed,omitempty"`
}
