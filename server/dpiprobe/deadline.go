package dpiprobe

import (
	"net"
	"sync"
	"sync/atomic"
	"time"
)

// Deadlined gives deadlines to a connection that ignores its own, as the one
// xray-core's core.Dial returns does, so [ReadPastFreeze] can tell a stall
// from an end over it. A passed deadline closes the connection, and the read or write it cut short reports a timeout.
func Deadlined(connection net.Conn) net.Conn {
	return &deadlined{Conn: connection}
}

type deadlined struct {
	net.Conn

	mutex   sync.Mutex
	read    *time.Timer
	write   *time.Timer
	expired atomic.Bool
}

func (d *deadlined) SetDeadline(at time.Time) error {
	d.arm(&d.read, at)
	d.arm(&d.write, at)
	return nil
}

func (d *deadlined) SetReadDeadline(at time.Time) error {
	d.arm(&d.read, at)
	return nil
}

func (d *deadlined) SetWriteDeadline(at time.Time) error {
	d.arm(&d.write, at)
	return nil
}

func (d *deadlined) arm(timer **time.Timer, at time.Time) {
	d.mutex.Lock()
	defer d.mutex.Unlock()
	if *timer != nil {
		(*timer).Stop()
		*timer = nil
	}
	if at.IsZero() {
		return
	}
	*timer = time.AfterFunc(time.Until(at), d.expire)
}

func (d *deadlined) expire() {
	d.expired.Store(true)
	_ = d.Conn.Close()
}

func (d *deadlined) Read(buffer []byte) (int, error) {
	count, err := d.Conn.Read(buffer)
	if err != nil && d.expired.Load() {
		return count, errDeadline{}
	}
	return count, err
}

func (d *deadlined) Write(buffer []byte) (int, error) {
	count, err := d.Conn.Write(buffer)
	if err != nil && d.expired.Load() {
		return count, errDeadline{}
	}
	return count, err
}

func (d *deadlined) Close() error {
	d.arm(&d.read, time.Time{})
	d.arm(&d.write, time.Time{})
	return d.Conn.Close()
}

type errDeadline struct{}

func (errDeadline) Error() string   { return "i/o timeout" }
func (errDeadline) Timeout() bool   { return true }
func (errDeadline) Temporary() bool { return true }
