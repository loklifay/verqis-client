package wghop

import (
	"fmt"
	"net/netip"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"
)

// Hop is one WireGuard-family server of a chain, its MTU left for what runs
// inside it.
type Hop struct {
	Configuration string
	Addresses     []netip.Addr
	MTU           int

	// Stay is what leaves from this server itself, see [Fork].
	Stay Stay
}

// Stack is the hops of a chain raised one inside another. The sockets of the
// first leave the machine, the last carries what the chain is for.
type Stack struct {
	hops []*Outer
}

// StartStack raises [hops], the first on [bind]. A hop that does not rise
// takes down those under it.
func StartStack(hops []Hop, bind conn.Bind, logger *device.Logger) (*Stack, error) {
	if len(hops) == 0 {
		return nil, fmt.Errorf("a chain of no hops")
	}
	stack := &Stack{}
	for _, hop := range hops {
		outer, err := StartOuter(hop, bind, logger)
		if err != nil {
			stack.Close()
			return nil, err
		}
		stack.hops = append(stack.hops, outer)
		bind = outer.Bind()
	}
	return stack, nil
}

// Last is the hop the chain is entered through from inside.
func (s *Stack) Last() *Outer { return s.hops[len(s.hops)-1] }

// Servers are the hops, the first to be reached first.
func (s *Stack) Servers() []*Outer { return s.hops }

// Devices are the hops' devices, the one whose sockets leave the machine first.
func (s *Stack) Devices() []*device.Device {
	devices := make([]*device.Device, 0, len(s.hops))
	for _, hop := range s.hops {
		devices = append(devices, hop.device)
	}
	return devices
}

// Close takes the hops down from the inside out.
func (s *Stack) Close() {
	for index := len(s.hops) - 1; index >= 0; index-- {
		s.hops[index].Close()
	}
}
