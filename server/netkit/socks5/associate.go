package socks5

import (
	"io"
	"net"
	"net/netip"
)

// Associate answers UDP ASSOCIATE on [control]: it checks who may send, opens the caller's socket on [listen], tells
// the caller where it is and hands both to [serve], whose answer ends what it started. The association lives as long
// as [control], as a datagram has no notion of a flow that is over. [serve] is each side's own.
func Associate(
	control net.Conn, where Target, listen netip.Addr,
	serve func(caller *net.UDPConn, sender *Sender) (end func()),
) {
	sender, err := SenderFor(control, where)
	if err != nil {
		_ = WriteReply(control, ReplyNotAllowed, netip.AddrPort{})
		return
	}
	caller, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IP(listen.AsSlice())})
	if err != nil {
		_ = WriteReply(control, ReplyGeneralFailure, netip.AddrPort{})
		return
	}
	defer caller.Close()

	bound, ok := caller.LocalAddr().(*net.UDPAddr)
	if !ok {
		_ = WriteReply(control, ReplyGeneralFailure, netip.AddrPort{})
		return
	}
	if err = WriteReply(control, ReplySucceeded, bound.AddrPort()); err != nil {
		return
	}

	end := serve(caller, sender)
	// Nothing is expected on the control connection again, reading it is how its end is noticed.
	_, _ = io.Copy(io.Discard, control)
	end()
}

// ReadDatagrams hands [forward] each datagram [caller] reads from [sender]
// until the socket closes, dropping malformed ones and those of anybody else.
// The body lies in [buffer], so [forward] is done with it when it returns.
func ReadDatagrams(caller *net.UDPConn, sender *Sender, buffer []byte, forward func(where Target, body []byte)) {
	for {
		count, from, err := caller.ReadFromUDPAddrPort(buffer)
		if err != nil {
			return
		}
		where, body, err := ParseDatagram(buffer[:count])
		if err != nil || !sender.Claim(from) {
			continue
		}
		forward(where, body)
	}
}
