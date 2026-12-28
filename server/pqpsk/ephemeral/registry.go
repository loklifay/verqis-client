// Package ephemeral keeps the ephemeral peers of the post-quantum exchange
// on the server side: who stands in for whom, and the conversation that
// creates them.
package ephemeral

import (
	"errors"
	"fmt"
	"log"
	"net/netip"
	"os"
	"slices"
	"strings"
	"sync"
	"time"

	"verqis.local/pqpsk"
)

const (
	// How long an ephemeral peer waits for its first handshake, past the client's wait and its fallback to the installation key.
	pendingTimeout = 20 * time.Second

	// Outlasts a sleeping client, which knows no key but the ephemeral one.
	idleTimeout = 7 * 24 * time.Hour

	// Any interval: turning keepalives on is what starts the handshake.
	nudgeSeconds = 25
)

var (
	ErrUnknownPeer = errors.New("no peer holds the source address")

	// ErrKeyTaken is an offered key some peer already has. Adding it would give
	// that peer another preshared key and the addresses of this client.
	ErrKeyTaken = errors.New("the offered key belongs to a peer")
)

// Device is the interface the peer changes, as the UAPI sees it.
type Device interface {
	Peers() ([]pqpsk.Peer, error)
	Set(lines []string) error
}

// Record is one ephemeral peer and the installation peer it stands in for.
// The installation peer is never changed beyond getting its addresses back.
type Record struct {
	owner     pqpsk.Key
	ephemeral pqpsk.Key
	psk       pqpsk.Key
	addresses []netip.Prefix
	endpoint  netip.AddrPort

	// The owner's last handshake when the exchange happened, a later one means the client is back on its installation key.
	baseline time.Time
	created  time.Time

	confirmed bool
	settled   chan struct{}

	received, sent uint64
}

// Registry is the desired state of every ephemeral peer, reconciled against
// the interface in a loop: `syncconf` on the server takes runtime peers away,
// and nothing but reconciliation brings them back.
type Registry struct {
	mutex   sync.Mutex
	device  Device
	now     func() time.Time
	ledger  string
	written string

	records map[pqpsk.Key]*Record
	retired map[pqpsk.Key][2]uint64
}

func NewRegistry(device Device, ledger string, now func() time.Time) *Registry {
	return &Registry{
		device:  device,
		now:     now,
		ledger:  ledger,
		records: map[pqpsk.Key]*Record{},
		retired: map[pqpsk.Key][2]uint64{},
	}
}

// Owner is the installation peer behind a source address inside the tunnel.
// A client already on an ephemeral key is answered for by its owner.
func (r *Registry) Owner(source netip.Addr) (pqpsk.Peer, error) {
	peers, err := r.device.Peers()
	if err != nil {
		return pqpsk.Peer{}, err
	}
	peer, found := pqpsk.PeerOf(peers, source)
	if !found {
		return pqpsk.Peer{}, ErrUnknownPeer
	}
	r.mutex.Lock()
	owner := peer.PublicKey
	for _, record := range r.records {
		if record.ephemeral == peer.PublicKey {
			owner = record.owner
		}
	}
	r.mutex.Unlock()
	for _, candidate := range peers {
		if candidate.PublicKey == owner {
			return candidate, nil
		}
	}
	return pqpsk.Peer{}, ErrUnknownPeer
}

// Begin adds the ephemeral peer without addresses: they stay with the owner
// until the ephemeral key has shaken hands, so nothing the client sends before
// it switches is dropped.
func (r *Registry) Begin(owner pqpsk.Peer, offered pqpsk.Offered) (*Record, error) {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	peers, err := r.device.Peers()
	if err != nil {
		return nil, err
	}
	if slices.ContainsFunc(peers, func(peer pqpsk.Peer) bool { return peer.PublicKey == offered.Public }) {
		return nil, ErrKeyTaken
	}

	addresses := slices.Clone(owner.AllowedIPs)
	if previous, found := r.records[owner.PublicKey]; found {
		addresses = previous.addresses
		if err := r.dropLocked(previous, true); err != nil {
			return nil, err
		}
	}
	if len(addresses) == 0 {
		return nil, ErrUnknownPeer
	}
	entry := &Record{
		owner:     owner.PublicKey,
		ephemeral: offered.Public,
		psk:       offered.PSK,
		addresses: addresses,
		baseline:  owner.LastHandshake,
		created:   r.now(),
		settled:   make(chan struct{}),
	}
	if err := r.device.Set(entry.addLines(false)); err != nil {
		return nil, err
	}
	r.records[owner.PublicKey] = entry
	r.writeLedgerLocked()
	return entry, nil
}

// Await answers whether the ephemeral peer was confirmed before the deadline.
func (r *Registry) Await(entry *Record, timeout time.Duration) bool {
	select {
	case <-entry.settled:
	case <-time.After(timeout):
		return false
	}
	r.mutex.Lock()
	defer r.mutex.Unlock()
	return entry.confirmed && r.records[entry.owner] == entry
}

// Pending says whether some ephemeral peer is waiting for its first handshake,
// which is when the loop should look more often.
func (r *Registry) Pending() bool {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	for _, entry := range r.records {
		if !entry.confirmed {
			return true
		}
	}
	return false
}

// DropAll gives every owner its addresses back, for a peer that is stopping:
// nothing would keep its ephemeral peers in step afterwards.
func (r *Registry) DropAll() error {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	var failures []error
	for _, entry := range r.records {
		failures = append(failures, r.dropLocked(entry, true))
	}
	r.writeLedgerLocked()
	return errors.Join(failures...)
}

// Reconcile brings the interface back to the desired state once.
func (r *Registry) Reconcile() error {
	peers, err := r.device.Peers()
	if err != nil {
		return err
	}
	live := make(map[pqpsk.Key]pqpsk.Peer, len(peers))
	for _, peer := range peers {
		live[peer.PublicKey] = peer
	}

	r.mutex.Lock()
	defer r.mutex.Unlock()
	now := r.now()
	var failures []error
	for _, entry := range r.records {
		if err := r.reconcileLocked(entry, live, now); err != nil {
			failures = append(failures, err)
		}
	}
	r.writeLedgerLocked()
	return errors.Join(failures...)
}

func (r *Registry) reconcileLocked(entry *Record, live map[pqpsk.Key]pqpsk.Peer, now time.Time) error {
	owner, ownerLive := live[entry.owner]
	if !ownerLive {
		return r.dropLocked(entry, false)
	}
	ephemeral, ephemeralLive := live[entry.ephemeral]
	if ephemeralLive {
		entry.received, entry.sent = ephemeral.ReceivedBytes, ephemeral.SentBytes
		if ephemeral.Endpoint.IsValid() {
			entry.endpoint = ephemeral.Endpoint
		}
	} else {
		r.retireLocked(entry)
	}

	if !entry.confirmed {
		if now.Sub(entry.created) > pendingTimeout {
			return r.dropLocked(entry, true)
		}
		if !ephemeralLive {
			return r.device.Set(entry.addLines(false))
		}
		if ephemeral.LastHandshake.IsZero() {
			return nil
		}
		if err := r.device.Set(entry.addLines(true)); err != nil {
			return err
		}
		entry.confirmed = true
		close(entry.settled)
		return nil
	}

	if owner.LastHandshake.After(entry.baseline) {
		return r.dropLocked(entry, true)
	}
	if ephemeralLive && !ephemeral.LastHandshake.IsZero() && now.Sub(ephemeral.LastHandshake) > idleTimeout {
		return r.dropLocked(entry, true)
	}
	if !ephemeralLive {
		return r.reviveLocked(entry)
	}
	if !holdsAll(ephemeral, entry.addresses) {
		return r.device.Set(entry.addLines(true))
	}
	return nil
}

// reviveLocked brings back a confirmed peer something took off the interface.
// Its session went with it, and the handshake is started from here: the client
// would find out only by its own silence timer.
func (r *Registry) reviveLocked(entry *Record) error {
	lines := entry.addLines(true)
	if !entry.endpoint.IsValid() {
		return r.device.Set(lines)
	}
	lines = append(lines,
		"endpoint="+entry.endpoint.String(),
		fmt.Sprintf("persistent_keepalive_interval=%d", nudgeSeconds),
	)
	if err := r.device.Set(lines); err != nil {
		return err
	}
	return r.device.Set([]string{
		"public_key=" + entry.ephemeral.Hex(), "update_only=true", "persistent_keepalive_interval=0",
	})
}

// dropLocked takes the ephemeral peer away and, when the owner is still
// there, gives it its addresses back. A refused change keeps the record, so the
// next reconciliation tries again.
func (r *Registry) dropLocked(entry *Record, restore bool) error {
	lines := []string{"public_key=" + entry.ephemeral.Hex(), "remove=true"}
	if restore {
		lines = append(lines, "public_key="+entry.owner.Hex(), "update_only=true")
		for _, address := range entry.addresses {
			lines = append(lines, "allowed_ip="+address.String())
		}
	}
	if err := r.device.Set(lines); err != nil {
		return err
	}

	delete(r.records, entry.owner)
	if !entry.confirmed {
		close(entry.settled)
	}
	r.retireLocked(entry)
	return nil
}

// retireLocked keeps what the ephemeral peer carried after its counters are
// gone, so the accounting of the owner never goes backwards.
func (r *Registry) retireLocked(entry *Record) {
	total := r.retired[entry.owner]
	total[0] += entry.received
	total[1] += entry.sent
	r.retired[entry.owner] = total
	entry.received, entry.sent = 0, 0
}

func (entry *Record) addLines(withAddresses bool) []string {
	lines := []string{
		"public_key=" + entry.ephemeral.Hex(),
		"preshared_key=" + entry.psk.Hex(),
	}
	if withAddresses {
		lines = append(lines, "replace_allowed_ips=true")
		for _, address := range entry.addresses {
			lines = append(lines, "allowed_ip="+address.String())
		}
	}
	return lines
}

func holdsAll(peer pqpsk.Peer, addresses []netip.Prefix) bool {
	for _, address := range addresses {
		if !slices.Contains(peer.AllowedIPs, address) {
			return false
		}
	}
	return true
}

// ledgerText is what the accounting on the server reads: which ephemeral key
// stands in for which installation key, and what ephemeral keys that are gone
// carried for each owner. Keys in base64, as `awg show` prints them.
func (r *Registry) ledgerText() string {
	var builder strings.Builder
	owners := make([]pqpsk.Key, 0, len(r.records)+len(r.retired))
	for owner := range r.records {
		owners = append(owners, owner)
	}
	for owner := range r.retired {
		if _, found := r.records[owner]; !found {
			owners = append(owners, owner)
		}
	}
	slices.SortFunc(owners, func(a, b pqpsk.Key) int { return strings.Compare(a.String(), b.String()) })
	for _, owner := range owners {
		if entry, found := r.records[owner]; found {
			fmt.Fprintf(&builder, "ephemeral %s %s\n", entry.ephemeral, owner)
		}
		if total, found := r.retired[owner]; found {
			fmt.Fprintf(&builder, "retired %s %d %d\n", owner, total[0], total[1])
		}
	}
	return builder.String()
}

func (r *Registry) writeLedgerLocked() {
	text := r.ledgerText()
	if r.ledger == "" || text == r.written {
		return
	}
	temporary := r.ledger + ".new"
	if err := os.WriteFile(temporary, []byte(text), 0o600); err != nil {
		log.Printf("the ledger was not written: %v", err)
		return
	}
	if err := os.Rename(temporary, r.ledger); err != nil {
		log.Printf("the ledger was not written: %v", err)
		return
	}
	r.written = text
}
