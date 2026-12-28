package resolverprobe

import (
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"math/rand/v2"
	"net"
	"net/netip"
	"slices"

	"golang.org/x/net/dns/dnsmessage"

	"verqis.local/netkit/dnswire"
	"verqis.local/netkit/exchange"
)

// Answer is what one resolver said about one name: success when either
// address question succeeded, otherwise the code of the first back in asking
// order, every address of both families, and what each question got.
type Answer struct {
	RCode     dnsmessage.RCode
	Addresses []netip.Addr
	IPv4      Family
	IPv6      Family
}

// Family is how one address question came back, a zero Family never did.
// Truncated is an answer that did not fit its packet, so what it lacks proves
// nothing.
type Family struct {
	Answered  bool
	RCode     dnsmessage.RCode
	Truncated bool
}

// Lookup asks [connection] for the IPv4 and IPv6 addresses of [name] together
// and waits for both responses or for [ctx] to end, when one response is an answer.
// The connection is closed when Lookup returns, as with [Ask].
func Lookup(ctx context.Context, connection net.Conn, name string, stream bool) (Answer, error) {
	found, err := lookup(ctx, connection, name, stream, func() {})
	if err != nil {
		return Answer{}, err
	}
	return answerOf(found)
}

// Resolve is [Lookup] over a connection of its own. A truncated datagram sends
// both questions again over a stream by the same way (RFC 7766 §5), beside the
// datagrams still awaited.
func Resolve(ctx context.Context, resolver netip.AddrPort, dial Dial, stream bool, name string) (Answer, error) {
	connection, err := dial(ctx, networkOf(stream), resolver)
	if err != nil {
		return Answer{}, err
	}
	if stream {
		return Lookup(ctx, connection, name, true)
	}
	datagrams, complete := context.WithCancel(ctx)
	defer complete()
	var retried chan []*response
	found, err := lookup(datagrams, connection, name, false, func() {
		if retried != nil {
			return
		}
		retried = make(chan []*response, 1)
		go func() {
			whole := overStream(ctx, resolver, dial, name)
			if !slices.Contains(whole, nil) {
				complete()
			}
			retried <- whole
		}()
	})
	if err != nil {
		return Answer{}, err
	}
	if retried != nil {
		for index, whole := range <-retried {
			if whole != nil {
				found[index] = whole
			}
		}
	}
	return answerOf(found)
}

// overStream holds nil for each question the stream brought no answer to.
func overStream(ctx context.Context, resolver netip.AddrPort, dial Dial, name string) []*response {
	none := make([]*response, len(addressTypes))
	connection, err := dial(ctx, networkOf(true), resolver)
	if err != nil {
		return none
	}
	found, err := lookup(ctx, connection, name, true, func() {})
	if err != nil {
		return none
	}
	return found
}

func networkOf(stream bool) string {
	if stream {
		return "tcp"
	}
	return "udp"
}

var addressTypes = []dnsmessage.Type{dnsmessage.TypeA, dnsmessage.TypeAAAA}

// lookup gives the response to each of [addressTypes], nil for one that never
// came, and calls [truncated] on its own goroutine for every one cut short.
func lookup(ctx context.Context, connection net.Conn, name string, stream bool, truncated func()) ([]*response, error) {
	defer connection.Close()
	ids := make([]uint16, len(addressTypes))
	var queries []byte
	var packets, questions [][]byte
	for index, kind := range addressTypes {
		ids[index] = uint16(rand.Uint32())
		query, err := dnswire.Query(ids[index], name, kind, 0)
		if err != nil {
			return nil, fmt.Errorf("the name is not one a resolver takes: %w", err)
		}
		questions = append(questions, query)
		if stream {
			query = append(binary.BigEndian.AppendUint16(nil, uint16(len(query))), query...)
		}
		queries = append(queries, query...)
		packets = append(packets, query)
	}

	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	stop := context.AfterFunc(ctx, func() { _ = connection.Close() })
	defer stop()

	// A stream takes both questions at once (RFC 7766 §6.2.1.1), a datagram socket sends each on its own.
	if stream {
		if _, err := connection.Write(queries); err != nil {
			return nil, fmt.Errorf("the question was not sent: %w", err)
		}
	} else {
		for _, packet := range packets {
			if _, err := connection.Write(packet); err != nil {
				return nil, fmt.Errorf("the question was not sent: %w", err)
			}
			go exchange.Resending(ctx, connection, packet)
		}
	}

	responses := make(chan response, len(addressTypes))
	go collect(connection, ids, questions, stream, responses)

	found := make([]*response, len(addressTypes))
	for range addressTypes {
		select {
		case got, open := <-responses:
			if !open {
				return found, nil
			}
			found[got.index] = &got
			if got.truncated {
				truncated()
			}
		case <-ctx.Done():
			return found, nil
		}
	}
	return found, nil
}

type response struct {
	index     int
	code      dnsmessage.RCode
	truncated bool
	addresses []netip.Addr
}

func answerOf(found []*response) (Answer, error) {
	answer := Answer{}
	answered := false
	families := []*Family{&answer.IPv4, &answer.IPv6}
	for index, got := range found {
		if got == nil {
			continue
		}
		*families[index] = Family{Answered: true, RCode: got.code, Truncated: got.truncated}
		if !answered || got.code == dnsmessage.RCodeSuccess {
			answer.RCode = got.code
		}
		answered = true
		answer.Addresses = append(answer.Addresses, got.addresses...)
	}
	if !answered {
		return Answer{}, ErrSilent
	}
	return answer, nil
}

// collect hands over each response to one of [questions], whose identifiers
// [ids] are, once and closes [into] when the connection ends.
func collect(connection net.Conn, ids []uint16, questions [][]byte, stream bool, into chan<- response) {
	defer close(into)
	seen := make([]bool, len(ids))
	buffer := make([]byte, 1<<16)
	for {
		size, err := readOne(connection, buffer, stream)
		if err != nil {
			return
		}
		var parser dnsmessage.Parser
		header, err := parser.Start(buffer[:size])
		if err != nil || !header.Response {
			continue
		}
		index := indexOf(ids, header.ID)
		if index < 0 || seen[index] || !dnswire.Matches(questions[index], header, &parser) {
			continue
		}
		seen[index] = true
		into <- response{index: index, code: header.RCode, truncated: header.Truncated, addresses: addressesOf(&parser)}
	}
}

func indexOf(ids []uint16, id uint16) int {
	for index, candidate := range ids {
		if candidate == id {
			return index
		}
	}
	return -1
}

// addressesOf reads the address records of the answer section, whichever name
// they stand under: a CNAME chain ends in them.
func addressesOf(parser *dnsmessage.Parser) []netip.Addr {
	var addresses []netip.Addr
	for _, record := range dnswire.AnswerRecords(parser) {
		addresses = append(addresses, record.Address)
	}
	return addresses
}

// Statuses of a [Side], as the client reads them.
const (
	StatusAnswered = "answered"
	StatusSilent   = "silent"

	// The resolver could not be reached at all: no way to send the question.
	StatusFailed = "failed"

	// Nobody to ask: the network named no resolver.
	StatusNone = "none"
)

// Side is one resolver's answer about a name in the shape every engine reports
// it in.
type Side struct {
	Resolver  string   `json:"resolver,omitempty"`
	Status    string   `json:"status"`
	RCode     int      `json:"rcode"`
	Addresses []string `json:"addresses,omitempty"`

	// Each address question's own code, absent for one that never came back.
	RCodeA    *int `json:"rcodeA,omitempty"`
	RCodeAAAA *int `json:"rcodeAAAA,omitempty"`

	// Some address may be missing: an answer was cut short and a stream did not
	// bring the whole one.
	Truncated bool `json:"truncated,omitempty"`
}

// Dial opens a connection of [network], "udp" or "tcp", to [resolver] the way
// the caller needs: through a tunnel, through a core, or past both.
type Dial func(ctx context.Context, network string, resolver netip.AddrPort) (net.Conn, error)

// Port is where a resolver named by its address alone listens.
const Port = 53

// Report asks the resolver at [resolver] about [name] and says what came of
// it. An invalid [resolver] is nobody to ask. [stream] asks over TCP alone.
func Report(ctx context.Context, resolver netip.AddrPort, dial Dial, stream bool, name string) Side {
	if !resolver.IsValid() {
		return Side{Status: StatusNone}
	}
	resolver = netip.AddrPortFrom(resolver.Addr().Unmap(), resolver.Port())
	side := Side{Resolver: resolver.Addr().String()}
	answer, err := Resolve(ctx, resolver, dial, stream, name)
	switch {
	case err == nil:
		side.Status = StatusAnswered
		side.RCode = int(answer.RCode)
		side.RCodeA = answer.IPv4.code()
		side.RCodeAAAA = answer.IPv6.code()
		side.Truncated = answer.IPv4.Truncated || answer.IPv6.Truncated
		for _, address := range answer.Addresses {
			side.Addresses = append(side.Addresses, address.Unmap().String())
		}
	case errors.Is(err, ErrSilent):
		side.Status = StatusSilent
	default:
		side.Status = StatusFailed
	}
	return side
}

func (f Family) code() *int {
	if !f.Answered {
		return nil
	}
	code := int(f.RCode)
	return &code
}
