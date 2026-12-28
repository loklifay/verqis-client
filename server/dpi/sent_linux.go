//go:build linux

package dpi

import (
	"bytes"
	"encoding/binary"
	"time"

	"golang.org/x/sys/unix"
)

// unsent answers how many bytes the kernel holds that have not been put on the
// wire even once. False where the kernel does not say, as `tcpi_notsent_bytes`
// is newer than some Android kernels.
func unsent(descriptor uintptr) (uint32, bool) {
	info, err := unix.GetsockoptTCPInfo(int(descriptor), unix.IPPROTO_TCP, unix.TCP_INFO)
	if err != nil || info.State != unix.BPF_TCP_ESTABLISHED {
		return 0, false
	}
	return info.Notsent_bytes, true
}

// sentWait is how long a segment written with its own hop limit is given to
// leave before the limit goes back. Past it the trick does nothing, the segment
// leaves later with the socket's limit.
const sentWait = 300 * time.Millisecond

// retransmitWait bounds a decoy held for its repeats, past it the real bytes go anyway.
const retransmitWait = 2 * time.Second

// retransmissions is the connection's count of segments sent again so far.
func retransmissions(control func(func(uintptr)) error) uint32 {
	var total uint32
	_ = control(func(descriptor uintptr) {
		info, err := unix.GetsockoptTCPInfo(int(descriptor), unix.IPPROTO_TCP, unix.TCP_INFO)
		if err == nil {
			total = info.Total_retrans
		}
	})
	return total
}

// waitForRetransmissions holds until the kernel has retransmitted [repeats] more
// segments than at [since], each still the decoy in the gifted pages.
func waitForRetransmissions(control func(func(uintptr)) error, since uint32, repeats int) {
	if repeats <= 0 {
		return
	}
	deadline := time.Now().Add(retransmitWait)
	for retransmissions(control)-since < uint32(repeats) && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
}

func waitUntilSent(control func(func(uintptr)) error) {
	deadline := time.Now().Add(sentWait)
	pause := 500 * time.Microsecond
	for {
		var left uint32
		var known bool
		if control(func(descriptor uintptr) { left, known = unsent(descriptor) }) != nil || !known || left == 0 {
			return
		}
		if time.Now().After(deadline) {
			return
		}
		time.Sleep(pause)
		pause = min(pause*2, 10*time.Millisecond)
	}
}

// driverReports follows the kernel's reports of a driver taking one write off
// the queues. A segment TCP let go of can still wait in a qdisc or driver queue
// and leave with rewritten pages, which [waitUntilSent] cannot tell.
type driverReports struct {
	control func(func(uintptr)) error
	// last is the key of the write's last byte, counted from the first unacknowledged byte.
	last uint32
	seen int
}

const driverReportFlags = unix.SOF_TIMESTAMPING_TX_SOFTWARE | unix.SOF_TIMESTAMPING_SOFTWARE |
	unix.SOF_TIMESTAMPING_OPT_ID | unix.SOF_TIMESTAMPING_OPT_TSONLY

// reportDriver asks for the reports of the [length] bytes written next. False
// where the kernel will not give them.
func reportDriver(control func(func(uintptr)) error, length int) (*driverReports, bool) {
	var queued int
	var failure error
	err := control(func(descriptor uintptr) {
		failure = unix.SetsockoptInt(int(descriptor), unix.SOL_SOCKET, unix.SO_TIMESTAMPING, driverReportFlags)
		if failure != nil {
			return
		}
		if queued, failure = unix.IoctlGetInt(int(descriptor), unix.SIOCOUTQ); failure != nil {
			_ = unix.SetsockoptInt(int(descriptor), unix.SOL_SOCKET, unix.SO_TIMESTAMPING, 0)
		}
	})
	if err != nil || failure != nil || length <= 0 {
		return nil, false
	}
	return &driverReports{control: control, last: uint32(queued + length - 1)}, true
}

// waitFor holds until the driver has taken the write's last byte [count] times.
// Past [sentWait] the pages are rewritten regardless.
func (r *driverReports) waitFor(count int) {
	deadline := time.Now().Add(sentWait)
	pause := 500 * time.Microsecond
	for {
		_ = r.control(func(descriptor uintptr) { r.seen += takenReports(int(descriptor), r.last) })
		if r.seen >= count || time.Now().After(deadline) {
			return
		}
		time.Sleep(pause)
		pause = min(pause*2, 10*time.Millisecond)
	}
}

// stop ends the reports and drops those already queued.
func (r *driverReports) stop() {
	_ = r.control(func(descriptor uintptr) {
		_ = unix.SetsockoptInt(int(descriptor), unix.SOL_SOCKET, unix.SO_TIMESTAMPING, 0)
		takenReports(int(descriptor), r.last)
	})
}

// takenReports reads the socket's error queue dry and counts the reports of a
// driver taking byte [last].
func takenReports(descriptor int, last uint32) int {
	taken := 0
	ancillary := make([]byte, 512)
	for {
		_, length, _, _, err := unix.Recvmsg(descriptor, nil, ancillary, unix.MSG_ERRQUEUE|unix.MSG_DONTWAIT)
		if err != nil {
			return taken
		}
		messages, err := unix.ParseSocketControlMessage(ancillary[:length])
		if err != nil {
			continue
		}
		for _, message := range messages {
			if key, ok := sendReport(message); ok && key >= last {
				taken++
			}
		}
	}
}

// sendReport answers the key of a report that a driver took a write.
func sendReport(message unix.SocketControlMessage) (uint32, bool) {
	header := message.Header
	if !(header.Level == unix.SOL_IP && header.Type == unix.IP_RECVERR) &&
		!(header.Level == unix.SOL_IPV6 && header.Type == unix.IPV6_RECVERR) {
		return 0, false
	}
	var report unix.SockExtendedErr
	if binary.Read(bytes.NewReader(message.Data), binary.NativeEndian, &report) != nil {
		return 0, false
	}
	if report.Origin != unix.SO_EE_ORIGIN_TIMESTAMPING || report.Info != unix.SCM_TSTAMP_SND {
		return 0, false
	}
	return report.Data, true
}
