package awgrouter

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"slices"
	"time"

	"verqis-awg-router/awg"
	"verqis-awg-router/classify"
	"verqis-awg-router/direct"
	"verqis-awg-router/resolve"
	"verqis-awg-router/router"
	"verqis-awg-router/socks"
	"verqis.local/dpi"

	"verqis.local/netkit/crashes"
	"verqis.local/netkit/failover"
	"verqis.local/netkit/proxyport"
	"verqis.local/netkit/race"
)

// StartProxy raises a session that hands traffic over on a local port instead of taking the device onto a tun interface.
// It asks the system for nothing (no VpnService, consent dialog or routes), so an application unaware of the port goes out as before, by design of the mode.
// An empty configuration raises the local session with no tunnel, and policy and resolverUpstream are the tun session's documents.
func (r *Router) StartProxy(
	listen string,
	user string,
	password string,
	mtu int32,
	addresses string,
	configuration string,
	policy string,
	resolverUpstream string,
) (failure error) {
	defer crashes.Caught(&failure)
	where, err := netip.ParseAddrPort(listen)
	if err != nil {
		return fmt.Errorf("the proxy listener has no address to open: %w", err)
	}

	r.mutex.Lock()
	defer r.mutex.Unlock()

	if r.running {
		return errAlreadyRunning
	}
	r.portRefused = false
	tunnelled := configuration != ""
	rules, local, err := readPolicy(policy, addresses, tunnelled)
	if err != nil {
		return err
	}
	if tunnelled && mtu <= 0 {
		return fmt.Errorf("the tunnel was given no MTU")
	}
	// This session answers no names of its own, so the transport of the policy is unused.
	upstream, err := readUpstream(resolverUpstream, resolve.Plain)
	if err != nil {
		return err
	}

	r.configuration = configuration
	r.mtu = int(mtu)
	r.local = local
	r.dialer = direct.NewDialer(protectorAdapter{r.protector})
	r.reach = router.NewReach(local, bypassProbe(r.dialer.Reaches))
	r.reach.Measure()

	r.classifyBy(policy, rules, nil, tunnelled)

	if tunnelled {
		r.inner = router.NewDevice(interfaceName, int(mtu))
		// There is no demultiplexer, so every packet the engine decrypts belongs to this stack.
		r.netstack, err = awg.NewNetstack(local, int(mtu), noRegistry{}, r.inner)
		if err != nil {
			r.tearDown()
			return err
		}
		netstack := r.netstack
		r.inner.SetDeliver(r.deliverPastOurOwn(func(buffer []byte, offset int) error {
			netstack.Inject(buffer[offset:])
			return nil
		}))
		r.tunnel, err = awg.Start(awg.Options{
			Device:        r.inner,
			Configuration: configuration,
			Protector:     protectorAdapter{r.protector},
			Binder:        binderAdapter{r.binder},
			Entries:       r.entries,
			EntryDoor:     r.entryDoor,
			Log:           r.log,
		})
		if err != nil {
			r.tearDown()
			return err
		}
	}

	route := &proxyRoute{
		classifier: r.classifier,
		netstack:   r.netstack,
		dialer:     r.dialer,
		upstream:   upstream,
		ipv6:       slices.ContainsFunc(local, netip.Addr.Is6),
		log:        r.log,
	}
	if r.telegram = r.raiseTelegram(rules, nil); r.telegram != nil {
		route.telegram = r.telegram
	}
	r.proxyRoute = route
	r.proxy = &socks.Server{
		Port: proxyport.Port{
			Listen:   where,
			User:     user,
			Password: password,
			Log:      r.log,
			Own:      local,
			OnLink:   r.classifier.InLocalNetwork,
		},
		Route: route,
	}
	if err = r.proxy.Start(); err != nil {
		r.proxy = nil
		r.tearDown()
		r.portRefused = !errors.Is(err, proxyport.ErrNoPassword)
		return err
	}
	r.readPort.Store(r.proxy)

	r.running = true
	if tunnelled {
		r.log("the proxy port is open on " + Version)
	} else {
		r.log("the proxy port is open on " + Version + " with no tunnel behind it")
	}
	r.log(fmt.Sprintf(
		"flows nobody named go %s, with a bypass strategy: %t",
		rules.Default, !rules.Strategy.Empty(),
	))
	return nil
}

// ProxyPortRefused is whether the last StartProxy failed because its listener
// did not open, so the app does not blame the server for a port taken after its check.
func (r *Router) ProxyPortRefused() bool {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	return r.portRefused
}

// ProxyAddress is where the port ended up, as text, or empty while no proxy session runs.
func (r *Router) ProxyAddress() string {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	if r.proxy == nil {
		return ""
	}
	return r.proxy.Address().String()
}

// ProxySent and ProxyReceived are what has crossed the port, as two calls since gomobile cannot carry a structure here.
func (r *Router) ProxySent() int64 {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	if r.proxy == nil {
		return 0
	}
	return int64(r.proxy.Volume().Sent)
}

func (r *Router) ProxyReceived() int64 {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	if r.proxy == nil {
		return 0
	}
	return int64(r.proxy.Volume().Received)
}

// AdmitProxyGuest lets another user and password in at the port until a moment, zero for as long as it is open.
// [local] opens the network the device stands in to that guest. An error names no credentials.
func (r *Router) AdmitProxyGuest(id, user, password string, untilUnixMillis int64, local bool) (failure error) {
	defer crashes.Caught(&failure)
	port := r.readPort.Load()
	if port == nil {
		return proxyport.ErrPortClosed
	}
	invited := proxyport.Guest{ID: id, User: user, Password: password, Local: local}
	if untilUnixMillis > 0 {
		invited.Until = time.UnixMilli(untilUnixMillis)
	}
	return port.Admit(invited)
}

// RevokeProxyGuest ends an invitation with everything open on it.
func (r *Router) RevokeProxyGuest(id string) bool {
	port := r.readPort.Load()
	return port != nil && port.Revoke(id)
}

// ProxyClients is how many addresses hold a flow open on the port, without
// the mutex.
func (r *Router) ProxyClients() int64 {
	port := r.readPort.Load()
	if port == nil {
		return 0
	}
	return int64(port.Clients())
}

// noRegistry is the conntrack a session with no demultiplexer does not need.
type noRegistry struct{}

func (noRegistry) RegisterSlow(router.Flow) {}
func (noRegistry) ForgetSlow(router.Flow)   {}

// proxyRoute is where a flow that arrived on the port goes, decided by the same classifier as the tun session.
type proxyRoute struct {
	classifier *classify.Classifier
	netstack   *awg.Netstack
	dialer     *direct.Dialer
	upstream   []netip.AddrPort
	// ipv6 is a tunnel-side stack an AAAA answer can be dialled from.
	ipv6 bool
	log  func(string)

	// device resolves a name past the tunnel, and nil is the device's own resolver.
	device func(ctx context.Context, name string) ([]netip.Addr, error)

	// order is the configuration's resolvers as they last answered.
	order failover.Order[netip.AddrPort]

	stages dpi.Stages

	// telegram is nil unless the session asked for the relay.
	telegram direct.Telegram

	// insideDial stands in for the tunnel in a test, and nil is the tunnel.
	insideDial func(ctx context.Context, network string, destination netip.AddrPort) (net.Conn, error)
}

// Resolve applies the name rule of the flow before DNS, and only unmatched names use the default.
// A name past the tunnel is asked of the device, so the address rules read the answer the flow goes to.
func (p *proxyRoute) Resolve(ctx context.Context, network string, where socks.Target) (socks.Answer, error) {
	direction := p.classifier.DirectionFor(where.Name, netip.AddrPortFrom(netip.Addr{}, where.Port), protocolOf(network))
	if direction == router.DirectionBlock {
		return socks.Answer{}, proxyport.ErrRefused
	}
	if direction.PastTheTunnel() {
		found, err := p.resolveOnDevice(ctx, where.Name)
		return socks.Answer{Addresses: found}, err
	}
	found, err := p.lookup(ctx, where.Name)
	return socks.Answer{Addresses: found, Inside: true}, err
}

func protocolOf(network string) uint8 {
	if network == "udp" {
		return router.ProtocolUDP
	}
	return router.ProtocolTCP
}

func (p *proxyRoute) resolveOnDevice(ctx context.Context, name string) ([]netip.Addr, error) {
	resolve := p.device
	if resolve == nil {
		resolve = func(ctx context.Context, name string) ([]netip.Addr, error) {
			return net.DefaultResolver.LookupNetIP(ctx, "ip", name)
		}
	}
	found, err := resolve(ctx, name)
	if err != nil {
		return nil, err
	}
	if len(found) == 0 {
		return nil, errNothingAnswered
	}
	unmapped := make([]netip.Addr, len(found))
	for index, address := range found {
		unmapped[index] = address.Unmap()
	}
	return unmapped, nil
}

// goingTo keeps the addresses of name the rules send to the side direction is on.
// Past the tunnel, whether a learned rung applies the bypass is per address, as it is learned per family.
func (p *proxyRoute) goingTo(
	name string, direction router.Direction, protocol uint8, port uint16, addresses []netip.Addr,
) []netip.Addr {
	var kept []netip.Addr
	for _, address := range addresses {
		if sameSide(p.classifier.DirectionFor(name, netip.AddrPortFrom(address, port), protocol), direction) {
			kept = append(kept, address)
		}
	}
	return kept
}

func sameSide(one, other router.Direction) bool {
	return one == other || one.PastTheTunnel() && other.PastTheTunnel()
}

// pastTheTunnel returns where a flow that the first address of answer sent past the tunnel is dialled:
// the device's addresses of the name that the rules send the same way, else that first one, so a flow never changes sides twice.
func (p *proxyRoute) pastTheTunnel(
	ctx context.Context, where socks.Target, direction router.Direction, protocol uint8, answer socks.Answer,
) ([]netip.Addr, error) {
	if !where.Named() {
		return []netip.Addr{where.Address}, nil
	}
	found := answer.Addresses
	var err error
	if answer.Inside || len(found) == 0 {
		found, err = p.resolveOnDevice(ctx, where.Name)
	}
	if kept := p.goingTo(where.Name, direction, protocol, where.Port, found); len(kept) > 0 {
		return kept, nil
	}
	if len(answer.Addresses) > 0 {
		return answer.Addresses[:1], nil
	}
	if err != nil {
		return nil, err
	}
	return nil, fmt.Errorf("%w: no address of the name goes the way it was sent", proxyport.ErrRefused)
}

// Open is where the policy is applied and the flow is handed to one of the two
// ways out.
func (p *proxyRoute) Open(
	ctx context.Context,
	network string,
	where socks.Target,
	answer socks.Answer,
) (net.Conn, error) {
	addresses := answer.Addresses
	var address netip.Addr
	if len(addresses) > 0 {
		address = addresses[0]
	}
	protocol := protocolOf(network)
	direction := p.classifier.DirectionFor(where.Name, netip.AddrPortFrom(address, where.Port), protocol)
	if direction == router.DirectionBlock {
		return nil, proxyport.ErrRefused
	}
	if direction == router.DirectionTunnel {
		if p.netstack == nil && p.insideDial == nil {
			return nil, fmt.Errorf("%w: this session holds no tunnel", proxyport.ErrRefused)
		}
		// Asked again when the address in hand did not come from this side: the stack inside is dialled by address.
		if where.Named() && (!address.IsValid() || !answer.Inside) {
			inside, err := p.lookup(ctx, where.Name)
			if err != nil && (!address.IsValid() || ctx.Err() != nil) {
				return nil, err
			}
			// An answer the rules send another way, or none, keeps the deciding address, so the flow changes sides once.
			if err == nil {
				switch p.classifier.DirectionFor(where.Name, netip.AddrPortFrom(inside[0], where.Port), protocol) {
				case router.DirectionBlock:
					return nil, proxyport.ErrRefused
				case router.DirectionTunnel:
					addresses = inside
				default:
					if !address.IsValid() {
						addresses = inside
					}
				}
			}
		}
		if len(addresses) == 0 {
			return nil, fmt.Errorf("%w: nothing answered for the target", proxyport.ErrRefused)
		}
		// Past the first, only what the rules send in too: no side changes.
		if kept := p.goingTo(where.Name, router.DirectionTunnel, protocol, where.Port, addresses); len(kept) > 0 {
			addresses = kept
		} else {
			addresses = addresses[:1]
		}
		if network == "udp" {
			if !proxyport.Allows(ctx, addresses[0], true) {
				return nil, proxyport.ErrRefused
			}
			return p.dialInside(ctx, network, netip.AddrPortFrom(addresses[0], where.Port))
		}
		return race.Dial(ctx, addresses, func(ctx context.Context, address netip.Addr) (net.Conn, error) {
			if !proxyport.Allows(ctx, address, true) {
				return nil, proxyport.ErrRefused
			}
			return p.dialInside(ctx, network, netip.AddrPortFrom(address, where.Port))
		})
	}

	// Past the tunnel the device resolves the name, and the address dialled is one the rules were asked about.
	addresses, err := p.pastTheTunnel(ctx, where, direction, protocol, answer)
	if err != nil {
		return nil, err
	}
	if network == "udp" {
		if !proxyport.Allows(ctx, addresses[0], false) {
			return nil, proxyport.ErrRefused
		}
		target := netip.AddrPortFrom(addresses[0], where.Port)
		connection, err := p.dialer.DialContext(ctx, network, target.String())
		if err != nil || p.classifier.DirectionFor(where.Name, target, protocol) != router.DirectionDirectDPI {
			return connection, err
		}
		// A datagram is written as the stack writes one, since the stream wrapper would hold a DTLS hello for a TLS one.
		strategy, mark := p.classifier.MarkedStrategyFor(where.Name, target, protocol)
		stage := p.stageOf(target.Addr(), protocol, mark)
		stage.Decide()
		var refuses func([]byte) bool
		if strategy.BlockQUIC {
			refuses = dpi.IsQUICInitial
		}
		return dpi.NewDatagramConn(connection, strategy, refuses, p.log, stage.Counts()), nil
	}
	// By address alone, as Telegram dials: a name there is a site of its own.
	if p.telegram != nil && !where.Named() && proxyport.Allows(ctx, addresses[0], false) {
		if dc, ok := p.telegram.Match(addresses[0]); ok {
			return p.throughTelegram(ctx, dc, where, addresses), nil
		}
	}
	return p.dialPast(ctx, where, addresses)
}

// dialPast opens a stream past the tunnel. Each address is written the way its
// own family learned, and only the winner is decided on its stage.
func (p *proxyRoute) dialPast(ctx context.Context, where socks.Target, addresses []netip.Addr) (net.Conn, error) {
	const network, protocol = "tcp", router.ProtocolTCP
	connection, err := race.Dial(ctx, addresses, func(ctx context.Context, address netip.Addr) (net.Conn, error) {
		if !proxyport.Allows(ctx, address, false) {
			return nil, proxyport.ErrRefused
		}
		target := netip.AddrPortFrom(address, where.Port)
		if p.classifier.DirectionFor(where.Name, target, protocol) != router.DirectionDirectDPI {
			return p.dialer.DialContext(ctx, network, target.String())
		}
		strategy, mark := p.classifier.MarkedStrategyFor(where.Name, target, protocol)
		connection, err := p.dialer.DialSegmented(ctx, network, target.String(), strategy.MaxSegment, p.log)
		if err != nil {
			return nil, err
		}
		stage := p.stageOf(address, protocol, mark)
		// Wrapped before anything is written, as the bypass acts on the first payload.
		return staged{Conn: dpi.NewConn(connection, strategy, where.Name, p.log, stage.Counts()), stage: stage}, nil
	})
	if won, ok := connection.(staged); ok {
		won.stage.Decide()
		return won.Conn, nil
	}
	return connection, err
}

// staged is a connection a race dialled with the bypass, until it won.
type staged struct {
	net.Conn
	stage *dpi.Stage
}

func (p *proxyRoute) stageOf(target netip.Addr, protocol uint8, mark string) *dpi.Stage {
	path, _ := classify.PathOf(target, protocol)
	return p.stages.For(path.String(), mark)
}
