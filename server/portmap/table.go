package portmap

import (
	"cmp"
	"errors"
	"fmt"
	"log"
	"net/netip"
	"slices"
	"sync"
	"time"
)

var (
	ErrForbidden   = errors.New("forbidden")
	ErrLimit       = errors.New("limit")
	ErrOutsidePool = errors.New("outside-pool")
	ErrTaken       = errors.New("taken")
	ErrExhausted   = errors.New("exhausted")
	ErrNotFound    = errors.New("not-found")
)

const (
	AppLifetimeCap    = 24 * time.Hour
	NATPMPLifetimeCap = 2 * time.Hour
)

type Config struct {
	// Interface is the tunnel interface and Network its IPv4 address with the
	// length of its subnet.
	Interface string
	Network   netip.Prefix
	Pool      Pool
	// Public is the server's public IPv4 address, the zero value is unknown.
	Public     netip.Addr
	PolicyPath string
	StatePath  string
	Tag        string
	Runner     Runner
	Now        func() time.Time
	Logf       func(format string, args ...any)
}

// Table is the leases and the rules that carry them, one mutex covers both,
// so a lease is in the table exactly when its rules are laid.
type Table struct {
	mutex   sync.Mutex
	config  Config
	policy  policyFile
	leases  []Lease
	started time.Time
}

// Open takes over from any previous run: it removes every rule carrying the
// tag and lays again those of the saved leases still valid.
func Open(config Config) (*Table, error) {
	if err := validTag(config.Tag); err != nil {
		return nil, err
	}
	if !config.Network.Addr().Is4() {
		return nil, fmt.Errorf("the tunnel network %v is not IPv4", config.Network)
	}
	if config.Now == nil {
		config.Now = time.Now
	}
	if config.Logf == nil {
		config.Logf = log.Printf
	}
	table := &Table{config: config, policy: policyFile{path: config.PolicyPath}, started: config.Now()}
	saved, err := loadState(config.StatePath)
	if err != nil {
		config.Logf("the saved leases are dropped: %v", err)
	}
	if err := dropTagged(config.Runner, config.Tag); err != nil {
		return nil, fmt.Errorf("removing the rules of a previous run: %w", err)
	}

	table.mutex.Lock()
	defer table.mutex.Unlock()
	table.policy.refresh(config.Logf)
	now := config.Now()
	var kept []Lease
	for _, lease := range saved {
		if lease.expired(now) || !lease.Protocol.valid() || lease.External == 0 || lease.Internal == 0 ||
			!config.Pool.Contains(lease.External) || !table.isDevice(lease.Address) ||
			slices.ContainsFunc(kept, func(other Lease) bool {
				return other.Protocol == lease.Protocol && other.External == lease.External
			}) {
			continue
		}
		kept = append(kept, lease)
	}
	for _, lease := range table.revoked(kept) {
		kept = slices.DeleteFunc(kept, func(other Lease) bool {
			return other.Protocol == lease.Protocol && other.External == lease.External
		})
	}
	for _, lease := range kept {
		if err := lay(config.Runner, lease, config.Interface, config.Tag); err != nil {
			config.Logf("a saved lease is dropped: %v", err)
			continue
		}
		table.leases = append(table.leases, lease)
	}
	table.save()
	return table, nil
}

// isDevice is an address a device can hold inside the tunnel.
func (t *Table) isDevice(address netip.Addr) bool {
	address = address.Unmap()
	network := t.config.Network
	return network.Contains(address) && address != network.Addr() &&
		address != network.Masked().Addr()
}

// Uptime is what NAT-PMP reports as the start of its epoch.
func (t *Table) Uptime() time.Duration {
	return t.config.Now().Sub(t.started)
}

func (t *Table) Public() netip.Addr { return t.config.Public }

func (t *Table) save() {
	leases := slices.Clone(t.leases)
	sortLeases(leases)
	if err := saveState(t.config.StatePath, leases); err != nil {
		t.config.Logf("the leases were not saved: %v", err)
	}
}

// refresh applies a changed policy before every operation.
func (t *Table) refresh() {
	if !t.policy.refresh(t.config.Logf) {
		return
	}
	revoked := t.revoked(t.leases)
	if len(revoked) == 0 {
		return
	}
	for _, lease := range revoked {
		if err := t.remove(lease); err != nil {
			t.config.Logf("a revoked lease stays until the next attempt: %v", err)
		}
	}
	t.save()
}

// revoked are the leases the policy no longer allows: all of an address it
// does not name, and the newest numbers of an address over its limit.
func (t *Table) revoked(leases []Lease) []Lease {
	type number struct {
		port   uint16
		newest time.Time
	}
	numbers := map[netip.Addr][]number{}
	var revoked []Lease
	for _, lease := range leases {
		if _, allowed := t.policy.policy[lease.Address]; !allowed {
			revoked = append(revoked, lease)
			continue
		}
		held := numbers[lease.Address]
		index := slices.IndexFunc(held, func(n number) bool { return n.port == lease.External })
		if index < 0 {
			numbers[lease.Address] = append(held, number{port: lease.External, newest: lease.Created})
		} else if lease.Created.After(held[index].newest) {
			held[index].newest = lease.Created
		}
	}
	for address, held := range numbers {
		limit := t.policy.policy[address]
		if limit == 0 || len(held) <= limit {
			continue
		}
		slices.SortFunc(held, func(a, b number) int {
			return cmp.Or(b.newest.Compare(a.newest), cmp.Compare(b.port, a.port))
		})
		for _, dropped := range held[:len(held)-limit] {
			for _, lease := range leases {
				if lease.Address == address && lease.External == dropped.port {
					revoked = append(revoked, lease)
				}
			}
		}
	}
	return revoked
}

// remove takes the rules down first and keeps the lease if they stay up.
func (t *Table) remove(lease Lease) error {
	if err := unlay(t.config.Runner, lease, t.config.Interface, t.config.Tag); err != nil {
		return err
	}
	t.leases = slices.DeleteFunc(t.leases, func(other Lease) bool {
		return other.Protocol == lease.Protocol && other.External == lease.External
	})
	if err := t.config.Runner.ForgetConnections(lease.Protocol, lease.External, lease.Address); err != nil {
		t.config.Logf("tracked connections stay: %v", err)
	}
	return nil
}

func (t *Table) holder(protocol Protocol, external uint16) (int, bool) {
	index := slices.IndexFunc(t.leases, func(lease Lease) bool {
		return lease.Protocol == protocol && lease.External == external
	})
	return index, index >= 0
}

// held counts what a limit counts: distinct external numbers.
func (t *Table) held(address netip.Addr) map[uint16]bool {
	numbers := map[uint16]bool{}
	for _, lease := range t.leases {
		if lease.Address == address {
			numbers[lease.External] = true
		}
	}
	return numbers
}

func (t *Table) own(address netip.Addr) []Lease {
	var leases []Lease
	for _, lease := range t.leases {
		if lease.Address == address {
			leases = append(leases, lease)
		}
	}
	sortLeases(leases)
	return leases
}

func (t *Table) expiry(lifetime time.Duration) *time.Time {
	if lifetime <= 0 {
		return nil
	}
	expires := t.config.Now().Add(lifetime).UTC().Truncate(time.Second)
	return &expires
}

func (t *Table) created() time.Time {
	return t.config.Now().UTC().Truncate(time.Second)
}

type Status struct {
	Allowed bool    `json:"allowed"`
	Limit   int     `json:"limit"`
	Used    int     `json:"used"`
	Pool    []Range `json:"pool"`
	Public  string  `json:"public"`
	Leases  []Lease `json:"leases"`
}

func (t *Table) Status(address netip.Addr) Status {
	t.mutex.Lock()
	defer t.mutex.Unlock()
	t.refresh()
	limit, allowed := t.policy.policy[address]
	status := Status{Allowed: allowed, Limit: limit, Used: len(t.held(address)),
		Pool: t.config.Pool.Ranges(), Leases: t.own(address)}
	if t.config.Public.IsValid() {
		status.Public = t.config.Public.String()
	}
	if status.Leases == nil {
		status.Leases = []Lease{}
	}
	return status
}

// Request is what the app asks for, a zero Port is any free port of the pool.
type Request struct {
	Protocols []Protocol
	Port      uint16
	Name      string
	Lifetime  time.Duration
}

// Request grants or renews a port for the address on every protocol of the
// request, or changes nothing. created is false when every lease existed.
func (t *Table) Request(address netip.Addr, request Request) (leases []Lease, created bool, err error) {
	t.mutex.Lock()
	defer t.mutex.Unlock()
	t.refresh()
	limit, allowed := t.policy.policy[address]
	if !allowed || !t.isDevice(address) {
		return nil, false, ErrForbidden
	}
	held := t.held(address)
	port := request.Port
	if port != 0 {
		if !t.config.Pool.Contains(port) {
			return nil, false, ErrOutsidePool
		}
		for _, protocol := range request.Protocols {
			if index, taken := t.holder(protocol, port); taken && t.leases[index].Address != address {
				return nil, false, ErrTaken
			}
		}
		if !held[port] && limit > 0 && len(held) >= limit {
			return nil, false, ErrLimit
		}
	} else {
		if limit > 0 && len(held) >= limit {
			return nil, false, ErrLimit
		}
		for candidate := range t.config.Pool.Ports() {
			if !slices.ContainsFunc(request.Protocols, func(protocol Protocol) bool {
				_, taken := t.holder(protocol, candidate)
				return taken
			}) {
				port = candidate
				break
			}
		}
		if port == 0 {
			return nil, false, ErrExhausted
		}
	}

	expires := t.expiry(request.Lifetime)
	var laid []Lease
	for _, protocol := range request.Protocols {
		if _, exists := t.holder(protocol, port); exists {
			continue
		}
		lease := Lease{Address: address, Protocol: protocol, External: port, Internal: port,
			Name: request.Name, Origin: OriginApp, Created: t.created(), Expires: expires}
		if err := lay(t.config.Runner, lease, t.config.Interface, t.config.Tag); err != nil {
			for _, undone := range laid {
				if undoErr := unlay(t.config.Runner, undone, t.config.Interface, t.config.Tag); undoErr != nil {
					err = errors.Join(err, undoErr)
				}
			}
			return nil, false, err
		}
		laid = append(laid, lease)
	}
	for _, protocol := range request.Protocols {
		if index, exists := t.holder(protocol, port); exists {
			renewed := &t.leases[index]
			renewed.Name = request.Name
			renewed.Origin = OriginApp
			renewed.Expires = expires
			leases = append(leases, *renewed)
		}
	}
	t.leases = append(t.leases, laid...)
	leases = append(leases, laid...)
	sortLeases(leases)
	t.save()
	return leases, len(laid) > 0, nil
}

// Release removes the address's leases of the port, ErrNotFound when it holds none of them.
func (t *Table) Release(address netip.Addr, protocols []Protocol, port uint16) error {
	t.mutex.Lock()
	defer t.mutex.Unlock()
	t.refresh()
	var owned []Lease
	for _, protocol := range protocols {
		if index, exists := t.holder(protocol, port); exists && t.leases[index].Address == address {
			owned = append(owned, t.leases[index])
		}
	}
	return t.removeAll(owned)
}

func (t *Table) removeAll(leases []Lease) error {
	if len(leases) == 0 {
		return ErrNotFound
	}
	var failed error
	for _, lease := range leases {
		failed = errors.Join(failed, t.remove(lease))
	}
	t.save()
	return failed
}

// Map grants a NAT-PMP mapping toward the internal port, renewing the one the
// address already has for it. The suggested external port is taken when it
// can be, any other port of the pool otherwise.
func (t *Table) Map(address netip.Addr, protocol Protocol, internal, suggested uint16, lifetime time.Duration) (Lease, error) {
	t.mutex.Lock()
	defer t.mutex.Unlock()
	t.refresh()
	limit, allowed := t.policy.policy[address]
	if !allowed || !t.isDevice(address) {
		return Lease{}, ErrForbidden
	}
	if index := slices.IndexFunc(t.leases, func(lease Lease) bool {
		return lease.Address == address && lease.Protocol == protocol &&
			lease.Origin == OriginNATPMP && lease.Internal == internal
	}); index >= 0 {
		t.leases[index].Expires = t.expiry(lifetime)
		t.save()
		return t.leases[index], nil
	}
	held := t.held(address)
	grantable := func(port uint16) bool {
		_, taken := t.holder(protocol, port)
		return t.config.Pool.Contains(port) && !taken && (held[port] || limit == 0 || len(held) < limit)
	}
	port := suggested
	if port == 0 || !grantable(port) {
		port = 0
		for candidate := range t.config.Pool.Ports() {
			if grantable(candidate) {
				port = candidate
				break
			}
		}
	}
	if port == 0 {
		if limit > 0 && len(held) >= limit {
			return Lease{}, ErrLimit
		}
		return Lease{}, ErrExhausted
	}
	lease := Lease{Address: address, Protocol: protocol, External: port, Internal: internal,
		Origin: OriginNATPMP, Created: t.created(), Expires: t.expiry(lifetime)}
	if err := lay(t.config.Runner, lease, t.config.Interface, t.config.Tag); err != nil {
		return Lease{}, err
	}
	t.leases = append(t.leases, lease)
	t.save()
	return lease, nil
}

// Unmap deletes the address's NAT-PMP mapping of the internal port, or all of
// them for the protocol when internal is 0. Deleting nothing succeeds.
func (t *Table) Unmap(address netip.Addr, protocol Protocol, internal uint16) error {
	t.mutex.Lock()
	defer t.mutex.Unlock()
	t.refresh()
	if _, allowed := t.policy.policy[address]; !allowed {
		return ErrForbidden
	}
	var mapped []Lease
	for _, lease := range t.leases {
		if lease.Address == address && lease.Protocol == protocol && lease.Origin == OriginNATPMP &&
			(internal == 0 || lease.Internal == internal) {
			mapped = append(mapped, lease)
		}
	}
	if err := t.removeAll(mapped); err != nil && !errors.Is(err, ErrNotFound) {
		return err
	}
	return nil
}

func (t *Table) List() []Lease {
	t.mutex.Lock()
	defer t.mutex.Unlock()
	t.refresh()
	leases := slices.Clone(t.leases)
	sortLeases(leases)
	if leases == nil {
		leases = []Lease{}
	}
	return leases
}

// Drop removes a lease whoever holds it.
func (t *Table) Drop(protocol Protocol, external uint16) error {
	t.mutex.Lock()
	defer t.mutex.Unlock()
	t.refresh()
	index, exists := t.holder(protocol, external)
	if !exists {
		return ErrNotFound
	}
	return t.removeAll([]Lease{t.leases[index]})
}

// Tick applies a changed policy and removes the expired leases.
func (t *Table) Tick() {
	t.mutex.Lock()
	defer t.mutex.Unlock()
	t.refresh()
	now := t.config.Now()
	var expired []Lease
	for _, lease := range t.leases {
		if lease.expired(now) {
			expired = append(expired, lease)
		}
	}
	if len(expired) == 0 {
		return
	}
	if err := t.removeAll(expired); err != nil {
		t.config.Logf("an expired lease stays until the next attempt: %v", err)
	}
}
