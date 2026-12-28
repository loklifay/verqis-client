package main

import (
	"bufio"
	"fmt"
	"io"
	"net"
	"strings"
	"time"

	"verqis.local/pqpsk"
)

const uapiTimeout = 5 * time.Second

// socketDevice speaks the UAPI over the socket amneziawg-go opens for the
// interface, one connection per request.
type socketDevice struct {
	path string
}

func (d socketDevice) Peers() ([]pqpsk.Peer, error) {
	var peers []pqpsk.Peer
	err := d.request("get=1\n\n", func(reader *bufio.Reader) error {
		var err error
		peers, err = pqpsk.ParsePeers(reader)
		return err
	})
	return peers, err
}

func (d socketDevice) Set(lines []string) error {
	command := "set=1\n" + strings.Join(lines, "\n") + "\n\n"
	return d.request(command, func(reader *bufio.Reader) error {
		_, err := pqpsk.ParsePeers(reader)
		return err
	})
}

func (d socketDevice) request(command string, read func(*bufio.Reader) error) error {
	connection, err := net.DialTimeout("unix", d.path, uapiTimeout)
	if err != nil {
		return fmt.Errorf("uapi: %w", err)
	}
	defer connection.Close()
	if err := connection.SetDeadline(time.Now().Add(uapiTimeout)); err != nil {
		return err
	}
	if _, err := io.WriteString(connection, command); err != nil {
		return fmt.Errorf("uapi: %w", err)
	}
	return read(bufio.NewReader(connection))
}
