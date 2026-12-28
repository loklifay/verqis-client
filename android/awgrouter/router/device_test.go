package router

import (
	"os"
	"testing"

	"github.com/amnezia-vpn/amneziawg-go/v3/tun"
)

func TestReadPutsThePacketAtTheOffset(t *testing.T) {
	device := NewDevice("awg0", 1280)
	defer device.Close()

	packet := []byte{0x45, 0x00, 0x00, 0x14, 0xde, 0xad}
	if !device.Send(packet) {
		t.Fatal("a packet was dropped by an empty queue")
	}

	buffers := [][]byte{make([]byte, Offset+1280)}
	sizes := make([]int, 1)
	count, err := device.Read(buffers, sizes, Offset)
	if err != nil || count != 1 {
		t.Fatalf("read = %d, %v", count, err)
	}
	if sizes[0] != len(packet) {
		t.Fatalf("size = %d, want %d", sizes[0], len(packet))
	}
	if got := buffers[0][Offset : Offset+sizes[0]]; string(got) != string(packet) {
		t.Errorf("packet = % x", got)
	}
	for _, byteBefore := range buffers[0][:Offset] {
		if byteBefore != 0 {
			t.Fatal("the headroom was written into")
		}
	}
}

func TestSendDropsRatherThanBlocks(t *testing.T) {
	device := NewDevice("awg0", 1280)
	defer device.Close()

	packet := []byte{0x45, 0x00}
	for range queueDepth {
		if !device.Send(packet) {
			t.Fatal("the queue refused a packet before it was full")
		}
	}
	if device.Send(packet) {
		t.Error("a full queue accepted a packet")
	}
}

func TestSendKeepsItsOwnCopy(t *testing.T) {
	device := NewDevice("awg0", 1280)
	defer device.Close()

	packet := []byte{0x45, 0x00, 0x01}
	device.Send(packet)
	packet[2] = 0xff

	buffers := [][]byte{make([]byte, Offset+1280)}
	sizes := make([]int, 1)
	device.Read(buffers, sizes, Offset)

	if buffers[0][Offset+2] != 0x01 {
		t.Error("the packet followed the buffer it was read from")
	}
}

func TestARecycledBufferCarriesNothingOfTheLastPacket(t *testing.T) {
	device := NewDevice("awg0", 1280)
	defer device.Close()

	buffers := [][]byte{make([]byte, Offset+1280)}
	sizes := make([]int, 1)

	long := make([]byte, 64)
	for index := range long {
		long[index] = 0xaa
	}
	device.Send(long)
	device.Read(buffers, sizes, Offset)

	short := []byte{0x45, 0x00, 0x01}
	device.Send(short)
	device.Read(buffers, sizes, Offset)

	if sizes[0] != len(short) {
		t.Fatalf("read %d bytes, want %d", sizes[0], len(short))
	}
	for index, value := range buffers[0][Offset : Offset+sizes[0]] {
		if value != short[index] {
			t.Fatalf("byte %d is %#x, want %#x", index, value, short[index])
		}
	}
}

func TestBorrowAndQueueCarryTheBufferThatWasWritten(t *testing.T) {
	device := NewDevice("awg0", 1280)
	defer device.Close()

	packet := []byte{0x45, 0x00, 0x01}
	carried := device.Borrow(len(packet))
	copy(carried, packet)
	if !device.Queue(carried) {
		t.Fatal("the queue refused a packet")
	}

	buffers := [][]byte{make([]byte, Offset+1280)}
	sizes := make([]int, 1)
	device.Read(buffers, sizes, Offset)

	if sizes[0] != len(packet) {
		t.Fatalf("read %d bytes, want %d", sizes[0], len(packet))
	}
	for index, value := range buffers[0][Offset : Offset+sizes[0]] {
		if value != packet[index] {
			t.Fatalf("byte %d is %#x, want %#x", index, value, packet[index])
		}
	}
}

func TestADroppedPacketGivesItsBufferBack(t *testing.T) {
	device := NewDevice("awg0", 1280)
	defer device.Close()

	packet := []byte{0x45, 0x00}
	for range queueDepth {
		if !device.Send(packet) {
			t.Fatal("the queue refused a packet before it was full")
		}
	}

	held := device.free.held()
	carried := device.Borrow(len(packet))
	if device.Queue(carried) {
		t.Fatal("a full queue accepted a packet")
	}
	if device.free.held() <= held {
		t.Error("the buffer of a dropped packet was not given back")
	}
}

func TestQueueAfterCloseGivesTheBufferBack(t *testing.T) {
	device := NewDevice("awg0", 1280)
	device.Close()

	held := device.free.held()
	if device.Queue(device.Borrow(3)) {
		t.Error("a closed device accepted a packet")
	}
	if device.free.held() <= held {
		t.Error("the buffer of a refused packet was not given back")
	}
}

func TestTheFreeListIsRefilledByReading(t *testing.T) {
	device := NewDevice("awg0", 1280)
	defer device.Close()

	buffers := [][]byte{make([]byte, Offset+1280)}
	sizes := make([]int, 1)
	packet := make([]byte, 1280)

	for range queueDepth * 2 {
		if !device.Send(packet) {
			t.Fatal("a packet was dropped by a queue nothing is holding")
		}
		device.Read(buffers, sizes, Offset)
	}
	if device.free.held() == 0 {
		t.Error("nothing was returned to the free list")
	}
}

func TestWriteHandsOverTheBufferAndItsOffset(t *testing.T) {
	var delivered []byte
	device := NewDevice("awg0", 1280)
	device.SetDeliver(func(buffer []byte, offset int) error {
		delivered = append([]byte(nil), buffer[offset:]...)
		return nil
	})
	defer device.Close()

	buffer := make([]byte, Offset+4)
	copy(buffer[Offset:], []byte{0x60, 0x01, 0x02, 0x03})

	count, err := device.Write([][]byte{buffer}, Offset)
	if err != nil || count != 1 {
		t.Fatalf("write = %d, %v", count, err)
	}
	if string(delivered) != string([]byte{0x60, 0x01, 0x02, 0x03}) {
		t.Errorf("delivered = % x", delivered)
	}
}

func TestReadAfterCloseSaysSo(t *testing.T) {
	device := NewDevice("awg0", 1280)
	device.Close()

	buffers := [][]byte{make([]byte, Offset+1280)}
	if _, err := device.Read(buffers, make([]int, 1), Offset); err != os.ErrClosed {
		t.Errorf("error = %v, want %v", err, os.ErrClosed)
	}
	if device.Send([]byte{0x45}) {
		t.Error("a closed device accepted a packet")
	}
}

func TestTheDeviceIsWhatAmneziaWGExpects(t *testing.T) {
	var device tun.Device = NewDevice("awg0", 1280)
	defer device.Close()

	if name, _ := device.Name(); name != "awg0" {
		t.Errorf("name = %q", name)
	}
	if mtu, _ := device.MTU(); mtu != 1280 {
		t.Errorf("mtu = %d", mtu)
	}
	if event := <-device.Events(); event != tun.EventUp {
		t.Errorf("the device did not come up: %v", event)
	}
	if device.File() != nil {
		t.Error("a device with no descriptor answered with one")
	}
}
