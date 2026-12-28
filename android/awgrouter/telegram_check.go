package awgrouter

import (
	"context"
	"encoding/json"
	"errors"
	"net"
	"net/netip"

	"verqis.local/netkit/telegram"

	"verqis-awg-router/direct"
)

// TelegramCheckMillis is the budget of one whole check, above the time the check gives itself.
const TelegramCheckMillis int32 = 90_000

// CheckTelegram asks every datacenter through the endpoints `{"fronting": [], "workers": [], "community": []}`
// on the network [run] holds and answers a JSON array of [telegram.Reach].
// Ending [run] ends the check with an error.
func (p *StrategyProbe) CheckTelegram(run int64, endpoints string) (string, error) {
	var asked telegram.Endpoints
	if err := json.Unmarshal([]byte(endpoints), &asked); err != nil {
		return "", err
	}
	check := p.runOf(run)
	if check == nil || check.ctx.Err() != nil {
		return "", errCheckEnded
	}
	if check.network == 0 && p.network != nil {
		return "", errors.New("there is no network to check on")
	}
	dialer := probeDialer{dialer: check.dialer, resolve: func(ctx context.Context, host string) ([]netip.Addr, error) {
		return p.resolve(ctx, check.network, host)
	}}
	reaches := telegram.New(dialer, asked, nil).Check(check.ctx)
	if p.runOf(run) == nil {
		return "", errCheckEnded
	}
	document, err := json.Marshal(reaches)
	if err != nil {
		return "", err
	}
	return string(document), nil
}

var errCheckEnded = errors.New("the check was ended")

// probeDialer resolves on the network a check holds and dials on it.
type probeDialer struct {
	dialer  *direct.Dialer
	resolve func(ctx context.Context, host string) ([]netip.Addr, error)
}

func (d probeDialer) Dial(ctx context.Context, hostport string) (net.Conn, error) {
	host, port, err := endpointOf(hostport)
	if err != nil {
		return nil, err
	}
	addresses, err := d.resolve(ctx, host)
	if err != nil {
		return nil, err
	}
	return dialAny(ctx, d.dialer, addresses, port)
}
