package portmap

import (
	"encoding/binary"
	"errors"
	"net"
	"net/netip"
	"time"
)

// NATPMPPort is where devices reach NAT-PMP (RFC 6886) on the tunnel address.
const NATPMPPort = 5351

const (
	natpmpSuccess            = 0
	natpmpUnsupportedVersion = 1
	natpmpNotAuthorized      = 2
	natpmpNetworkFailure     = 3
	natpmpOutOfResources     = 4
	natpmpUnsupportedOpcode  = 5
)

// AnswerNATPMP builds the answer to one request from a device, or nil when
// the packet gets none.
func (t *Table) AnswerNATPMP(packet []byte, caller netip.Addr) []byte {
	if len(packet) < 2 {
		return nil
	}
	seconds := uint32(t.Uptime() / time.Second)
	version, opcode := packet[0], packet[1]
	if version != 0 {
		// RFC 6886 section 3.5 gives this answer opcode 0, whatever was asked.
		return binary.BigEndian.AppendUint32([]byte{0, 0, 0, natpmpUnsupportedVersion}, seconds)
	}
	switch {
	case opcode >= 128:
		return nil
	case opcode == 0:
		answer := binary.BigEndian.AppendUint32([]byte{0, 128, 0, natpmpSuccess}, seconds)
		public := t.Public()
		if !public.Is4() {
			answer[3] = natpmpNetworkFailure
			return append(answer, 0, 0, 0, 0)
		}
		address := public.As4()
		return append(answer, address[:]...)
	case opcode == 1 || opcode == 2:
		if len(packet) < 12 {
			return nil
		}
		return t.answerMapping(packet, caller, seconds)
	}
	answer := append([]byte(nil), packet...)
	for len(answer) < 4 {
		answer = append(answer, 0)
	}
	answer[1] |= 128
	binary.BigEndian.PutUint16(answer[2:4], natpmpUnsupportedOpcode)
	return answer
}

func (t *Table) answerMapping(packet []byte, caller netip.Addr, seconds uint32) []byte {
	opcode := packet[1]
	protocol := UDP
	if opcode == 2 {
		protocol = TCP
	}
	internal := binary.BigEndian.Uint16(packet[4:6])
	suggested := binary.BigEndian.Uint16(packet[6:8])
	requested := binary.BigEndian.Uint32(packet[8:12])
	answer := func(result uint16, external uint16, lifetime uint32) []byte {
		out := []byte{0, 128 + opcode}
		out = binary.BigEndian.AppendUint16(out, result)
		out = binary.BigEndian.AppendUint32(out, seconds)
		out = binary.BigEndian.AppendUint16(out, internal)
		out = binary.BigEndian.AppendUint16(out, external)
		return binary.BigEndian.AppendUint32(out, lifetime)
	}

	if requested == 0 {
		if err := t.Unmap(caller, protocol, internal); err != nil {
			return answer(resultOf(err), 0, 0)
		}
		return answer(natpmpSuccess, 0, 0)
	}
	if internal == 0 {
		return answer(natpmpOutOfResources, 0, 0)
	}
	lifetime := min(uint32(NATPMPLifetimeCap/time.Second), requested)
	lease, err := t.Map(caller, protocol, internal, suggested, time.Duration(lifetime)*time.Second)
	if err != nil {
		return answer(resultOf(err), 0, 0)
	}
	return answer(natpmpSuccess, lease.External, lifetime)
}

func resultOf(err error) uint16 {
	switch {
	case errors.Is(err, ErrForbidden):
		return natpmpNotAuthorized
	case errors.Is(err, ErrLimit), errors.Is(err, ErrExhausted):
		return natpmpOutOfResources
	}
	return natpmpNetworkFailure
}

// ServeNATPMP answers until the connection is closed, packets from outside the tunnel network get nothing.
func ServeNATPMP(connection *net.UDPConn, table *Table) error {
	buffer := make([]byte, 1100)
	for {
		size, from, err := connection.ReadFromUDPAddrPort(buffer)
		if err != nil {
			if errors.Is(err, net.ErrClosed) {
				return nil
			}
			return err
		}
		caller := from.Addr().Unmap()
		if !table.isDevice(caller) {
			continue
		}
		if answer := table.AnswerNATPMP(buffer[:size], caller); answer != nil {
			if _, err := connection.WriteToUDPAddrPort(answer, from); err != nil {
				table.config.Logf("a NAT-PMP answer was not sent: %v", err)
			}
		}
	}
}
