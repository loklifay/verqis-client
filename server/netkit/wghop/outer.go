package wghop

import (
	"fmt"
	"net/netip"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun/netstack"
)

// leastMTU carries an inner session of 576 bytes in one WireGuard layer over
// IPv6, junk aside. The caller sizes both, by the junk of each server.
const leastMTU = 576 + 80

// Outer is the first hop: a device on a userspace stack, its own sockets
// [bind]'s, whose stack carries the second hop.
type Outer struct {
	device    *device.Device
	stack     *netstack.Net
	addresses []netip.Addr
	MTU       int

	// stay is what leaves from this server itself, by [way], nil without any.
	stay Stay
	way  *way
}

// StartOuter raises [hop] on a stack holding its addresses, its sockets [bind]'s.
func StartOuter(hop Hop, bind conn.Bind, logger *device.Logger) (*Outer, error) {
	configuration, addresses, mtu := hop.Configuration, hop.Addresses, hop.MTU
	if len(addresses) == 0 {
		return nil, fmt.Errorf("the entry names no address of its own")
	}
	if mtu < leastMTU {
		return nil, fmt.Errorf("the entry carries %d bytes, too few for a second tunnel inside", mtu)
	}
	interfaceDevice, stack, err := netstack.CreateNetTUN(addresses, nil, mtu)
	if err != nil {
		return nil, fmt.Errorf("raise the entry stack: %w", err)
	}
	outer := &Outer{stack: stack, addresses: addresses, MTU: mtu, stay: hop.Stay}
	if !hop.Stay.Empty() {
		outer.way = newWay(interfaceDevice, newTranslator(addresses), mtu)
		interfaceDevice = outer.way
	}
	created := device.NewDevice(interfaceDevice, bind, logger)
	if err := created.IpcSet(configuration); err != nil {
		created.Close()
		return nil, fmt.Errorf("configure the entry: %w", err)
	}
	if err := created.Up(); err != nil {
		created.Close()
		return nil, fmt.Errorf("bring the entry up: %w", err)
	}
	outer.device = created
	return outer, nil
}

// Bind is what the inner device sends through.
func (o *Outer) Bind() conn.Bind { return NewNetstackBind(o.stack, o.addresses) }

// Device is the entry device, for the reading and the restart a session asks
// of its first hop.
func (o *Outer) Device() *device.Device { return o.device }

func (o *Outer) Close() { o.device.Close() }
