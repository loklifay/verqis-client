package main

import (
	"fmt"
	"net"
	"net/netip"
	"time"
)

// listenTCP and listenUDP refuse the unspecified address: an API reachable
// from outside the tunnel would let anyone ask for ports.
func listenTCP(address netip.Addr, port uint16) (net.Listener, error) {
	if !address.IsValid() || address.IsUnspecified() {
		return nil, fmt.Errorf("refusing to listen on %v", address)
	}
	return net.Listen("tcp", netip.AddrPortFrom(address, port).String())
}

func listenUDP(address netip.Addr, port uint16) (*net.UDPConn, error) {
	if !address.IsValid() || address.IsUnspecified() {
		return nil, fmt.Errorf("refusing to listen on %v", address)
	}
	return net.ListenUDP("udp", net.UDPAddrFromAddrPort(netip.AddrPortFrom(address, port)))
}

func waitForNetwork(interfaceName string, limit time.Duration) (netip.Prefix, error) {
	deadline := time.Now().Add(limit)
	for {
		if found, err := net.InterfaceByName(interfaceName); err == nil {
			if addresses, err := found.Addrs(); err == nil {
				if network, ok := tunnelNetwork(addresses); ok {
					return network, nil
				}
			}
		}
		if time.Now().After(deadline) {
			return netip.Prefix{}, fmt.Errorf("%s has no IPv4 address", interfaceName)
		}
		time.Sleep(time.Second)
	}
}

// tunnelNetwork is the IPv4 address of the interface with the length of the
// subnet the devices are numbered from.
func tunnelNetwork(addresses []net.Addr) (netip.Prefix, bool) {
	for _, address := range addresses {
		network, ok := address.(*net.IPNet)
		if !ok {
			continue
		}
		parsed, ok := netip.AddrFromSlice(network.IP)
		if !ok {
			continue
		}
		parsed = parsed.Unmap()
		ones, bits := network.Mask.Size()
		if parsed.Is4() && !parsed.IsUnspecified() && !parsed.IsLoopback() && (bits == 32 || bits == 128) {
			if bits == 128 {
				ones -= 96
			}
			return netip.PrefixFrom(parsed, ones), true
		}
	}
	return netip.Prefix{}, false
}
