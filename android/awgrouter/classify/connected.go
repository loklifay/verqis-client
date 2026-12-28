package classify

import (
	"net/netip"
	"sync/atomic"
)

// The networks a [KindConnected] rule holds in, process-wide. Until the
// platform names them such a rule matches nothing and the flow goes into the tunnel.
var connectedNetworks atomic.Pointer[[]netip.Prefix]

// SetConnected replaces the networks every [KindConnected] rule of the process
// holds in. A running classifier is told by [Classifier.ConnectedChanged].
func SetConnected(networks []netip.Prefix) {
	held := make([]netip.Prefix, 0, len(networks))
	for _, network := range networks {
		if network.IsValid() {
			held = append(held, network.Masked())
		}
	}
	connectedNetworks.Store(&held)
}

func connectedHolds(address netip.Addr) bool {
	held := connectedNetworks.Load()
	if held == nil {
		return false
	}
	for _, network := range *held {
		if network.Contains(address) {
			return true
		}
	}
	return false
}

// ConnectedChanged judges the names of every address again, as [Classifier.SetRules] does.
func (c *Classifier) ConnectedChanged() {
	c.names.Reassess()
}
