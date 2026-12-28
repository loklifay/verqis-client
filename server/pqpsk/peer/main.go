// Command peer answers the post-quantum exchange inside the container of an AmneziaWG server: it listens on the
// server's tunnel address alone, gives every client an ephemeral peer with an ML-KEM preshared key, keeps those peers
// in step with the interface, and never changes the installation peers.
package main

import (
	"flag"
	"fmt"
	"log"
	"net"
	"net/netip"
	"os"
	"os/signal"
	"strconv"
	"syscall"
	"time"

	"verqis.local/pqpsk"
	"verqis.local/pqpsk/ephemeral"
)

// The interface appears some time after the container starts.
const addressWait = 2 * time.Minute

func main() {
	interfaceName := flag.String("interface", "awg0", "the tunnel interface")
	port := flag.Int("port", pqpsk.Port, "the port inside the tunnel")
	ledger := flag.String("ledger", "", "where the accounting reads ephemeral peers from")
	flag.Parse()

	if err := run(*interfaceName, *port, *ledger); err != nil {
		log.Printf("%v", err)
		os.Exit(1)
	}
}

func run(interfaceName string, port int, ledger string) error {
	address, err := waitForAddress(interfaceName, addressWait)
	if err != nil {
		return err
	}
	listener, err := listen(address, port)
	if err != nil {
		return err
	}
	defer listener.Close()

	if ledger != "" {
		if err := os.WriteFile(ledger, nil, 0o600); err != nil {
			log.Printf("the ledger was not cleared: %v", err)
		}
	}
	registry := ephemeral.NewRegistry(
		socketDevice{path: "/var/run/amneziawg/" + interfaceName + ".sock"},
		ledger,
		time.Now,
	)
	stopKeeping := make(chan struct{})
	go registry.Keep(stopKeeping)

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, syscall.SIGTERM, syscall.SIGINT)
	go func() {
		<-stop
		listener.Close()
	}()

	log.Printf("listening on the tunnel address, port %d", port)
	err = ephemeral.Serve(listener, registry)
	close(stopKeeping)
	if dropped := registry.DropAll(); dropped != nil {
		log.Printf("stopping: %v", dropped)
	}
	return err
}

// listen refuses the unspecified address: a peer reachable from outside the
// tunnel would be a new port on the server, which is what the whole exchange
// exists to avoid.
func listen(address netip.Addr, port int) (net.Listener, error) {
	if !address.IsValid() || address.IsUnspecified() {
		return nil, fmt.Errorf("refusing to listen on %v", address)
	}
	return net.Listen("tcp", net.JoinHostPort(address.String(), strconv.Itoa(port)))
}

func waitForAddress(interfaceName string, limit time.Duration) (netip.Addr, error) {
	deadline := time.Now().Add(limit)
	for {
		if found, err := net.InterfaceByName(interfaceName); err == nil {
			if addresses, err := found.Addrs(); err == nil {
				if address, ok := tunnelAddress(addresses); ok {
					return address, nil
				}
			}
		}
		if time.Now().After(deadline) {
			return netip.Addr{}, fmt.Errorf("%s has no IPv4 address", interfaceName)
		}
		time.Sleep(time.Second)
	}
}

// tunnelAddress is the IPv4 address of the interface: the one every client
// config derives its gateway from.
func tunnelAddress(addresses []net.Addr) (netip.Addr, bool) {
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
		if parsed.Is4() && !parsed.IsUnspecified() && !parsed.IsLoopback() {
			return parsed, true
		}
	}
	return netip.Addr{}, false
}
