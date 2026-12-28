package portmap

import (
	"errors"
	"io/fs"
	"net/netip"
	"os"
	"strconv"
	"strings"
	"time"
)

// Policy is the limit of every address the owner allows, 0 is unlimited.
type Policy map[netip.Addr]int

// ParsePolicy reads lines of "<ipv4> <limit>" and reports the numbers of the
// lines it skipped. A repeated address keeps its first line, so a later line
// can never widen what an earlier one granted.
func ParsePolicy(text string) (Policy, []int) {
	policy := Policy{}
	var skipped []int
	for number, line := range strings.Split(text, "\n") {
		if comment := strings.IndexByte(line, '#'); comment >= 0 {
			line = line[:comment]
		}
		fields := strings.Fields(line)
		if len(fields) == 0 {
			continue
		}
		if len(fields) != 2 {
			skipped = append(skipped, number+1)
			continue
		}
		address, err := netip.ParseAddr(fields[0])
		limit, limitErr := strconv.Atoi(fields[1])
		if err != nil || !address.Is4() || limitErr != nil || limit < 0 {
			skipped = append(skipped, number+1)
			continue
		}
		if _, seen := policy[address]; seen {
			skipped = append(skipped, number+1)
			continue
		}
		policy[address] = limit
	}
	return policy, skipped
}

// policyFile re-reads the policy whenever the file's size or time changes.
type policyFile struct {
	path     string
	known    bool
	present  bool
	modified time.Time
	size     int64
	policy   Policy
}

// refresh reports whether the policy may have changed.
func (f *policyFile) refresh(logf func(string, ...any)) bool {
	info, err := os.Stat(f.path)
	present := err == nil
	if f.known && present == f.present &&
		(!present || (info.ModTime().Equal(f.modified) && info.Size() == f.size)) {
		return false
	}
	f.known = true
	f.present = present
	f.policy = Policy{}
	if !present {
		if !errors.Is(err, fs.ErrNotExist) {
			logf("the policy is unreadable, nobody is allowed: %v", err)
		}
		return true
	}
	f.modified = info.ModTime()
	f.size = info.Size()
	content, err := os.ReadFile(f.path)
	if err != nil {
		logf("the policy is unreadable, nobody is allowed: %v", err)
		f.known = false
		return true
	}
	var skipped []int
	f.policy, skipped = ParsePolicy(string(content))
	for _, number := range skipped {
		logf("policy line %d is ignored", number)
	}
	return true
}
