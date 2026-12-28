package awgrouter

import (
	"context"
	"net"
	"net/netip"

	"verqis.local/netkit/proxyport"
	"verqis.local/netkit/relay"
	"verqis.local/netkit/telegram"

	"verqis-awg-router/classify"
	"verqis-awg-router/socks"
)

// raiseTelegram is nil unless the session asked for the relay. A nil resolver
// leaves its names to the device.
func (r *Router) raiseTelegram(rules classify.Rules, resolver exchanger) *telegram.Relay {
	if !rules.TelegramRelay {
		return nil
	}
	r.log("the telegram relay is on")
	return telegram.New(
		telegramDialer{dialer: r.dialer, resolver: resolver},
		telegram.Endpoints{
			Fronting:  rules.TelegramFronting,
			Workers:   rules.TelegramWorkers,
			Community: rules.TelegramCommunity,
		},
		r.log,
	)
}

var replayBuffers = relay.NewBuffers(32 * 1024)

// throughTelegram is the near end of a pipe the relay serves, for a flow bound
// past the tunnel to an address of datacenter [dc]. What turns out not to be
// Telegram goes on to [addresses] as any other flow, with the bytes already read.
func (p *proxyRoute) throughTelegram(ctx context.Context, dc int, where socks.Target, addresses []netip.Addr) net.Conn {
	near, far := net.Pipe()
	// The context given ends with the dial, and the flow with its near end.
	flow, leave := context.WithCancel(context.WithoutCancel(ctx))
	go func() {
		defer leave()
		_, _, unclaimed := p.telegram.Serve(flow, dc, netip.AddrPortFrom(addresses[0], where.Port), far)
		if unclaimed == nil {
			return
		}
		defer far.Close()
		dialing, cancel := context.WithTimeout(flow, proxyport.OpenTimeout)
		remote, err := p.dialPast(dialing, where, addresses)
		cancel()
		if err != nil {
			return
		}
		defer remote.Close()
		stop := context.AfterFunc(flow, func() { _ = remote.Close() })
		defer stop()
		if _, err := remote.Write(unclaimed); err != nil {
			return
		}
		replayBuffers.Pipe(far, remote, far, remote, 0)
	}()
	return &telegramFlow{Conn: near, leave: leave}
}

// telegramFlow calls off an endpoint still being looked for once its caller leaves.
type telegramFlow struct {
	net.Conn
	leave context.CancelFunc
}

func (f *telegramFlow) Close() error {
	f.leave()
	return f.Conn.Close()
}
