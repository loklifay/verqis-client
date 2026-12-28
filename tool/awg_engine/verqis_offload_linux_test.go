// Copied into tun/ by tool/awg_engine_patch.dart.
package tun

import (
	"testing"

	"gvisor.dev/gvisor/pkg/tcpip/header"
)

func TestVerqisDroppedGROItemClearsVirtioNetHdr(t *testing.T) {
	packets := [][]byte{
		flipTCP4Checksum(tcp4Packet(ip4PortA, ip4PortB, header.TCPFlagAck, 100, 1)),
		tcp4Packet(ip4PortA, ip4PortB, header.TCPFlagAck, 100, 101),
		tcp4Packet(ip4PortA, ip4PortB, header.TCPFlagAck, 100, 201),
	}
	for i := range virtioNetHdrLen {
		packets[0][i] = 0xAB
	}

	table := newTCPGROTable()
	toWrite := make([]int, 0, len(packets))
	if err := handleGRO(packets, virtioNetHdrLen, table, newUDPGROTable(), false, &toWrite); err != nil {
		t.Fatal(err)
	}
	if toWrite[0] != 0 {
		t.Fatal("the packet with the bad checksum is not written first")
	}
	for i, b := range packets[0][:virtioNetHdrLen] {
		if b != 0 {
			t.Fatalf("virtioNetHdr[%d] = 0x%x, want 0", i, b)
		}
	}
}
