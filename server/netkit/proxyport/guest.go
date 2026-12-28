package proxyport

import (
	"context"
	"crypto/subtle"
	"errors"
	"net"
	"net/netip"
	"slices"
	"time"
)

const (
	guestsMost = 16

	// A timer may stand still while the machine sleeps, so an invitation's end is read off the wall clock this often.
	guestCheck = 15 * time.Second

	credentialMost = 255
)

var (
	ErrGuestInvalid = errors.New("the invitation is incomplete, over or already given")
	ErrGuestsFull   = errors.New("the port holds as many invitations as it may")
	ErrPortClosed   = errors.New("the port is not open")
)

// Guest is an invitation to the port, with credentials apart from its owner's.
type Guest struct {
	ID       string
	User     string
	Password string

	// Until is a moment of the wall clock, zero for as long as the port is open.
	Until time.Time

	// Local lets the guest into the network this device stands in.
	Local bool
}

// GuestStatus carries no credentials, so it may be shown.
type GuestStatus struct {
	ID    string
	Until time.Time
	Local bool
}

// guest is an invitation in force. Its context ends with it and takes its flows along.
type guest struct {
	Guest
	expiry expiry
	ctx    context.Context
	cancel context.CancelFunc
	port   *Port
}

type guestKey struct{}

// expiry ends by whichever clock gets there first: the wall clock runs through
// a sleep, the monotonic one ignores a clock set back.
type expiry struct {
	until    time.Time
	given    time.Time
	lifetime time.Duration
}

func expiryOf(until, now time.Time) expiry {
	if until.IsZero() {
		return expiry{}
	}
	until = until.Round(0)
	return expiry{until: until, given: now, lifetime: until.Sub(now.Round(0))}
}

func (e expiry) left(now time.Time) time.Duration {
	if e.until.IsZero() {
		return guestCheck
	}
	return min(e.until.Sub(now.Round(0)), e.lifetime-now.Sub(e.given))
}

// Admit lets a guest in until its time, [Port.Revoke] or the end of the port.
func (p *Port) Admit(invited Guest) error {
	now := time.Now()
	expiry := expiryOf(invited.Until, now)
	if invited.ID == "" || invited.User == "" || invited.Password == "" ||
		len(invited.User) > credentialMost || len(invited.Password) > credentialMost ||
		expiry.left(now) <= 0 {
		return ErrGuestInvalid
	}

	p.mutex.Lock()
	defer p.mutex.Unlock()
	if p.ctx == nil || p.closing.Load() {
		return ErrPortClosed
	}
	if invited.User == p.User || slices.ContainsFunc(p.guests, func(held *guest) bool {
		return held.ID == invited.ID || held.User == invited.User
	}) {
		return ErrGuestInvalid
	}
	if len(p.guests) >= guestsMost {
		return ErrGuestsFull
	}
	admitted := &guest{Guest: invited, expiry: expiry, port: p}
	ctx, cancel := context.WithCancel(p.ctx)
	admitted.ctx, admitted.cancel = context.WithValue(ctx, guestKey{}, admitted), cancel
	p.guests = append(p.guests, admitted)
	if !invited.Until.IsZero() {
		go admitted.watch()
	}
	return nil
}

// Revoke ends an invitation with its flows, associations and dials under way,
// and answers false where there is none of that [id].
func (p *Port) Revoke(id string) bool {
	p.mutex.Lock()
	defer p.mutex.Unlock()
	for _, held := range p.guests {
		if held.ID == id {
			p.dropLocked(held)
			return true
		}
	}
	return false
}

// Guests is the invitations in force, in the order they were given.
func (p *Port) Guests() []GuestStatus {
	p.mutex.Lock()
	defer p.mutex.Unlock()
	now := time.Now()
	var inForce []GuestStatus
	for _, held := range p.guests {
		if held.expiry.left(now) > 0 {
			inForce = append(inForce, GuestStatus{ID: held.ID, Until: held.Until, Local: held.Local})
		}
	}
	return inForce
}

func (p *Port) drop(over *guest) {
	p.mutex.Lock()
	defer p.mutex.Unlock()
	p.dropLocked(over)
}

func (p *Port) dropLocked(over *guest) {
	over.cancel()
	p.guests = slices.DeleteFunc(p.guests, func(held *guest) bool { return held == over })
}

func (g *guest) watch() {
	for {
		left := g.expiry.left(time.Now())
		if left <= 0 {
			g.port.drop(g)
			return
		}
		timer := time.NewTimer(min(left, guestCheck))
		select {
		case <-timer.C:
		case <-g.ctx.Done():
			timer.Stop()
			return
		}
	}
}

// guestBy compares every invitation to its end, as [Port.admits] does.
func (p *Port) guestBy(user, password string) *guest {
	p.mutex.Lock()
	defer p.mutex.Unlock()
	now := time.Now()
	var found *guest
	for _, held := range p.guests {
		right := subtle.ConstantTimeCompare([]byte(user), []byte(held.User))
		right &= subtle.ConstantTimeCompare([]byte(password), []byte(held.Password))
		if right == 1 && held.expiry.left(now) > 0 {
			found = held
		}
	}
	return found
}

// begin is the lifetime of one connection: the port's own for its owner, the
// invitation's for a guest, whose end closes [connection] too.
func (p *Port) begin(connection net.Conn, who *guest) (context.Context, func()) {
	if who == nil {
		return p.Lifetime(), func() {}
	}
	ctx, cancel := context.WithCancel(who.ctx)
	closeWith(ctx, connection)
	return ctx, cancel
}

func closeWith(ctx context.Context, connection net.Conn) {
	context.AfterFunc(ctx, func() { _ = connection.Close() })
}

// FromGuest answers whether the flow of [ctx] came on an invitation, which has
// every address it dials asked of [Allows].
func FromGuest(ctx context.Context) bool {
	_, invited := ctx.Value(guestKey{}).(*guest)
	return invited
}

// Allows answers whether the flow of [ctx] may go to [address], the one dialled and not the name it came by. Anybody
// but a guest may go anywhere. [inside] is a flow the tunnel carries, whose private addresses belong to the server
// and its other clients and stay closed whatever the invitation says.
func Allows(ctx context.Context, address netip.Addr, inside bool) bool {
	who, invited := ctx.Value(guestKey{}).(*guest)
	if !invited {
		return true
	}
	address = meant(address)
	if neverOpen(address) || slices.Contains(who.port.Own, address) || ownAddress(address) {
		return false
	}
	if isLocal(address) || who.port.OnLink != nil && who.port.OnLink(address) {
		return who.Local && !inside
	}
	return true
}

var (
	translated  = netip.MustParsePrefix("64:ff9b::/96")
	sixToFour   = netip.MustParsePrefix("2002::/16")
	compatible  = netip.MustParsePrefix("::/96")
	thisNetwork = netip.MustParsePrefix("0.0.0.0/8")
	broadcast   = netip.AddrFrom4([4]byte{255, 255, 255, 255})

	localNetworks = []netip.Prefix{
		// Carrier-grade NAT, RFC 6598.
		netip.MustParsePrefix("100.64.0.0/10"),
		// Site-local, deprecated yet still routed inside a site.
		netip.MustParsePrefix("fec0::/10"),
		// Local-use translation, RFC 8215.
		netip.MustParsePrefix("64:ff9b:1::/48"),
	}
)

// meant is the address without its zone, and the IPv4 one inside the IPv6
// forms that carry it.
func meant(address netip.Addr) netip.Addr {
	address = address.Unmap().WithZone("")
	if address.Is4() || address.IsLoopback() || address.IsUnspecified() {
		return address
	}
	bytes := address.As16()
	switch {
	case translated.Contains(address), compatible.Contains(address):
		return netip.AddrFrom4([4]byte(bytes[12:16]))
	case sixToFour.Contains(address):
		return netip.AddrFrom4([4]byte(bytes[2:6]))
	}
	return address
}

// neverOpen is loopback with what a system takes for it, and what is no one host.
func neverOpen(address netip.Addr) bool {
	return !address.IsValid() || address.IsLoopback() || address.IsUnspecified() || address.IsMulticast() ||
		thisNetwork.Contains(address) || address == broadcast
}

func isLocal(address netip.Addr) bool {
	return address.IsPrivate() || address.IsLinkLocalUnicast() ||
		slices.ContainsFunc(localNetworks, func(network netip.Prefix) bool { return network.Contains(address) })
}

// ownAddress answers whether the device holds [address], which the system then
// also picks as the source. Connecting a datagram socket sends nothing, and
// Android refuses an application the list of its interfaces.
func ownAddress(address netip.Addr) bool {
	socket, err := net.DialUDP("udp", nil, net.UDPAddrFromAddrPort(netip.AddrPortFrom(address, 9)))
	if err != nil {
		return false
	}
	defer socket.Close()
	source, ok := socket.LocalAddr().(*net.UDPAddr)
	return ok && source.AddrPort().Addr().Unmap().WithZone("") == address
}
