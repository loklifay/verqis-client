package router

import (
	"net/netip"
	"testing"
	"time"
)

func flowOf(source, target string) Flow {
	return Flow{
		Protocol: protocolTCP,
		Source:   netip.MustParseAddrPort(source),
		Target:   netip.MustParseAddrPort(target),
	}
}

func trackerAt(now *time.Time, limit int, idle, memory time.Duration) *Conntrack {
	table := NewConntrack(limit, idle, memory)
	table.now = func() time.Time { return *now }
	return table
}

func TestAFlowIsFoundFromEitherEnd(t *testing.T) {
	now := time.Unix(1_700_000_000, 0)
	table := trackerAt(&now, 8, time.Minute, time.Minute)
	flow := flowOf("10.8.1.2:51234", "198.51.100.7:443")

	table.Remember(flow, DirectionTunnel)

	if direction, known := table.Lookup(flow); !known || direction != DirectionTunnel {
		t.Errorf("outbound = %v, %v", direction, known)
	}
	if direction, known := table.Lookup(flow.Reversed()); !known || direction != DirectionTunnel {
		t.Errorf("inbound = %v, %v", direction, known)
	}
	if _, known := table.Lookup(flowOf("10.8.1.2:51235", "198.51.100.7:443")); known {
		t.Error("another flow found a decision that was not about it")
	}
}

func TestAPacketWithoutAFlowFollowsItsDestination(t *testing.T) {
	now := time.Unix(1_700_000_000, 0)
	table := trackerAt(&now, 8, time.Minute, time.Minute)
	table.Remember(flowOf("10.8.1.2:51234", "198.51.100.7:443"), DirectionDirect)

	direction, known := table.LookupTarget(netip.MustParseAddr("198.51.100.7"))
	if !known || direction != DirectionDirect {
		t.Errorf("target = %v, %v", direction, known)
	}
	if _, known := table.LookupTarget(netip.MustParseAddr("203.0.113.1")); known {
		t.Error("an unknown destination found a decision")
	}
}

func TestAnIdleFlowIsForgotten(t *testing.T) {
	now := time.Unix(1_700_000_000, 0)
	table := trackerAt(&now, 8, time.Minute, time.Minute)
	flow := flowOf("10.8.1.2:51234", "198.51.100.7:443")
	table.Remember(flow, DirectionTunnel)

	now = now.Add(30 * time.Second)
	table.Lookup(flow) // touching it pushes the deadline out
	now = now.Add(45 * time.Second)

	if removed := table.Expire(); removed != 0 {
		t.Fatalf("a flow touched 45s ago was expired at a minute of idleness")
	}
	now = now.Add(30 * time.Second)
	if removed := table.Expire(); removed != 1 {
		t.Fatalf("removed = %d, want 1", removed)
	}
	if _, known := table.Lookup(flow); known {
		t.Error("an expired flow still answers")
	}
}

func TestADestinationOutlivesItsFlow(t *testing.T) {
	now := time.Unix(1_700_000_000, 0)
	table := trackerAt(&now, 8, time.Minute, 30*time.Minute)
	flow := flowOf("10.8.1.2:51234", "198.51.100.7:443")
	table.Remember(flow, DirectionDirect)

	now = now.Add(5 * time.Minute)
	table.Expire()

	if _, known := table.Lookup(flow); known {
		t.Error("a flow idle past its lifetime still answers")
	}
	direction, known := table.LookupTarget(netip.MustParseAddr("198.51.100.7"))
	if !known || direction != DirectionDirect {
		t.Errorf("target = %v, %v", direction, known)
	}

	now = now.Add(31 * time.Minute)
	table.Expire()

	if _, known := table.LookupTarget(netip.MustParseAddr("198.51.100.7")); known {
		t.Error("a destination nothing has gone to for half an hour still answers")
	}
}

func TestTheOldestFlowIsEvictedWhenFull(t *testing.T) {
	now := time.Unix(1_700_000_000, 0)
	table := trackerAt(&now, 2, time.Hour, time.Hour)

	first := flowOf("10.8.1.2:1", "198.51.100.7:443")
	second := flowOf("10.8.1.2:2", "198.51.100.8:443")
	third := flowOf("10.8.1.2:3", "198.51.100.9:443")

	table.Remember(first, DirectionTunnel)
	now = now.Add(time.Second)
	table.Remember(second, DirectionTunnel)
	now = now.Add(time.Second)
	table.Remember(third, DirectionTunnel)

	if _, known := table.Lookup(first); known {
		t.Error("the oldest flow survived a full table")
	}
	if _, known := table.Lookup(third); !known {
		t.Error("the newest flow was not remembered")
	}
	if table.Len() != 2 {
		t.Errorf("the table holds %d flows, want 2", table.Len())
	}
}

func TestAFullTableShedsItsOldestInOneBatch(t *testing.T) {
	now := time.Unix(1_700_000_000, 0)
	table := trackerAt(&now, 32, time.Hour, time.Hour)
	batch := EvictionBatch(32)

	var flows []Flow
	for port := range 34 {
		flows = append(flows, flowOf(
			netip.AddrPortFrom(netip.MustParseAddr("10.8.1.2"), uint16(port+1)).String(),
			"198.51.100.7:443",
		))
	}
	for _, flow := range flows[:33] {
		table.Remember(flow, DirectionTunnel)
		now = now.Add(time.Second)
	}

	for index, flow := range flows[:batch] {
		if _, known := table.Lookup(flow); known {
			t.Errorf("flow %d of the oldest batch survived a full table", index)
		}
	}
	if _, known := table.Lookup(flows[batch]); !known {
		t.Error("a flow newer than the batch was evicted with it")
	}
	if table.Len() != 33-batch {
		t.Errorf("the table holds %d flows, want %d", table.Len(), 33-batch)
	}

	table.Remember(flows[33], DirectionTunnel)
	if table.Len() != 34-batch {
		t.Errorf("a table with room evicted again: %d flows", table.Len())
	}
}

func TestForgetTakesBothDirections(t *testing.T) {
	now := time.Unix(1_700_000_000, 0)
	table := trackerAt(&now, 8, time.Minute, time.Minute)
	flow := flowOf("10.8.1.2:51234", "198.51.100.7:443")

	table.Remember(flow, DirectionTunnel)
	table.Forget(flow)

	if _, known := table.Lookup(flow.Reversed()); known {
		t.Error("the reverse of a forgotten flow still answers")
	}
}
