package socks

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"
	"time"

	"verqis.local/netkit/namecache"
	"verqis.local/netkit/proxyport"
	"verqis.local/netkit/relay"
	"verqis.local/netkit/socks5"
)

// associate answers UDP ASSOCIATE with one connected socket per place the caller talks to.
// The association lives as long as the control connection, as a datagram cannot end a flow.
func (s *Server) associate(ctx context.Context, control net.Conn, where Target) {
	socks5.Associate(control, where, s.Address().Addr(), func(caller *net.UDPConn, sender *socks5.Sender) func() {
		session := newAssociation(ctx, s, caller, sender)
		go session.pump()
		return session.close
	})
}

func newAssociation(lifetime context.Context, server *Server, caller *net.UDPConn, sender *socks5.Sender) *association {
	ctx, cancel := context.WithCancel(lifetime)
	return &association{
		server: server, caller: caller, sender: sender,
		ctx: ctx, cancel: cancel,
		far: map[farKey]*farSocket{},
	}
}

// association is one caller sending datagrams through the port.
type association struct {
	server *Server
	caller *net.UDPConn
	sender *socks5.Sender

	// ctx ends with the association, cancelling a pending lookup or dial.
	ctx    context.Context
	cancel context.CancelFunc

	mutex sync.Mutex
	far   map[farKey]*farSocket
	// By name and port, as a rule may hold one port of a name to another side.
	names  namecache.Cache[Answer]
	closed bool
}

const (
	// The stack hands over reassembled datagrams, so a read needs room for the largest.
	maxDatagram = 64 * 1024
)

var (
	errUnresolved = errors.New("the name did not resolve a moment ago")
	errNoAddress  = errors.New("nothing answered for the name")
	errNoPlace    = errors.New("no socket for the destination")
)

// farSocket is one destination of an association. The dispatcher sends one
// datagram at a time, so its write deadline needs no lock.
type farSocket struct {
	net.Conn
	writing relay.Deadline
	owner   *association
	key     farKey
	// Unix nanoseconds of the last datagram either way.
	active atomic.Int64
}

func (s *farSocket) touch() {
	s.active.Store(time.Now().UnixNano())
}

// source is where the socket really talks to: the rules may send a name to
// another address than the one in its key.
func (s *farSocket) source() netip.AddrPort {
	if remote, ok := s.RemoteAddr().(*net.UDPAddr); ok {
		connected := remote.AddrPort()
		return netip.AddrPortFrom(connected.Addr().Unmap(), connected.Port())
	}
	return s.key.destination
}

func (s *farSocket) quiet() bool {
	return time.Since(time.Unix(0, s.active.Load())) >= datagramIdle
}

// The 64 KiB read buffers of the associations, pooled as each association holds two for a minute after its last packet.
var datagramBuffers = sync.Pool{
	New: func() any {
		buffer := make([]byte, maxDatagram)
		return &buffer
	},
}

func (a *association) pump() {
	owned := datagramBuffers.Get().(*[]byte)
	defer datagramBuffers.Put(owned)
	dispatcher := socks5.NewDispatcher(a.ctx, socks5.ByNameAndPort, a.known, a.prepare, a.send)
	socks5.ReadDatagrams(a.caller, a.sender, *owned, dispatcher.Forward)
}

// known answers from the names resolved and the sockets already open, so a
// datagram to a known destination waits on nobody's lookup or dial.
func (a *association) known(where Target) (*farSocket, socks5.Readiness) {
	address := where.Address
	if where.Named() {
		cached, found, failed := a.names.Get(where.HostPort())
		if failed {
			return nil, socks5.Refused
		}
		if !found {
			return nil, socks5.Unknown
		}
		address = cached.Addresses[0]
	}
	a.mutex.Lock()
	defer a.mutex.Unlock()
	socket, open := a.far[farKey{name: where.Name, destination: netip.AddrPortFrom(address, where.Port)}]
	if !open {
		return nil, socks5.Unknown
	}
	return socket, socks5.Ready
}

func (a *association) prepare(_ context.Context, where Target) (*farSocket, error) {
	answer, err := a.answerFor(where)
	if err != nil {
		return nil, err
	}
	socket := a.socketFor(where, answer)
	if socket == nil {
		return nil, errNoPlace
	}
	return socket, nil
}

func (a *association) send(socket *farSocket, _ Target, body []byte) {
	if err := socket.writing.Extend(); err != nil {
		return
	}
	count, err := socket.Write(body)
	if err != nil {
		return
	}
	socket.touch()
	a.server.CountSent(count)
}

func (a *association) answerFor(where Target) (Answer, error) {
	if !where.Named() {
		return written(where), nil
	}
	key := where.HostPort()
	if known, found, failed := a.names.Get(key); found {
		return known, nil
	} else if failed {
		return Answer{}, errUnresolved
	}

	ctx, cancel := context.WithTimeout(a.ctx, proxyport.OpenTimeout)
	defer cancel()
	answer, err := a.server.Route.Resolve(ctx, "udp", where)
	if err == nil && len(answer.Addresses) == 0 {
		err = errNoAddress
	}
	if err != nil {
		a.names.Failed(key, Answer{})
		return Answer{}, err
	}
	a.names.Answered(key, answer)
	return answer, nil
}

// socketFor opens the socket for one destination, the first address of [answer], the
// first time a datagram takes it, and keeps it while it is in use and the association lives.
func (a *association) socketFor(where Target, answer Answer) *farSocket {
	destination := netip.AddrPortFrom(answer.Addresses[0], where.Port)
	a.mutex.Lock()
	if a.closed {
		a.mutex.Unlock()
		return nil
	}
	key := farKey{name: where.Name, destination: destination}
	if socket, open := a.far[key]; open {
		a.mutex.Unlock()
		return socket
	}
	a.mutex.Unlock()

	places := &a.server.destinations
	if !places.reserve() {
		return nil
	}
	ctx, cancel := context.WithTimeout(a.ctx, proxyport.OpenTimeout)
	defer cancel()
	connection, err := a.server.Route.Open(ctx, "udp", where, answer)
	if err != nil {
		places.cancel()
		return nil
	}

	a.mutex.Lock()
	defer a.mutex.Unlock()
	if a.closed {
		connection.Close()
		places.cancel()
		return nil
	}
	// Another datagram opened this place while it was being dialled: the first wins.
	if existing, open := a.far[key]; open {
		connection.Close()
		places.cancel()
		return existing
	}
	socket := &farSocket{
		Conn:    connection,
		writing: relay.NewDeadline(connection.SetWriteDeadline, proxyport.OpenTimeout),
		owner:   a,
		key:     key,
	}
	socket.touch()
	a.far[key] = socket
	places.admit(socket)
	go a.answers(socket)
	return socket
}

// farKey is what a socket is opened for: the address, and the name it was
// asked for by. Two names on one address may be written, or sent, apart.
type farKey struct {
	name        string
	destination netip.AddrPort
}

// answers carries what comes back on one socket to the caller behind a header laid once before each read.
func (a *association) answers(socket *farSocket) {
	defer a.forget(socket)
	source := socket.source()
	owned := datagramBuffers.Get().(*[]byte)
	defer datagramBuffers.Put(owned)
	header := copy(*owned, socks5.EncodeDatagram(Target{
		Address: source.Addr(),
		Port:    source.Port(),
	}, nil))
	buffer := *owned
	idle := relay.NewDeadline(socket.SetReadDeadline, datagramIdle)
	for {
		if err := idle.Extend(); err != nil {
			return
		}
		count, err := socket.Read(buffer[header:])
		if timeout := net.Error(nil); errors.As(err, &timeout) && timeout.Timeout() && !socket.quiet() {
			continue
		}
		if err != nil {
			return
		}
		socket.touch()
		client := a.sender.Claimed()
		if !client.IsValid() {
			continue
		}
		if _, err = a.caller.WriteToUDPAddrPort(buffer[:header+count], client); err != nil {
			return
		}
		a.server.CountReceived(count)
	}
}

// forget closes [socket] and gives its place back, leaving a newer socket under the same key.
func (a *association) forget(socket *farSocket) {
	a.mutex.Lock()
	defer a.mutex.Unlock()
	if a.far[socket.key] == socket {
		delete(a.far, socket.key)
	}
	_ = socket.Close()
	a.server.destinations.leave(socket)
}

func (a *association) close() {
	a.mutex.Lock()
	defer a.mutex.Unlock()
	if a.closed {
		return
	}
	a.closed = true
	a.cancel()
	for _, socket := range a.far {
		_ = socket.Close()
		a.server.destinations.leave(socket)
	}
}
