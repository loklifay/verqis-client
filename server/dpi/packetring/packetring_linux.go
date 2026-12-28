//go:build linux

// Package packetring reads the frames of one link through a ring the kernel fills as they pass, for the stands.
// A plain packet socket copies a frame only when read, by which time shared gifted pages hold the real bytes.
package packetring

import (
	"fmt"
	"net"
	"sync/atomic"
	"unsafe"

	"golang.org/x/sys/unix"
)

// frameSize holds the headers and the start of a handshake, where the name is:
// a frame of an offloaded segment is cut short, not dropped.
const frameSize = 1 << 12

// Ring is a capture of every frame on one link, in either direction.
type Ring struct {
	socket int
	cooked bool
	frames []byte
	count  int
	next   int
}

// Open starts capturing on the link named [name]. [cooked] answers frames from
// the network header on, else from the link header.
func Open(name string, cooked bool) (*Ring, error) {
	link, err := net.InterfaceByName(name)
	if err != nil {
		return nil, err
	}
	kind := unix.SOCK_RAW
	if cooked {
		kind = unix.SOCK_DGRAM
	}
	socket, err := unix.Socket(unix.AF_PACKET, kind, int(htons(unix.ETH_P_ALL)))
	if err != nil {
		return nil, err
	}
	ring := &Ring{socket: socket, cooked: cooked}
	if err := ring.setUp(link.Index); err != nil {
		_ = unix.Close(socket)
		return nil, err
	}
	return ring, nil
}

func (r *Ring) setUp(index int) error {
	if err := unix.SetsockoptInt(r.socket, unix.SOL_PACKET, unix.PACKET_VERSION, unix.TPACKET_V2); err != nil {
		return err
	}
	request := unix.TpacketReq{Block_size: 1 << 16, Block_nr: 64, Frame_size: frameSize}
	request.Frame_nr = request.Block_size / request.Frame_size * request.Block_nr
	if err := unix.SetsockoptTpacketReq(r.socket, unix.SOL_PACKET, unix.PACKET_RX_RING, &request); err != nil {
		return err
	}
	frames, err := unix.Mmap(r.socket, 0, int(request.Block_size*request.Block_nr), unix.PROT_READ|unix.PROT_WRITE, unix.MAP_SHARED)
	if err != nil {
		return err
	}
	r.frames, r.count = frames, int(request.Frame_nr)
	return unix.Bind(r.socket, &unix.SockaddrLinklayer{Protocol: htons(unix.ETH_P_ALL), Ifindex: index})
}

type Frame struct {
	// Data is what the ring kept of it, valid until [Release].
	Data []byte
	// Length is the frame's whole length, which [Data] may fall short of.
	Length int
	// Outgoing says the frame left through the link rather than came in.
	Outgoing bool

	header *unix.Tpacket2Hdr
}

// Release hands the frame's slot back to the kernel.
func (f Frame) Release() { atomic.StoreUint32(&f.header.Status, unix.TP_STATUS_KERNEL) }

// Next waits for the next frame.
func (r *Ring) Next() (Frame, error) {
	slot := r.frames[r.next*frameSize : (r.next+1)*frameSize]
	header := (*unix.Tpacket2Hdr)(unsafe.Pointer(&slot[0]))
	for atomic.LoadUint32(&header.Status)&unix.TP_STATUS_USER == 0 {
		ready := []unix.PollFd{{Fd: int32(r.socket), Events: unix.POLLIN}}
		if _, err := unix.Poll(ready, 100); err != nil && err != unix.EINTR {
			return Frame{}, fmt.Errorf("packetring: %w", err)
		}
	}
	r.next = (r.next + 1) % r.count
	// The link-layer address follows the header at TPACKET_ALIGN alignment.
	address := (*unix.RawSockaddrLinklayer)(unsafe.Pointer(&slot[(unix.SizeofTpacket2Hdr+15)&^15]))
	start := int(header.Mac)
	if r.cooked {
		start = int(header.Net)
	}
	return Frame{
		Data:     slot[start : start+int(header.Snaplen)],
		Length:   int(header.Len),
		Outgoing: address.Pkttype == unix.PACKET_OUTGOING,
		header:   header,
	}, nil
}

// Close ends the capture.
func (r *Ring) Close() error {
	_ = unix.Munmap(r.frames)
	return unix.Close(r.socket)
}

func htons(value uint16) uint16 { return value<<8 | value>>8 }
