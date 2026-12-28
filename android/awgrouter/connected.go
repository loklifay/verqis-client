package awgrouter

import (
	"fmt"
	"net/netip"
	"strings"

	"verqis.local/netkit/localnet"

	"verqis-awg-router/classify"
	"verqis.local/netkit/crashes"
)

// SetConnectedNetworks names where a `connected` rule holds, one CIDR a line: the link networks under the tunnel and behind a gateway.
// It is process-wide, so it may come before [Router.Start], and an unreadable line changes nothing.
// It takes no lock a stop holds.
func (r *Router) SetConnectedNetworks(list string) (failure error) {
	defer crashes.Caught(&failure)
	var addresses []netip.Prefix
	for _, line := range strings.Split(list, "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		address, err := netip.ParsePrefix(line)
		if err != nil {
			return fmt.Errorf("a connected network is not readable: %w", err)
		}
		addresses = append(addresses, address)
	}
	networks := localnet.Subnets(addresses)
	classify.SetConnected(networks)
	if classifier := r.readClassifier.Load(); classifier != nil {
		classifier.ConnectedChanged()
		r.log(fmt.Sprintf("the local network bypass follows %d connected networks", len(networks)))
	}
	return nil
}
