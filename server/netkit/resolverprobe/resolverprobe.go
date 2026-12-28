// Package resolverprobe asks a resolver over a connection the caller opened
// the way it needs: through a tunnel, through a core, or bound to one interface.
// [Ask] counts any response, a refusal and a failure included. [Lookup] wants what it says about a name.
package resolverprobe

import (
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"math/rand/v2"
	"net"

	"golang.org/x/net/dns/dnsmessage"

	"verqis.local/netkit/dnswire"
	"verqis.local/netkit/exchange"
)

// probeName is reserved by IANA and interesting to no filter.
const probeName = "example.com"

// ErrSilent is a resolver that sent nothing back before the time ran out.
var ErrSilent = errors.New("the resolver did not answer")

// Ask sends one question over [connection] and waits until a response to it
// comes back or [ctx] ends. [stream] is DNS over TCP, with its length prefix.
// The connection is closed when Ask returns: a core's has no deadlines, and closing it ends a waiting read.
func Ask(ctx context.Context, connection net.Conn, stream bool) error {
	defer connection.Close()
	id := uint16(rand.Uint32())
	query, err := dnswire.Query(id, probeName, dnsmessage.TypeA, 0)
	if err != nil {
		return err
	}
	if stream {
		query = append(binary.BigEndian.AppendUint16(nil, uint16(len(query))), query...)
	}

	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	stop := context.AfterFunc(ctx, func() { _ = connection.Close() })
	defer stop()

	if _, err := connection.Write(query); err != nil {
		return fmt.Errorf("the question was not sent: %w", err)
	}
	if !stream {
		go exchange.Resending(ctx, connection, query)
	}

	answered := make(chan error, 1)
	go func() { answered <- read(connection, id, stream) }()
	select {
	case err := <-answered:
		return err
	case <-ctx.Done():
		return ErrSilent
	}
}

// read skips what is not a response to [id]: a datagram socket may still hold
// the answer to somebody's earlier question.
func read(connection net.Conn, id uint16, stream bool) error {
	buffer := make([]byte, 1<<16)
	for {
		size, err := readOne(connection, buffer, stream)
		if err != nil {
			return fmt.Errorf("%w: %v", ErrSilent, err)
		}
		var parser dnsmessage.Parser
		header, err := parser.Start(buffer[:size])
		if err != nil || !header.Response || header.ID != id {
			if stream {
				return fmt.Errorf("%w: the stream carried no response to the question", ErrSilent)
			}
			continue
		}
		return nil
	}
}

func readOne(connection net.Conn, buffer []byte, stream bool) (int, error) {
	if !stream {
		return connection.Read(buffer)
	}
	if _, err := io.ReadFull(connection, buffer[:2]); err != nil {
		return 0, err
	}
	size := int(binary.BigEndian.Uint16(buffer[:2]))
	if _, err := io.ReadFull(connection, buffer[:size]); err != nil {
		return 0, err
	}
	return size, nil
}
