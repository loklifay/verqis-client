// Package proxyport answers a local SOCKS5 port, and HTTP on the same port.
//
// It is the proxy mode's front door on Android and on the desktop. [Port.Dial]
// decides where a connect goes, and [Port.Associate] carries datagrams.
package proxyport

import (
	"context"
	"crypto/subtle"
	"errors"
	"io"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"
	"time"

	"verqis.local/netkit/relay"
	"verqis.local/netkit/socks5"
)

const (
	// How long a caller has to get through the greeting, the credentials and the request, past it a scan.
	handshakeTimeout = 10 * time.Second

	// OpenTimeout is how long one open may take: about a browser's own wait,
	// so a gone destination fails here first.
	OpenTimeout = 15 * time.Second

	relayBuffer = 32 * 1024

	// A page opens a few dozen connections and several devices may share the port, a scan holding more is turned away.
	defaultHandshakes = 128
	defaultFlows      = 1024

	// The same steps as net/http takes after a failed Accept.
	acceptPauseFirst = 5 * time.Millisecond
	acceptPauseMost  = time.Second
)

var (
	// ErrNoPassword is refused at the door rather than at the first connection:
	// a listener without one hands the session to every application on the
	// device.
	ErrNoPassword = errors.New("the proxy listener needs a user and a password")

	// ErrRefused is a flow a rule said no to. There is no second place to send
	// it, so the caller is told rather than quietly served.
	ErrRefused = errors.New("a rule refused this flow")

	// ErrNoWay is a flow pointed at a direction the session has nothing behind.
	ErrNoWay = errors.New("this session has no such way out")
)

// Volume is what has crossed the port, counted here because in this mode there
// is no interface whose counters could be read.
type Volume struct {
	Sent     uint64
	Received uint64
}

// Port is one session's listener. Its fields are read once by [Port.Start] and
// do not change after it, so a flow never sees two policies.
type Port struct {
	// Listen on loopback keeps the port to this device, the unspecified address shares it with the local network.
	Listen netip.AddrPort

	User     string
	Password string

	// Dial opens the far side of a connect. [ErrRefused] and [ErrNoWay] are
	// worded to the caller as such, anything else is an unreachable host.
	Dial func(ctx context.Context, where socks5.Target) (net.Conn, error)

	// Associate serves one UDP ASSOCIATE for as long as [control] lives. It
	// writes the reply itself, since only it knows the address it bound. [ctx]
	// ends with the caller's leave to use the port, as the one of [Port.Dial] does.
	Associate func(ctx context.Context, control net.Conn, where socks5.Target)

	// Own is the device's addresses that are no interface of its system, and
	// OnLink whether an address is on a network it stands in. [Allows] reads
	// both, and nil knows of none.
	Own    []netip.Addr
	OnLink func(netip.Addr) bool

	Log func(string)

	// Handshakes are connections yet to say what they want, Flows those that have, zero takes the default.
	// A handshake past the bound is closed unanswered, a flow past it gets a failure.
	Handshakes int
	Flows      int

	sent     atomic.Uint64
	received atomic.Uint64

	handshakes budget
	flows      budget
	turnedAway atomic.Bool
	refused    atomic.Bool

	listener net.Listener
	address  netip.AddrPort
	closing  atomic.Bool
	running  sync.WaitGroup

	// ctx ends with Close, so a dial or a lookup in flight does not hold it up.
	ctx    context.Context
	cancel context.CancelFunc

	// held is every connection the port owns, relays carry no deadline so closing these ends them.
	mutex sync.Mutex
	held  map[net.Conn]struct{}

	// callers counts the flows each address holds open, only a caller that gave the password is in it.
	callers map[netip.Addr]int

	guests []*guest
}

// Start opens the port and returns once it listens, so the screen can be told
// where to point before the first flow arrives.
func (p *Port) Start() error {
	if p.User == "" || p.Password == "" {
		return ErrNoPassword
	}
	// Here and not by godebug: gomobile binds with a go.mod of its own, which
	// carries none. CVE-2026-98432
	var config net.ListenConfig
	config.SetMultipathTCP(false)
	listener, err := config.Listen(context.Background(), "tcp", p.Listen.String())
	if err != nil {
		return err
	}
	p.startOn(listener)
	return nil
}

func (p *Port) startOn(listener net.Listener) {
	p.handshakes.most = int64(orDefault(p.Handshakes, defaultHandshakes))
	p.flows.most = int64(orDefault(p.Flows, defaultFlows))
	p.listener = listener
	p.ctx, p.cancel = context.WithCancel(context.Background())
	if address, ok := listener.Addr().(*net.TCPAddr); ok {
		p.address = address.AddrPort()
	}
	p.running.Add(1)
	go p.accept()
}

func orDefault(value, fallback int) int {
	if value > 0 {
		return value
	}
	return fallback
}

// Address is where the port ended up, which differs from Listen for port zero.
func (p *Port) Address() netip.AddrPort { return p.address }

func (p *Port) Volume() Volume {
	return Volume{Sent: p.sent.Load(), Received: p.received.Load()}
}

func (p *Port) Clients() int {
	p.mutex.Lock()
	defer p.mutex.Unlock()
	return len(p.callers)
}

func (p *Port) arrive(caller netip.Addr) {
	p.mutex.Lock()
	defer p.mutex.Unlock()
	if p.callers == nil {
		p.callers = make(map[netip.Addr]int)
	}
	p.callers[caller]++
}

func (p *Port) depart(caller netip.Addr) {
	p.mutex.Lock()
	defer p.mutex.Unlock()
	if p.callers[caller] <= 1 {
		delete(p.callers, caller)
		return
	}
	p.callers[caller]--
}

// CountSent and CountReceived add what an association carried.
func (p *Port) CountSent(count int)     { p.sent.Add(uint64(count)) }
func (p *Port) CountReceived(count int) { p.received.Add(uint64(count)) }

// Close takes the port down with every open flow.
func (p *Port) Close() {
	if p.closing.Swap(true) {
		return
	}
	if p.listener != nil {
		_ = p.listener.Close()
	}
	if p.cancel != nil {
		p.cancel()
	}
	p.mutex.Lock()
	open := make([]net.Conn, 0, len(p.held))
	for connection := range p.held {
		open = append(open, connection)
	}
	p.held = nil
	p.mutex.Unlock()
	for _, connection := range open {
		_ = connection.Close()
	}
	p.running.Wait()
}

// Lifetime is the context of what the port does on a flow's behalf.
func (p *Port) Lifetime() context.Context {
	if p.ctx == nil {
		return context.Background()
	}
	return p.ctx
}

// Hold records a connection for [Port.Close], or answers false once the port
// is closing and the connection has to go at once.
func (p *Port) Hold(connection net.Conn) bool {
	p.mutex.Lock()
	defer p.mutex.Unlock()
	if p.closing.Load() {
		return false
	}
	if p.held == nil {
		p.held = make(map[net.Conn]struct{})
	}
	p.held[connection] = struct{}{}
	return true
}

func (p *Port) Release(connection net.Conn) {
	p.mutex.Lock()
	defer p.mutex.Unlock()
	delete(p.held, connection)
}

func (p *Port) Note(message string) {
	if p.Log != nil {
		p.Log(message)
	}
}

// accept outlives a failed Accept: the listener is closed only by [Port.Close],
// so any other failure is the system short of descriptors or buffers for a
// moment, and the port it publishes has to keep answering after it.
func (p *Port) accept() {
	defer p.running.Done()
	var pause time.Duration
	for {
		connection, err := p.listener.Accept()
		if err != nil {
			if p.closing.Load() || errors.Is(err, net.ErrClosed) {
				return
			}
			if pause == 0 {
				p.Note("the proxy port could not take a caller: " + err.Error())
			}
			pause = min(max(2*pause, acceptPauseFirst), acceptPauseMost)
			if !p.wait(pause) {
				return
			}
			continue
		}
		pause = 0
		if !p.handshakes.take() {
			_ = connection.Close()
			p.noteBound(&p.turnedAway, "the proxy port turned callers away: too many held it open without a request")
			continue
		}
		if !p.Hold(connection) {
			p.handshakes.give()
			_ = connection.Close()
			return
		}
		p.running.Add(1)
		go func() {
			defer p.running.Done()
			defer p.Release(connection)
			defer connection.Close()
			p.serve(connection)
		}()
	}
}

// wait sleeps out a failed Accept, or answers false once the port is closing.
func (p *Port) wait(pause time.Duration) bool {
	timer := time.NewTimer(pause)
	defer timer.Stop()
	select {
	case <-timer.C:
		return true
	case <-p.ctx.Done():
		return false
	}
}

// noteBound says once per session that a bound was reached, without a line per
// caller a scan would turn into a flood.
func (p *Port) noteBound(noted *atomic.Bool, message string) {
	if noted.CompareAndSwap(false, true) {
		p.Note(message)
	}
}

// serve tells the two protocols apart by the first byte: SOCKS5 opens with its
// version, and no HTTP method starts with 0x05. It owns one handshake of the
// budget, which [admission.settle] trades for a flow.
func (p *Port) serve(raw net.Conn) {
	entry := admission{port: p, caller: callerOf(raw)}
	defer entry.leave()
	if err := raw.SetDeadline(time.Now().Add(handshakeTimeout)); err != nil {
		return
	}
	connection, head := peek(raw)
	first, err := connection.reader.Peek(1)
	if err != nil {
		return
	}
	if first[0] != socks5.Version5 {
		p.serveHTTP(connection, head, &entry)
		return
	}
	who, welcome := p.greet(connection)
	if !welcome {
		return
	}
	ctx, end := p.begin(raw, who)
	defer end()
	command, where, err := socks5.ReadRequest(connection)
	if err != nil {
		return
	}
	head.lift()
	if !entry.settle() {
		_ = socks5.WriteReply(connection, socks5.ReplyGeneralFailure, netip.AddrPort{})
		return
	}
	// The deadline covered the handshake alone, a flow has no length bound and a tab left open overnight is no fault.
	if err = connection.SetDeadline(time.Time{}); err != nil {
		return
	}

	switch {
	case command == socks5.CommandConnect:
		p.connect(ctx, connection, where)
	case command == socks5.CommandAssociate && p.Associate != nil:
		p.Associate(ctx, connection, where)
	default:
		_ = socks5.WriteReply(connection, socks5.ReplyCommandUnknown, netip.AddrPort{})
	}
}

// greet settles the method and the credentials. Only user and password are
// offered, on loopback too, as a caller let in without a password would hand the session to every
// application on the device. A nil guest is the owner.
func (p *Port) greet(connection net.Conn) (*guest, bool) {
	methods, err := socks5.ReadGreeting(connection)
	if err != nil {
		return nil, false
	}
	offered := false
	for _, method := range methods {
		if method == socks5.MethodUserPassword {
			offered = true
			break
		}
	}
	if !offered {
		_, _ = connection.Write([]byte{socks5.Version5, socks5.MethodNotAcceptable})
		return nil, false
	}
	if _, err = connection.Write([]byte{socks5.Version5, socks5.MethodUserPassword}); err != nil {
		return nil, false
	}

	user, password, err := socks5.ReadCredentials(connection)
	if err != nil {
		return nil, false
	}
	who, right := p.admits(user, password)
	if !right {
		_, _ = connection.Write([]byte{socks5.AuthVersion, 0x01})
		p.Note("a caller was refused at the proxy port: the credentials did not match")
		return nil, false
	}
	_, err = connection.Write([]byte{socks5.AuthVersion, 0x00})
	return who, err == nil
}

// admits compares both halves in constant time, and always both: a check that
// stopped at the first wrong byte would say how much of a guess was right, and
// one that skipped the password for an unknown user would say which name exists.
func (p *Port) admits(user, password string) (*guest, bool) {
	right := subtle.ConstantTimeCompare([]byte(user), []byte(p.User))
	right &= subtle.ConstantTimeCompare([]byte(password), []byte(p.Password))
	who := p.guestBy(user, password)
	if right == 1 {
		return nil, true
	}
	return who, who != nil
}

func (p *Port) connect(ctx context.Context, caller net.Conn, where socks5.Target) {
	far, err := p.open(ctx, where)
	if err != nil {
		_ = socks5.WriteReply(caller, replyFor(err), netip.AddrPort{})
		return
	}
	defer p.Release(far)
	defer far.Close()
	if err = socks5.WriteReply(caller, socks5.ReplySucceeded, p.address); err != nil {
		return
	}
	p.relay(caller, far)
}

// open dials within the lifetime of the flow and holds what it got, so that
// closing the port ends a server that never answers rather than waiting on it.
func (p *Port) open(flow context.Context, where socks5.Target) (net.Conn, error) {
	ctx, cancel := context.WithTimeout(flow, OpenTimeout)
	defer cancel()
	far, err := p.Dial(ctx, where)
	if err != nil {
		return nil, err
	}
	if !p.Hold(far) {
		_ = far.Close()
		return nil, net.ErrClosed
	}
	if FromGuest(flow) {
		closeWith(flow, far)
	}
	return far, nil
}

func replyFor(err error) byte {
	switch {
	case errors.Is(err, ErrRefused):
		return socks5.ReplyNotAllowed
	case errors.Is(err, ErrNoWay):
		return socks5.ReplyGeneralFailure
	default:
		return socks5.ReplyHostUnreachable
	}
}

// relay carries the flow both ways and counts it as it passes: a download that
// takes a minute is a minute of a screen showing zero otherwise.
func (p *Port) relay(caller net.Conn, far net.Conn) {
	relayBuffers.Pipe(caller, far, counting{caller, &p.sent}, counting{far, &p.received}, 0)
}

var relayBuffers = relay.NewBuffers(relayBuffer)

// closeWrite says «nothing more from this side». A connection that cannot say
// it is closed outright: the caller has to see the end of the stream rather
// than wait out a flow neither side will write to again.
func closeWrite(connection net.Conn) {
	if !relay.CloseWrite(connection) {
		_ = connection.Close()
	}
}

// counting is a reader that adds what it read to a counter. Wrapped rather
// than embedded so that [io.CopyBuffer] cannot find a WriteTo on the
// connection underneath and copy past the counter.
type counting struct {
	from  io.Reader
	total *atomic.Uint64
}

func (c counting) Read(into []byte) (int, error) {
	count, err := c.from.Read(into)
	if count > 0 {
		c.total.Add(uint64(count))
	}
	return count, err
}

// budget is a bound on how many of one thing the port holds at once.
type budget struct {
	used atomic.Int64
	most int64
}

func (b *budget) take() bool {
	if b.used.Add(1) > b.most {
		b.used.Add(-1)
		return false
	}
	return true
}

func (b *budget) give() { b.used.Add(-1) }

// admission is what one connection holds of the two budgets: a handshake from
// the accept, then a flow once it has said what it wants. [admission.leave]
// gives back whichever it holds, on every way out of [Port.serve].
type admission struct {
	port    *Port
	caller  netip.Addr
	flowing bool
	settled bool
}

func (a *admission) settle() bool {
	a.settled = true
	a.port.handshakes.give()
	a.flowing = a.port.flows.take()
	if a.flowing {
		a.port.arrive(a.caller)
	} else {
		a.port.noteBound(&a.port.refused, "the proxy port refused flows: too many are open at once")
	}
	return a.flowing
}

func (a *admission) leave() {
	if !a.settled {
		a.port.handshakes.give()
	}
	if a.flowing {
		a.port.flows.give()
		a.port.depart(a.caller)
	}
}

// callerOf is the caller's address without its port, IPv4 unmapped: one
// device opens many connections, each from a port of its own.
func callerOf(connection net.Conn) netip.Addr {
	if address, ok := connection.RemoteAddr().(*net.TCPAddr); ok {
		return address.AddrPort().Addr().Unmap()
	}
	return netip.Addr{}
}
