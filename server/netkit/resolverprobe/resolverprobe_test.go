package resolverprobe

import (
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"

	"verqis.local/netkit/exchange"
)

// reply answers [question] as a resolver would, with [code].
func reply(t *testing.T, question []byte, code dnsmessage.RCode) []byte {
	t.Helper()
	var parser dnsmessage.Parser
	header, err := parser.Start(question)
	if err != nil {
		t.Fatal(err)
	}
	header.Response = true
	header.RCode = code
	builder := dnsmessage.NewBuilder(nil, header)
	packed, err := builder.Finish()
	if err != nil {
		t.Fatal(err)
	}
	return packed
}

// resolver serves datagrams on a loopback port. [answer] decides what each
// question gets back, nil for nothing.
func resolver(t *testing.T, answer func(question []byte) [][]byte) net.Conn {
	t.Helper()
	server, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = server.Close() })
	go func() {
		buffer := make([]byte, 1500)
		for {
			size, from, err := server.ReadFrom(buffer)
			if err != nil {
				return
			}
			for _, packet := range answer(append([]byte(nil), buffer[:size]...)) {
				_, _ = server.WriteTo(packet, from)
			}
		}
	}()
	client, err := net.Dial("udp", server.LocalAddr().String())
	if err != nil {
		t.Fatal(err)
	}
	return client
}

func within(t *testing.T, limit time.Duration) context.Context {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), limit)
	t.Cleanup(cancel)
	return ctx
}

func TestAResolverThatAnswersIsThere(t *testing.T) {
	connection := resolver(t, func(question []byte) [][]byte {
		return [][]byte{reply(t, question, dnsmessage.RCodeSuccess)}
	})

	if err := Ask(within(t, 5*time.Second), connection, false); err != nil {
		t.Fatalf("an answering resolver read as %v", err)
	}
}

func TestARefusalStillComesFromAResolver(t *testing.T) {
	connection := resolver(t, func(question []byte) [][]byte {
		return [][]byte{reply(t, question, dnsmessage.RCodeRefused)}
	})

	if err := Ask(within(t, 5*time.Second), connection, false); err != nil {
		t.Fatalf("a refusal read as %v", err)
	}
}

func TestASilentResolverIsNotThere(t *testing.T) {
	connection := resolver(t, func([]byte) [][]byte { return nil })

	started := time.Now()
	err := Ask(within(t, 300*time.Millisecond), connection, false)
	if !errors.Is(err, ErrSilent) {
		t.Fatalf("silence read as %v", err)
	}
	if waited := time.Since(started); waited > 2*time.Second {
		t.Fatalf("the probe outlived its context by %v", waited)
	}
}

func TestAnAnswerToAnotherQuestionIsNotTaken(t *testing.T) {
	connection := resolver(t, func(question []byte) [][]byte {
		stale := append([]byte(nil), question...)
		binary.BigEndian.PutUint16(stale, binary.BigEndian.Uint16(question)+1)
		return [][]byte{reply(t, stale, dnsmessage.RCodeSuccess)}
	})

	if err := Ask(within(t, 300*time.Millisecond), connection, false); !errors.Is(err, ErrSilent) {
		t.Fatalf("an answer to somebody else's question read as %v", err)
	}
}

func TestALostDatagramIsAskedAgain(t *testing.T) {
	asked := 0
	connection := resolver(t, func(question []byte) [][]byte {
		asked++
		if asked == 1 {
			return nil
		}
		return [][]byte{reply(t, question, dnsmessage.RCodeSuccess)}
	})

	if err := Ask(within(t, exchange.Resend+2*time.Second), connection, false); err != nil {
		t.Fatalf("a question lost once read as %v", err)
	}
}

func TestAStreamCarriesTheLengthPrefix(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	go func() {
		accepted, err := listener.Accept()
		if err != nil {
			return
		}
		defer accepted.Close()
		var length [2]byte
		if _, err := io.ReadFull(accepted, length[:]); err != nil {
			return
		}
		question := make([]byte, binary.BigEndian.Uint16(length[:]))
		if _, err := io.ReadFull(accepted, question); err != nil {
			return
		}
		answer := reply(t, question, dnsmessage.RCodeServerFailure)
		_, _ = accepted.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(answer))), answer...))
	}()
	connection, err := net.Dial("tcp", listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}

	if err := Ask(within(t, 5*time.Second), connection, true); err != nil {
		t.Fatalf("an answer over a stream read as %v", err)
	}
}
