package xrayprobe

import (
	"context"
	"encoding/binary"
	"io"
	"net"
	"net/netip"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"
	"verqis.local/netkit/resolverprobe"
)

// streamResolver answers every question over TCP with a refusal, which is a
// resolver all the same.
func streamResolver(t *testing.T) netip.AddrPort {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	go func() {
		for {
			accepted, err := listener.Accept()
			if err != nil {
				return
			}
			go answerRefused(accepted)
		}
	}()
	return netip.MustParseAddrPort(listener.Addr().String())
}

// answerRefused answers every question of the connection, as a resolver over
// TCP does (RFC 7766): closing on one left unread resets the connection, and the
// reset can overtake the answer already written.
func answerRefused(connection net.Conn) {
	defer connection.Close()
	for {
		var length [2]byte
		if _, err := io.ReadFull(connection, length[:]); err != nil {
			return
		}
		question := make([]byte, binary.BigEndian.Uint16(length[:]))
		if _, err := io.ReadFull(connection, question); err != nil {
			return
		}
		answer, ok := refusalOf(question)
		if !ok {
			return
		}
		if _, err := connection.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(answer))), answer...)); err != nil {
			return
		}
	}
}

// refusalOf echoes the question, which a client takes as the proof that the
// answer is to it.
func refusalOf(question []byte) ([]byte, bool) {
	var parser dnsmessage.Parser
	header, err := parser.Start(question)
	if err != nil {
		return nil, false
	}
	questions, err := parser.AllQuestions()
	if err != nil {
		return nil, false
	}
	header.Response = true
	header.RCode = dnsmessage.RCodeRefused
	builder := dnsmessage.NewBuilder(nil, header)
	if err := builder.StartQuestions(); err != nil {
		return nil, false
	}
	for _, asked := range questions {
		if err := builder.Question(asked); err != nil {
			return nil, false
		}
	}
	answer, err := builder.Finish()
	return answer, err == nil
}

func TestAResolverIsAskedThroughTheEntranceThatReachesIt(t *testing.T) {
	resolver := streamResolver(t)
	instance := runningCore(t)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	answered, err := ResolverAnswers(ctx, instance, []string{"silent", "open"}, resolver, false)
	if err != nil || !answered {
		t.Errorf("a resolver behind a live entrance read as %v, %v", answered, err)
	}
}

func TestAResolverBehindSilentEntrancesIsNotThere(t *testing.T) {
	resolver := streamResolver(t)
	instance := runningCore(t)
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()

	answered, err := ResolverAnswers(ctx, instance, []string{"silent"}, resolver, false)
	if err != nil || answered {
		t.Errorf("a resolver behind a blackhole read as %v, %v", answered, err)
	}
	if _, err := ResolverAnswers(ctx, instance, nil, resolver, false); err == nil {
		t.Error("a core asked through no entrance answered")
	}
}

// datagramResolver answers every question over UDP with a refusal, and listens
// on no stream at all.
func datagramResolver(t *testing.T) netip.AddrPort {
	t.Helper()
	socket, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = socket.Close() })
	go func() {
		buffer := make([]byte, 1<<16)
		for {
			size, from, err := socket.ReadFrom(buffer)
			if err != nil {
				return
			}
			if answer, ok := refusalOf(buffer[:size]); ok {
				_, _ = socket.WriteTo(answer, from)
			}
		}
	}()
	return netip.MustParseAddrPort(socket.LocalAddr().String())
}

func TestADatagramQuestionGoesAsUDPThroughTheEntrance(t *testing.T) {
	instance := runningCore(t)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	answered, err := ResolverAnswers(ctx, instance, []string{"silent", "open"}, datagramResolver(t), true)
	if err != nil || !answered {
		t.Errorf("a resolver over UDP behind a live entrance read as %v, %v", answered, err)
	}

	quiet, cancelQuiet := context.WithTimeout(context.Background(), time.Second)
	defer cancelQuiet()
	if answered, _ := ResolverAnswers(quiet, instance, []string{"open"}, streamResolver(t), true); answered {
		t.Error("a datagram question was answered by a resolver that listens only on TCP")
	}
}

func TestANameIsLookedUpThroughTheEntranceThatReachesIt(t *testing.T) {
	resolver := streamResolver(t)
	instance := runningCore(t)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	side, err := Lookup(ctx, instance, []string{"silent", "open"}, resolver, "example.org")
	if err != nil {
		t.Fatal(err)
	}
	if side.Status != resolverprobe.StatusAnswered || side.RCode != int(dnsmessage.RCodeRefused) {
		t.Errorf("a resolver behind a live entrance read as %+v", side)
	}
}

func TestALookupThroughNoEntranceIsRefused(t *testing.T) {
	if _, err := Lookup(context.Background(), runningCore(t), nil, netip.MustParseAddrPort("192.0.2.53:53"), "example.org"); err == nil {
		t.Error("a core asked through no entrance answered")
	}
}
