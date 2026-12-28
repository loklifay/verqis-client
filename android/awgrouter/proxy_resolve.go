package awgrouter

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"slices"
	"time"

	"golang.org/x/net/dns/dnsmessage"
	"verqis.local/netkit/dnswire"
	"verqis.local/netkit/exchange"
	"verqis.local/netkit/failover"

	"verqis-awg-router/resolve"
)

// How long one resolver is given before the next one is tried. It covers both
// the datagram and, when that answer is truncated, the stream asked after it.
const resolverTimeout = 4 * time.Second

// How long the other family is waited for once one has given an address (RFC 8305),
// so a resolver that drops AAAA does not cost every name its whole timeout.
// An answer without an address starts no wait, so an empty AAAA does not cut off the A.
const resolutionDelay = 50 * time.Millisecond

// The largest answer read off a datagram socket. A longer one comes back with
// the truncation bit set and is asked again over a stream.
const maxAnswer = 1500

// lookup asks the resolvers of the configuration about a name through the tunnel, for a flow that goes into it.
// It does not use [net.Resolver], which reads a missing /etc/resolv.conf and would send the query by a socket this session did not choose.
func (p *proxyRoute) lookup(ctx context.Context, name string) ([]netip.Addr, error) {
	if len(p.upstream) == 0 {
		return nil, errors.New("this session was given no resolver")
	}
	// The next resolver is asked beside a silent first one, so a new name does not wait out its whole timeout.
	addresses, _, err := failover.Ask(ctx, &p.order, p.upstream, failover.Stagger,
		func(ctx context.Context, server netip.AddrPort) ([]netip.Addr, error) {
			return p.askEvery(ctx, server, name)
		})
	if err == nil && len(addresses) == 0 {
		err = errNothingAnswered
	}
	if err != nil {
		p.log("a name could not be resolved inside the tunnel: " + err.Error())
		return nil, err
	}
	return addresses, nil
}

var (
	errNothingAnswered = errors.New("nothing answered for the name")
	errUnanswered      = errors.New("the resolver failed or refused the name")
)

// networkChanged forgets which resolvers failed: on the new network they may answer.
func (p *proxyRoute) networkChanged() { p.order.Reset() }

// askEvery asks server for the IPv4 addresses of name and, when the stack inside the tunnel holds an IPv6 address, the IPv6 ones too, IPv4 first.
// A server that answered with nothing has answered and keeps its place, while one that failed or refused has not and the next is asked.
func (p *proxyRoute) askEvery(ctx context.Context, server netip.AddrPort, name string) ([]netip.Addr, error) {
	kinds := []dnsmessage.Type{dnsmessage.TypeA}
	if p.ipv6 {
		kinds = append(kinds, dnsmessage.TypeAAAA)
	}
	return eachFamily(ctx, kinds, func(ctx context.Context, kind dnsmessage.Type) ([]netip.Addr, error) {
		answer, err := p.ask(ctx, server, name, kind)
		if err == nil && dnswire.Unanswered(answer) {
			err = errUnanswered
		}
		if err != nil {
			return nil, err
		}
		return addressesIn(answer, kind), nil
	})
}

// eachFamily asks for every one of kinds at once and keeps, in order, what answered within resolutionDelay of the first answer with an address.
// With no address it fails if any family did, as an empty A beside a failed AAAA says nothing of the AAAA.
func eachFamily(
	ctx context.Context,
	kinds []dnsmessage.Type,
	ask func(context.Context, dnsmessage.Type) ([]netip.Addr, error),
) ([]netip.Addr, error) {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()

	type family struct {
		index     int
		addresses []netip.Addr
		err       error
	}
	answers := make(chan family, len(kinds))
	for index, kind := range kinds {
		go func() {
			addresses, err := ask(ctx, kind)
			answers <- family{index: index, addresses: addresses, err: err}
		}()
	}

	found := make([][]netip.Addr, len(kinds))
	var failures []error
	var grace <-chan time.Time
	answered := false
collect:
	for range kinds {
		select {
		case got := <-answers:
			if got.err != nil {
				failures = append(failures, got.err)
				continue
			}
			answered = true
			found[got.index] = got.addresses
			if grace == nil && len(got.addresses) > 0 {
				grace = time.After(resolutionDelay)
			}
		case <-grace:
			break collect
		}
	}
	addresses := slices.Concat(found...)
	if !answered || (len(addresses) == 0 && len(failures) > 0) {
		return nil, errors.Join(failures...)
	}
	return addresses, nil
}

func (p *proxyRoute) ask(
	ctx context.Context,
	server netip.AddrPort,
	name string,
	kind dnsmessage.Type,
) ([]byte, error) {
	query, err := resolve.Query(name, kind)
	if err != nil {
		return nil, err
	}

	// One budget and one cancellation cover both attempts, so a stream after a truncated datagram has no wait of its own.
	ctx, cancel := context.WithTimeout(ctx, resolverTimeout)
	defer cancel()
	deadline := time.Now().Add(resolverTimeout)

	answer, err := p.askOver(ctx, "udp", server, query, deadline)
	if err == nil && truncated(answer) {
		// The resolver set the truncation bit, so the question is asked again over a stream.
		return p.askOver(ctx, "tcp", server, query, deadline)
	}
	return answer, err
}

func (p *proxyRoute) askOver(
	ctx context.Context,
	network string,
	server netip.AddrPort,
	query []byte,
	deadline time.Time,
) ([]byte, error) {
	connection, err := p.dialInside(ctx, network, server)
	if err != nil {
		return nil, err
	}
	defer connection.Close()
	if err = connection.SetDeadline(deadline); err != nil {
		return nil, err
	}
	return exchange.Over(ctx, connection, func(connection net.Conn) ([]byte, error) {
		return resolve.ExchangeOver(ctx, network, connection, query, maxAnswer)
	})
}

// truncated answers whether a response set the TC bit, which a resolver does in
// place of cutting an answer that does not fit a datagram.
func truncated(answer []byte) bool {
	var parser dnsmessage.Parser
	header, err := parser.Start(answer)
	return err == nil && header.Truncated
}

// addressesIn reads the addresses of the kind that was asked for out of an
// answer, in the order the resolver gave them.
func addressesIn(answer []byte, kind dnsmessage.Type) []netip.Addr {
	_, records := resolve.Records(answer)
	var addresses []netip.Addr
	for _, record := range records {
		if record.Address.Is4() == (kind == dnsmessage.TypeA) {
			addresses = append(addresses, record.Address)
		}
	}
	return addresses
}

// dialInside opens one socket inside the tunnel, to a resolver or for a flow.
func (p *proxyRoute) dialInside(ctx context.Context, network string, destination netip.AddrPort) (net.Conn, error) {
	if p.insideDial != nil {
		return p.insideDial(ctx, network, destination)
	}
	if p.netstack == nil {
		return nil, errors.New("this session holds no tunnel")
	}
	if network == "tcp" {
		return p.netstack.DialTunnel(ctx, destination)
	}
	return p.netstack.DialDatagram(ctx, destination)
}
