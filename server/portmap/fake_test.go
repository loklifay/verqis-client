package portmap

import (
	"errors"
	"fmt"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"
)

// fakeRunner keeps rules the way iptables does as far as the daemon cares:
// -A appends, -D and -C need an equal rule, and -S prints the protocol match
// and the quoted comment iptables adds.
type fakeRunner struct {
	mutex     sync.Mutex
	chains    map[string][][]string
	commands  []string
	forgotten []string
	fail      func(command string) bool
}

func newFakeRunner() *fakeRunner {
	return &fakeRunner{chains: map[string][][]string{}}
}

func (r *fakeRunner) Iptables(args ...string) (string, error) {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	command := strings.Join(args, " ")
	r.commands = append(r.commands, command)
	if r.fail != nil && r.fail(command) {
		return "", fmt.Errorf("iptables %s failed", command)
	}
	table := "filter"
	if len(args) >= 2 && args[0] == "-t" {
		table, args = args[1], args[2:]
	}
	if len(args) < 2 {
		return "", errors.New("no chain")
	}
	action, chain, spec := args[0], table+" "+args[1], withoutProtocolMatch(args[2:])
	index := slices.IndexFunc(r.chains[chain], func(rule []string) bool { return slices.Equal(rule, spec) })
	switch action {
	case "-A":
		r.chains[chain] = append(r.chains[chain], spec)
	case "-D", "-C":
		if index < 0 {
			return "", errors.New("Bad rule (does a matching rule exist in that chain?)")
		}
		if action == "-D" {
			r.chains[chain] = slices.Delete(r.chains[chain], index, index+1)
		}
	case "-S":
		var listing strings.Builder
		fmt.Fprintf(&listing, "-P %s ACCEPT\n", args[1])
		for _, rule := range r.chains[chain] {
			fmt.Fprintf(&listing, "-A %s %s\n", args[1], shown(rule))
		}
		return listing.String(), nil
	default:
		return "", fmt.Errorf("unknown action %s", action)
	}
	return "", nil
}

func (r *fakeRunner) ForgetConnections(protocol Protocol, external uint16, address netip.Addr) error {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	r.forgotten = append(r.forgotten, fmt.Sprintf("%s %d %s", protocol, external, address))
	return nil
}

func withoutProtocolMatch(spec []string) []string {
	var out []string
	for index := 0; index < len(spec); index++ {
		if spec[index] == "-m" && index+1 < len(spec) && (spec[index+1] == "tcp" || spec[index+1] == "udp") {
			index++
			continue
		}
		out = append(out, spec[index])
	}
	return out
}

func shown(rule []string) string {
	var out []string
	for index := 0; index < len(rule); index++ {
		out = append(out, rule[index])
		switch {
		case rule[index] == "-p" && index+1 < len(rule):
			index++
			out = append(out, rule[index], "-m", rule[index])
		case rule[index] == "--comment" && index+1 < len(rule):
			index++
			escaped := strings.NewReplacer(`\`, `\\`, `"`, `\"`).Replace(rule[index])
			out = append(out, `"`+escaped+`"`)
		}
	}
	return strings.Join(out, " ")
}

// laid is every rule of the chain as -S prints it.
func (r *fakeRunner) laid(table, chain string) []string {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	var out []string
	for _, rule := range r.chains[table+" "+chain] {
		out = append(out, shown(rule))
	}
	return out
}

func (r *fakeRunner) ruleCount() int {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	count := 0
	for _, rules := range r.chains {
		count += len(rules)
	}
	return count
}

const testTag = "verqis-portmap:amnezia-awg2:"

var (
	start  = time.Date(2026, 12, 7, 10, 0, 0, 0, time.UTC)
	phone  = netip.MustParseAddr("10.8.1.5")
	laptop = netip.MustParseAddr("10.8.1.6")
	tablet = netip.MustParseAddr("10.8.1.7")
)

type fixture struct {
	t        *testing.T
	runner   *fakeRunner
	now      time.Time
	pool     Pool
	public   netip.Addr
	policy   string
	state    string
	modified time.Time
	logs     []string
}

func newFixture(t *testing.T, pool, policy string) *fixture {
	t.Helper()
	parsed, err := ParsePool(pool)
	if err != nil {
		t.Fatal(err)
	}
	directory := t.TempDir()
	f := &fixture{
		t:        t,
		runner:   newFakeRunner(),
		now:      start,
		pool:     parsed,
		public:   netip.MustParseAddr("203.0.113.7"),
		policy:   filepath.Join(directory, "policy"),
		state:    filepath.Join(directory, "leases.json"),
		modified: start,
	}
	f.writePolicy(policy)
	return f
}

// writePolicy moves the file's time on every write, as the daemon tells a
// change by time and size and a test writes faster than a clock ticks.
func (f *fixture) writePolicy(text string) {
	f.t.Helper()
	if err := os.WriteFile(f.policy, []byte(text), 0o600); err != nil {
		f.t.Fatal(err)
	}
	f.modified = f.modified.Add(time.Second)
	if err := os.Chtimes(f.policy, f.modified, f.modified); err != nil {
		f.t.Fatal(err)
	}
}

func (f *fixture) open() *Table {
	f.t.Helper()
	table, err := Open(f.config())
	if err != nil {
		f.t.Fatal(err)
	}
	return table
}

func (f *fixture) config() Config {
	return Config{
		Interface:  "awg0",
		Network:    netip.MustParsePrefix("10.8.1.1/24"),
		Pool:       f.pool,
		Public:     f.public,
		PolicyPath: f.policy,
		StatePath:  f.state,
		Tag:        testTag,
		Runner:     f.runner,
		Now:        func() time.Time { return f.now },
		Logf:       func(format string, args ...any) { f.logs = append(f.logs, fmt.Sprintf(format, args...)) },
	}
}

func (f *fixture) advance(by time.Duration) {
	f.now = f.now.Add(by)
}

func ports(leases []Lease) []string {
	var out []string
	for _, lease := range leases {
		out = append(out, fmt.Sprintf("%s %s %d>%d", lease.Address, lease.Protocol, lease.External, lease.Internal))
	}
	return out
}

func request(protocols []Protocol, port uint16) Request {
	return Request{Protocols: protocols, Port: port}
}

var (
	tcpOnly = []Protocol{TCP}
	udpOnly = []Protocol{UDP}
	both    = []Protocol{TCP, UDP}
)
