// Copied into proxy/vless/outbound by tool/xray_core_patch.dart: names asked over UDP share one
// connection to the server, where each would open its own with a TLS handshake.
package outbound

import (
	"context"
	"encoding/binary"
	"io"
	"math/rand/v2"
	"sync"
	"time"

	"github.com/xtls/xray-core/common"
	"github.com/xtls/xray-core/common/buf"
	"github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/common/signal"
	"github.com/xtls/xray-core/proxy/vless/multiplex"
)

const (
	namesPort          = 53
	namesPerConnection = 128

	// namesIdle outlives the retries of a stub resolver.
	namesIdle = 10 * time.Second

	// namesPatience is how long an answer is waited for before it counts as missing.
	namesPatience = 5 * time.Second

	// namesHaste is a question given up on too soon to say anything of the connection.
	namesHaste = time.Second

	// namesMisses in a row send names back to connections of their own.
	namesMisses = 3

	namesFirstPause = time.Minute
	namesLastPause  = time.Hour
)

// namesMux carries names once a question of its own came back over the shared connection: a server
// other than Xray may refuse one, and names lost there would leave the tunnel without any.
type namesMux struct {
	ctx  context.Context
	pool *multiplex.Pool

	mutex    sync.Mutex
	resolver net.Destination
	proven   bool
	trying   bool
	misses   int
	pause    time.Duration
	next     time.Time
}

type namesKey struct{}

// newNamesMux is nil for a transport that shares its connections already.
func newNamesMux(
	ctx context.Context, network string,
	open func(context.Context) (context.Context, *buf.Link, error),
) *namesMux {
	if network != "" && network != "raw" {
		return nil
	}
	m := &namesMux{ctx: ctx, pause: namesFirstPause}
	m.pool = multiplex.NewPool(ctx, multiplex.ClientStrategy{MaxInnerConns: namesPerConnection},
		func(ctx context.Context) (context.Context, *buf.Link, error) {
			m.mutex.Lock()
			resolver := m.resolver
			m.mutex.Unlock()
			return open(context.WithValue(ctx, namesKey{}, resolver))
		})
	return m
}

func isNames(target net.Destination) bool {
	return target.Network == net.Network_UDP && target.Port == namesPort
}

// takes answers whether the flow of [ctx] goes over the shared connection, and has it tried when due.
func (m *namesMux) takes(ctx context.Context) bool {
	if m == nil {
		return false
	}
	outbounds := session.OutboundsFromContext(ctx)
	if len(outbounds) == 0 || !isNames(outbounds[len(outbounds)-1].Target) {
		return false
	}
	m.mutex.Lock()
	defer m.mutex.Unlock()
	if m.proven {
		return true
	}
	if !m.trying && !time.Now().Before(m.next) {
		m.trying = true
		m.resolver = outbounds[len(outbounds)-1].Target
		go m.try(m.resolver)
	}
	return false
}

func (m *namesMux) try(resolver net.Destination) {
	ctx, cancel := context.WithTimeout(m.ctx, namesPatience)
	defer cancel()
	answered := make(chan struct{})
	question := &rootQuestion{
		ctx: ctx, id: uint16(rand.Uint32()),
		answered: sync.OnceFunc(func() { close(answered); cancel() }),
	}
	ctx = session.ContextWithOutbounds(ctx, []*session.Outbound{{Target: resolver}})
	_ = multiplex.Dispatch(ctx, &buf.Link{Reader: question, Writer: question}, m.pool.Admit)

	m.mutex.Lock()
	defer m.mutex.Unlock()
	m.trying = false
	select {
	case <-answered:
		m.proven, m.misses, m.pause = true, 0, namesFirstPause
	default:
		m.putOff()
	}
}

// putOff is called under the mutex.
func (m *namesMux) putOff() {
	m.proven, m.misses = false, 0
	m.next = time.Now().Add(m.pause)
	m.pause = min(m.pause*4, namesLastPause)
}

func (m *namesMux) dispatch(ctx context.Context, link *buf.Link) error {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	idle := signal.CancelAfterInactivity(ctx, cancel, namesIdle)
	defer idle.SetTimeout(0)

	flow := &namesFlow{mux: m, idle: idle}
	defer flow.end()
	return multiplex.Dispatch(ctx, &buf.Link{
		Reader: &buf.TimeoutWrapperReader{Reader: &questions{link.Reader, flow}},
		Writer: &answers{link.Writer, flow},
	}, m.pool.Admit)
}

func (m *namesMux) heard() {
	m.mutex.Lock()
	defer m.mutex.Unlock()
	m.misses = 0
}

func (m *namesMux) missed() {
	m.mutex.Lock()
	defer m.mutex.Unlock()
	if !m.proven {
		return
	}
	m.misses++
	if m.misses >= namesMisses {
		m.putOff()
	}
}

// namesFlow is one socket of a program that asks names.
type namesFlow struct {
	mux  *namesMux
	idle *signal.ActivityTimer

	mutex   sync.Mutex
	waiting *time.Timer
	since   time.Time
}

func (f *namesFlow) asked() {
	f.idle.Update()
	f.mutex.Lock()
	defer f.mutex.Unlock()
	if f.waiting == nil {
		f.since = time.Now()
		f.waiting = time.AfterFunc(namesPatience, f.mux.missed)
	}
}

func (f *namesFlow) answered() {
	f.idle.Update()
	f.settle()
	f.mux.heard()
}

// end counts a question its program gave up on, as most do before [namesPatience].
func (f *namesFlow) end() {
	if waited, pending := f.settle(); pending && waited >= namesHaste {
		f.mux.missed()
	}
}

// settle answers how long a question has gone unanswered, and whether nobody counted it yet.
func (f *namesFlow) settle() (waited time.Duration, pending bool) {
	f.mutex.Lock()
	defer f.mutex.Unlock()
	if f.waiting == nil {
		return 0, false
	}
	pending = f.waiting.Stop()
	f.waiting = nil
	return time.Since(f.since), pending
}

type questions struct {
	buf.Reader
	flow *namesFlow
}

func (q *questions) ReadMultiBuffer() (buf.MultiBuffer, error) {
	read, err := q.Reader.ReadMultiBuffer()
	if !read.IsEmpty() {
		q.flow.asked()
	}
	return read, err
}

type answers struct {
	buf.Writer
	flow *namesFlow
}

func (a *answers) WriteMultiBuffer(written buf.MultiBuffer) error {
	a.flow.answered()
	return a.Writer.WriteMultiBuffer(written)
}

// rootQuestion asks a resolver for the servers of the root, which tells nothing of the person.
type rootQuestion struct {
	ctx      context.Context
	id       uint16
	sent     bool
	answered func()
}

func (q *rootQuestion) ReadMultiBuffer() (buf.MultiBuffer, error) {
	if q.sent {
		<-q.ctx.Done()
		return nil, io.EOF
	}
	q.sent = true
	b := buf.New()
	common.Must(binary.Write(b, binary.BigEndian, [...]uint16{q.id, 0x0100, 1, 0, 0, 0}))
	common.Must2(b.Write([]byte{0, 0, 2, 0, 1}))
	return buf.MultiBuffer{b}, nil
}

func (q *rootQuestion) ReadMultiBufferTimeout(time.Duration) (buf.MultiBuffer, error) {
	return q.ReadMultiBuffer()
}

func (q *rootQuestion) WriteMultiBuffer(answer buf.MultiBuffer) error {
	defer buf.ReleaseMulti(answer)
	for _, b := range answer {
		if b.Len() >= 12 && binary.BigEndian.Uint16(b.BytesTo(2)) == q.id && b.Byte(2)&0x80 != 0 {
			q.answered()
		}
	}
	return nil
}

// namesBootstrap begins a shared connection of names, nil for any other. An account of Vision takes
// a mux without its flow only behind a UDP frame numbered zero.
func namesBootstrap(ctx context.Context) buf.MultiBuffer {
	resolver, ok := ctx.Value(namesKey{}).(net.Destination)
	if !ok {
		return nil
	}
	b := buf.New()
	for _, frame := range [...]multiplex.FrameMetadata{
		{SessionStatus: multiplex.SessionStatusNew, Target: resolver},
		{SessionStatus: multiplex.SessionStatusEnd},
	} {
		if err := frame.WriteTo(b); err != nil {
			b.Release()
			return nil
		}
	}
	return buf.MultiBuffer{b}
}
