package portmap

import (
	"cmp"
	"encoding/json"
	"errors"
	"io/fs"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"time"
)

type Protocol string

const (
	TCP Protocol = "tcp"
	UDP Protocol = "udp"
)

func (p Protocol) valid() bool { return p == TCP || p == UDP }

type Origin string

const (
	OriginNATPMP Origin = "natpmp"
	OriginApp    Origin = "app"
)

// Lease is one public port of the server forwarded to a device. A nil
// Expires is permanent.
type Lease struct {
	Address  netip.Addr `json:"address"`
	Protocol Protocol   `json:"protocol"`
	External uint16     `json:"external"`
	Internal uint16     `json:"internal"`
	Name     string     `json:"name"`
	Origin   Origin     `json:"origin"`
	Created  time.Time  `json:"created"`
	Expires  *time.Time `json:"expires"`
}

func (l Lease) expired(now time.Time) bool {
	return l.Expires != nil && !now.Before(*l.Expires)
}

func sortLeases(leases []Lease) {
	slices.SortFunc(leases, func(a, b Lease) int {
		return cmp.Or(a.Address.Compare(b.Address), cmp.Compare(a.External, b.External),
			cmp.Compare(a.Protocol, b.Protocol))
	})
}

// loadState reads the leases a previous run saved, a missing file has none.
func loadState(path string) ([]Lease, error) {
	content, err := os.ReadFile(path)
	if errors.Is(err, fs.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var leases []Lease
	if err := json.Unmarshal(content, &leases); err != nil {
		return nil, err
	}
	return leases, nil
}

// saveState replaces the file whole, so a crash leaves the old or the new
// state and never half of one.
func saveState(path string, leases []Lease) error {
	if leases == nil {
		leases = []Lease{}
	}
	content, err := json.MarshalIndent(leases, "", "  ")
	if err != nil {
		return err
	}
	directory := filepath.Dir(path)
	if err := os.MkdirAll(directory, 0o700); err != nil {
		return err
	}
	temporary, err := os.CreateTemp(directory, ".leases-*")
	if err != nil {
		return err
	}
	defer os.Remove(temporary.Name())
	if _, err := temporary.Write(append(content, '\n')); err != nil {
		temporary.Close()
		return err
	}
	if err := temporary.Sync(); err != nil {
		temporary.Close()
		return err
	}
	if err := temporary.Close(); err != nil {
		return err
	}
	return os.Rename(temporary.Name(), path)
}
