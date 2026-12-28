// Command daemon opens public ports of an AmneziaWG server toward the devices that ask, from inside the server's
// container. The host forwards every port of the pool into it, and this daemon lays the second hop, from the
// container to the device's tunnel address and only toward the address the request came from.
//
//	verqis-portmap -interface awg0 -pool 20000-20999 -policy FILE -state FILE -tag TAG [-public IPv4]
//	verqis-portmap list [-socket PATH]
//	verqis-portmap drop [-socket PATH] tcp|udp PORT
package main

import (
	"errors"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"net/netip"
	"os"
	"os/signal"
	"syscall"
	"time"

	"verqis.local/portmap"
)

// The interface appears some time after the container starts.
const addressWait = 2 * time.Minute

const tick = 15 * time.Second

const exitNotFound = 3

func main() {
	if len(os.Args) > 1 {
		switch os.Args[1] {
		case "list":
			os.Exit(list(os.Args[2:]))
		case "drop":
			os.Exit(drop(os.Args[2:]))
		}
	}
	flags := flag.NewFlagSet("verqis-portmap", flag.ExitOnError)
	interfaceName := flags.String("interface", "awg0", "the tunnel interface")
	pool := flags.String("pool", "", "the delegated ports: single ports and from-to ranges, comma separated")
	policy := flags.String("policy", "", "the file of allowed addresses and their limits")
	state := flags.String("state", "", "the file the leases are kept in")
	tag := flags.String("tag", "", "the prefix of the comment of every rule the daemon owns")
	public := flags.String("public", "", "the public IPv4 address of the server, if known")
	socket := flags.String("socket", portmap.ControlSocket, "the control socket")
	flags.Parse(os.Args[1:])

	if err := run(*interfaceName, *pool, *policy, *state, *tag, *public, *socket); err != nil {
		log.Printf("%v", err)
		os.Exit(1)
	}
}

func run(interfaceName, poolSpec, policy, state, tag, public, socket string) error {
	pool, err := portmap.ParsePool(poolSpec)
	if err != nil {
		return err
	}
	if policy == "" || state == "" {
		return errors.New("-policy and -state are required")
	}
	var publicAddress netip.Addr
	if public != "" {
		if publicAddress, err = netip.ParseAddr(public); err != nil || !publicAddress.Is4() {
			return fmt.Errorf("-public %q is not an IPv4 address", public)
		}
	}
	network, err := waitForNetwork(interfaceName, addressWait)
	if err != nil {
		return err
	}
	table, err := portmap.Open(portmap.Config{
		Interface:  interfaceName,
		Network:    network,
		Pool:       pool,
		Public:     publicAddress,
		PolicyPath: policy,
		StatePath:  state,
		Tag:        tag,
		Runner:     portmap.ExecRunner{},
	})
	if err != nil {
		return err
	}

	apiListener, err := listenTCP(network.Addr(), portmap.APIPort)
	if err != nil {
		return err
	}
	natpmp, err := listenUDP(network.Addr(), portmap.NATPMPPort)
	if err != nil {
		apiListener.Close()
		return err
	}
	if err := os.Remove(socket); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	controlListener, err := net.Listen("unix", socket)
	if err != nil {
		return err
	}
	if err := os.Chmod(socket, 0o600); err != nil {
		controlListener.Close()
		return err
	}
	defer os.Remove(socket)

	api := portmap.NewDeviceServer(table)
	control := &http.Server{Handler: portmap.NewControlHandler(table), ReadHeaderTimeout: 10 * time.Second}
	failed := make(chan error, 3)
	go func() { failed <- api.Serve(apiListener) }()
	go func() { failed <- control.Serve(controlListener) }()
	go func() { failed <- portmap.ServeNATPMP(natpmp, table) }()

	ticker := time.NewTicker(tick)
	defer ticker.Stop()
	stop := make(chan os.Signal, 1)
	signal.Notify(stop, syscall.SIGTERM, syscall.SIGINT)
	log.Printf("listening on the tunnel address, ports %d and %d", portmap.APIPort, portmap.NATPMPPort)
loop:
	for {
		select {
		case <-ticker.C:
			table.Tick()
		case err = <-failed:
			break loop
		case <-stop:
			break loop
		}
	}
	// The rules stay: a restart lays them again from the state, and a device keeps its port.
	api.Close()
	control.Close()
	natpmp.Close()
	if errors.Is(err, http.ErrServerClosed) {
		return nil
	}
	return err
}
