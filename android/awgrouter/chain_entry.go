package awgrouter

import (
	"github.com/amnezia-vpn/amneziawg-go/v3/device"

	"verqis-awg-router/awg"
	"verqis-awg-router/direct"
	"verqis.local/netkit/crashes"
	"verqis.local/netkit/proxyport"
	"verqis.local/netkit/wghop"
)

// ChainEntry is the WireGuard-family servers an XRay core of the same process
// goes through: the core dials loopback ports, and what comes to the door of a
// server opens inside it.
type ChainEntry struct {
	hops  []wghop.Hop
	named []door
	stack *wghop.Stack
	doors []*proxyport.Port
}

// door is a port of the server at [hop].
type door struct {
	hop            int
	port           uint16
	user, password string
}

func NewChainEntry() *ChainEntry { return &ChainEntry{} }

// Add names one more server, as [Router.AddEntry] does. A server no core goes
// through has a [port] of zero.
func (c *ChainEntry) Add(
	configuration string, addresses string, mtu int32, port int32, user string, password string,
) (failure error) {
	defer crashes.Caught(&failure)
	hop, err := hopOf(configuration, addresses, mtu)
	if err != nil {
		return err
	}
	if port != 0 {
		c.named = append(c.named, door{hop: len(c.hops), port: uint16(port), user: user, password: password})
	}
	c.hops = append(c.hops, hop)
	return nil
}

// Start raises the added servers on sockets [protector] keeps out of the
// tunnel, and opens their doors.
func (c *ChainEntry) Start(protector Protector) (failure error) {
	defer crashes.Caught(&failure)
	if protector == nil {
		return direct.ErrUnprotected
	}
	bind := awg.NewChannelBind(awg.ChannelOptions{Protector: protectorAdapter{protector}})
	logger := &device.Logger{
		Verbosef: func(string, ...any) {},
		Errorf:   func(string, ...any) {},
	}
	stack, err := wghop.StartStack(c.hops, bind, logger)
	if err != nil {
		return err
	}
	c.stack = stack
	for _, named := range c.named {
		opened, err := stack.Servers()[named.hop].OpenPort(named.port, named.user, named.password, nil)
		if err != nil {
			c.Close()
			return err
		}
		c.doors = append(c.doors, opened)
	}
	return nil
}

// Close shuts the doors and then the servers. One that never started is left alone.
func (c *ChainEntry) Close() {
	if c.stack == nil {
		return
	}
	for _, opened := range c.doors {
		opened.Close()
	}
	c.stack.Close()
	c.stack, c.doors = nil, nil
}
