// Package relay carries the two directions of a terminated flow, shared by the Android
// router and the desktop service: the buffers, the wrapper that keeps `io.CopyBuffer`
// from dropping them, and the half-close that has to reach the far end.
package relay

import (
	"io"
	"net"
	"sync"
	"time"
)

// Buffers are the buffers one kind of flow is carried on. They come from a pool,
// as a buffer per flow direction is garbage the collector walks for the whole session, and the
// collector should decide when the memory goes back.
type Buffers struct {
	pool sync.Pool
}

// NewBuffers hands out buffers of [size] bytes.
func NewBuffers(size int) *Buffers {
	return &Buffers{pool: sync.Pool{
		New: func() any {
			buffer := make([]byte, size)
			return &buffer
		},
	}}
}

// Copy moves one direction of a flow and answers how much crossed it and how it ended: a nil error is an end of
// stream, a reset or a failed write is an error. Both ends are wrapped so that [io.CopyBuffer] finds no WriteTo or
// ReadFrom, or it would drop the pooled buffer and allocate one per flow.
func (b *Buffers) Copy(destination io.Writer, source io.Reader) (int64, error) {
	owned := b.pool.Get().(*[]byte)
	defer b.pool.Put(owned)
	return io.CopyBuffer(writing{to: destination}, reading{from: source}, *owned)
}

// writing is a destination and nothing else.
type writing struct{ to io.Writer }

func (w writing) Write(data []byte) (int, error) { return w.to.Write(data) }

// reading is a source and nothing else.
type reading struct{ from io.Reader }

func (r reading) Read(data []byte) (int, error) { return r.from.Read(data) }

// The two half-closes a connection may know. Named so that asking for one
// reads as a question about the connection rather than as a cast: the static
// type never carries them — an embedded [net.Conn] does not promote either.
type (
	readCloser  interface{ CloseRead() error }
	writeCloser interface{ CloseWrite() error }
)

// CloseRead and CloseWrite pass a half-close on where the connection knows how, and answer whether it did. A request
// that ends with one waits for an answer nobody would send otherwise. Whether the far end heard it is not part of the
// answer, as a flow that has already ended has nothing left to pass on.
func CloseRead(connection any) bool {
	closer, ok := connection.(readCloser)
	if !ok {
		return false
	}
	_ = closer.CloseRead()
	return true
}

func CloseWrite(connection any) bool {
	closer, ok := connection.(writeCloser)
	if !ok {
		return false
	}
	_ = closer.CloseWrite()
	return true
}

// Pipe carries both directions between [near] and [far] and answers what went each way, [fromNear] and [fromFar]
// being what they read, nil the connection. A failure closes both, as the other direction may be blocked on a read.
// A clean end is a half-close, the other direction finishing within [linger], and a connection that cannot half-close is closed.
func (b *Buffers) Pipe(
	near, far net.Conn, fromNear, fromFar io.Reader, linger time.Duration,
) (toFar, toNear int64) {
	if fromNear == nil {
		fromNear = near
	}
	if fromFar == nil {
		fromFar = far
	}
	pass := func(to, from net.Conn, reader io.Reader) int64 {
		count, err := b.Copy(to, reader)
		if err != nil {
			_ = near.Close()
			_ = far.Close()
			return count
		}
		CloseRead(from)
		halved := CloseWrite(to)
		switch {
		case linger > 0:
			until := time.Now().Add(linger)
			_ = to.SetReadDeadline(until)
			_ = from.SetWriteDeadline(until)
		case !halved:
			_ = to.Close()
		}
		return count
	}
	var group sync.WaitGroup
	group.Add(1)
	go func() {
		defer group.Done()
		toFar = pass(far, near, fromNear)
	}()
	toNear = pass(near, far, fromFar)
	group.Wait()
	return toFar, toNear
}
