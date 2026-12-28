//go:build linux

package dpi

import (
	"fmt"
	"syscall"

	"golang.org/x/sys/unix"
)

// sendFake writes [decoy] through `SPLICE_F_GIFT` pages, then leaves [real] in
// them, so the retransmission carries the real payload. [settle] runs before the
// rewrite.
func sendFake(raw syscall.RawConn, decoy []byte, real []byte, settle func()) (int, error) {
	pages, err := unix.Mmap(
		-1, 0, len(decoy),
		unix.PROT_READ|unix.PROT_WRITE,
		unix.MAP_PRIVATE|unix.MAP_ANONYMOUS,
	)
	if err != nil {
		return 0, fmt.Errorf("%w: %v", errSocketSetup, err)
	}
	copy(pages, decoy)

	// The kernel holds its own reference to the gifted pages, so unmapping is safe.
	defer func() {
		settle()
		copy(pages, real)
		_ = unix.Munmap(pages)
	}()

	pipe := make([]int, 2)
	if err := unix.Pipe2(pipe, unix.O_CLOEXEC|unix.O_NONBLOCK); err != nil {
		return 0, fmt.Errorf("%w: %v", errSocketSetup, err)
	}
	defer func() {
		_ = unix.Close(pipe[0])
		_ = unix.Close(pipe[1])
	}()

	// Gifted and sent are counted apart, as gifting on top of a partly spliced pipe sends bytes twice.
	gifted, sent := 0, 0
	var failure error

	control := raw.Write(func(descriptor uintptr) bool {
		for sent < len(pages) {
			if gifted == sent {
				count, err := gift(pipe[1], pages[gifted:])
				if err != nil {
					failure = err
					return true
				}
				gifted += count
			}
			count, err := unix.Splice(pipe[0], nil, int(descriptor), nil, gifted-sent, 0)
			if err == unix.EAGAIN {
				return false
			}
			if err != nil {
				failure = err
				return true
			}
			sent += int(count)
		}
		return true
	})
	if control != nil {
		return sent, control
	}
	return sent, failure
}

func gift(pipe int, pages []byte) (int, error) {
	vector := unix.Iovec{Base: &pages[0]}
	vector.SetLen(len(pages))
	return unix.Vmsplice(pipe, []unix.Iovec{vector}, unix.SPLICE_F_GIFT)
}
