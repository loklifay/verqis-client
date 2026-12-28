package router

// FreeList recycles packet buffers between whoever fills one and whoever copies
// it out, so a hot path does not allocate per packet.
//
// Nothing waits on it: a packet that cannot borrow gets a fresh allocation.
type FreeList struct {
	free chan []byte

	// The minimum capacity of a fresh buffer, so one list serves every packet size.
	least int
}

// NewFreeList keeps up to [depth] buffers of at least [least] bytes each.
func NewFreeList(depth int, least int) *FreeList {
	return &FreeList{free: make(chan []byte, depth), least: least}
}

// Take borrows a buffer of exactly [size] bytes, or makes one when none is free.
func (f *FreeList) Take(size int) []byte {
	select {
	case buffer := <-f.free:
		if cap(buffer) >= size {
			return buffer[:size]
		}
	default:
	}
	return make([]byte, size, max(size, f.least))
}

// Recycle takes a buffer back once its packet has been copied out. A full list
// drops the extra buffer.
func (f *FreeList) Recycle(buffer []byte) {
	select {
	case f.free <- buffer[:0]:
	default:
	}
}

// held is how many buffers are waiting to be borrowed, for the tests.
func (f *FreeList) held() int { return len(f.free) }
