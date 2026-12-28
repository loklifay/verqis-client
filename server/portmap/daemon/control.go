package main

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"strconv"

	"verqis.local/portmap"
)

func list(args []string) int {
	return listTo(os.Stdout, os.Stderr, args)
}

func drop(args []string) int {
	return dropTo(os.Stderr, args)
}

func listTo(out, stderr io.Writer, args []string) int {
	flags := flag.NewFlagSet("list", flag.ContinueOnError)
	flags.SetOutput(stderr)
	socket := flags.String("socket", portmap.ControlSocket, "the control socket")
	if flags.Parse(args) != nil || flags.NArg() != 0 {
		fmt.Fprintln(stderr, "usage: verqis-portmap list [-socket PATH]")
		return 1
	}
	leases, err := portmap.ControlList(*socket)
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	encoder := json.NewEncoder(out)
	encoder.SetIndent("", "  ")
	if err := encoder.Encode(leases); err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	return 0
}

func dropTo(stderr io.Writer, args []string) int {
	flags := flag.NewFlagSet("drop", flag.ContinueOnError)
	flags.SetOutput(stderr)
	socket := flags.String("socket", portmap.ControlSocket, "the control socket")
	usage := func() int {
		fmt.Fprintln(stderr, "usage: verqis-portmap drop [-socket PATH] tcp|udp PORT")
		return 1
	}
	if flags.Parse(args) != nil || flags.NArg() != 2 {
		return usage()
	}
	protocol := portmap.Protocol(flags.Arg(0))
	port, err := strconv.ParseUint(flags.Arg(1), 10, 16)
	if (protocol != portmap.TCP && protocol != portmap.UDP) || err != nil || port == 0 {
		return usage()
	}
	err = portmap.ControlDrop(*socket, protocol, uint16(port))
	switch {
	case err == nil:
		return 0
	case errors.Is(err, portmap.ErrNotFound):
		fmt.Fprintf(stderr, "no lease holds %s %d\n", protocol, port)
		return exitNotFound
	}
	fmt.Fprintln(stderr, err)
	return 1
}
