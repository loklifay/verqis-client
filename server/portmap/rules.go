package portmap

import (
	"bytes"
	"errors"
	"fmt"
	"net/netip"
	"os/exec"
	"strconv"
	"strings"
)

// Runner is what the daemon needs of the firewall.
type Runner interface {
	// Iptables runs iptables with the arguments and returns its standard output.
	Iptables(args ...string) (string, error)
	// ForgetConnections drops the tracked connections a removed lease carried.
	ForgetConnections(protocol Protocol, external uint16, address netip.Addr) error
}

// ExecRunner runs the binaries of the container.
type ExecRunner struct{}

func (ExecRunner) Iptables(args ...string) (string, error) {
	command := exec.Command("iptables", append([]string{"-w"}, args...)...)
	var stderr bytes.Buffer
	command.Stderr = &stderr
	output, err := command.Output()
	if err != nil {
		return "", fmt.Errorf("iptables %s: %w: %s", strings.Join(args, " "), err,
			strings.TrimSpace(stderr.String()))
	}
	return string(output), nil
}

// ForgetConnections narrows the deletion to the replies of the device, so
// the device's own outbound connections to a remote port of the same number
// survive.
func (ExecRunner) ForgetConnections(protocol Protocol, external uint16, address netip.Addr) error {
	binary, err := exec.LookPath("conntrack")
	if err != nil {
		return nil
	}
	command := exec.Command(binary, "-D", "-p", string(protocol),
		"--orig-port-dst", strconv.Itoa(int(external)), "--reply-src", address.String())
	output, err := command.CombinedOutput()
	// Exit code 1 is conntrack's "nothing matched".
	if exitError, ok := errors.AsType[*exec.ExitError](err); ok && exitError.ExitCode() == 1 {
		return nil
	}
	if err != nil {
		return fmt.Errorf("conntrack: %w: %s", err, strings.TrimSpace(string(output)))
	}
	return nil
}

// The longest comment iptables keeps is 255 bytes.
const commentLimit = 255

// validTag keeps the tag free of anything a shell or iptables -S would quote
// differently, and short enough to leave room for the longest lease suffix.
func validTag(tag string) error {
	if tag == "" {
		return errors.New("the tag is empty")
	}
	if len(tag)+len("255.255.255.255:udp:65535") > commentLimit {
		return errors.New("the tag is too long")
	}
	for _, character := range tag {
		switch {
		case character >= 'a' && character <= 'z', character >= 'A' && character <= 'Z',
			character >= '0' && character <= '9', strings.ContainsRune("-_.:/@", character):
		default:
			return fmt.Errorf("the tag holds %q", character)
		}
	}
	return nil
}

type rule struct {
	table string
	args  []string
}

func (r rule) command(action string) []string {
	var command []string
	if r.table != "filter" {
		command = append(command, "-t", r.table)
	}
	return append(append(command, action), r.args...)
}

// rulesOf are the two hops of a lease inside the container. The DNAT skips the
// tunnel interface, or a device's outbound traffic to a remote port in the pool would be turned to another device.
func rulesOf(lease Lease, tunnel, tag string) []rule {
	comment := fmt.Sprintf("%s%s:%s:%d", tag, lease.Address, lease.Protocol, lease.External)
	device := lease.Address.String()
	internal := strconv.Itoa(int(lease.Internal))
	return []rule{
		{table: "nat", args: []string{"PREROUTING", "!", "-i", tunnel, "-p", string(lease.Protocol),
			"--dport", strconv.Itoa(int(lease.External)), "-m", "comment", "--comment", comment,
			"-j", "DNAT", "--to-destination", device + ":" + internal}},
		{table: "filter", args: []string{"FORWARD", "-o", tunnel, "-d", device, "-p", string(lease.Protocol),
			"--dport", internal, "-m", "comment", "--comment", comment, "-j", "ACCEPT"}},
	}
}

// lay adds both rules or neither.
func lay(runner Runner, lease Lease, tunnel, tag string) error {
	rules := rulesOf(lease, tunnel, tag)
	for index, added := range rules {
		if _, err := runner.Iptables(added.command("-A")...); err != nil {
			for _, laid := range rules[:index] {
				if undoErr := unlayRule(runner, laid); undoErr != nil {
					err = errors.Join(err, undoErr)
				}
			}
			return err
		}
	}
	return nil
}

// unlay removes both rules, a rule that is already gone counts as removed.
func unlay(runner Runner, lease Lease, tunnel, tag string) error {
	var failed error
	for _, laid := range rulesOf(lease, tunnel, tag) {
		failed = errors.Join(failed, unlayRule(runner, laid))
	}
	return failed
}

func unlayRule(runner Runner, laid rule) error {
	_, err := runner.Iptables(laid.command("-D")...)
	if err == nil {
		return nil
	}
	if _, present := runner.Iptables(laid.command("-C")...); present != nil {
		return nil
	}
	return err
}

// dropTagged removes every rule whatever run of the daemon laid it.
func dropTagged(runner Runner, tag string) error {
	var failed error
	for _, chain := range []rule{{table: "nat", args: []string{"PREROUTING"}}, {table: "filter", args: []string{"FORWARD"}}} {
		listing, err := runner.Iptables(chain.command("-S")...)
		if err != nil {
			failed = errors.Join(failed, err)
			continue
		}
		for line := range strings.Lines(listing) {
			fields, err := splitRule(line)
			if err != nil || len(fields) < 2 || fields[0] != "-A" || !carriesTag(fields, tag) {
				continue
			}
			found := rule{table: chain.table, args: fields[1:]}
			if _, err := runner.Iptables(found.command("-D")...); err != nil {
				failed = errors.Join(failed, err)
			}
		}
	}
	return failed
}

func carriesTag(fields []string, tag string) bool {
	for index := 0; index+1 < len(fields); index++ {
		if fields[index] == "--comment" && strings.HasPrefix(fields[index+1], tag) {
			return true
		}
	}
	return false
}

// splitRule splits a line of iptables -S, which double-quotes a comment and
// escapes a quote or a backslash inside it.
func splitRule(line string) ([]string, error) {
	var fields []string
	var current strings.Builder
	inField, quoted, escaped := false, false, false
	for _, character := range strings.TrimRight(line, "\r\n") {
		switch {
		case escaped:
			current.WriteRune(character)
			escaped = false
		case quoted && character == '\\':
			escaped = true
		case character == '"':
			quoted = !quoted
			inField = true
		case !quoted && (character == ' ' || character == '\t'):
			if inField {
				fields = append(fields, current.String())
				current.Reset()
				inField = false
			}
		default:
			current.WriteRune(character)
			inField = true
		}
	}
	if quoted || escaped {
		return nil, fmt.Errorf("unterminated quote in %q", line)
	}
	if inField {
		fields = append(fields, current.String())
	}
	return fields, nil
}
