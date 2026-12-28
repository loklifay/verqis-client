package portmap

import (
	"slices"
	"strings"
	"testing"
)

func TestARuleLineSplitsAroundTheQuotedComment(t *testing.T) {
	for _, tc := range []struct {
		line string
		want []string
	}{
		{`-A FORWARD -o awg0 -m comment --comment "a b" -j ACCEPT` + "\n",
			[]string{"-A", "FORWARD", "-o", "awg0", "-m", "comment", "--comment", "a b", "-j", "ACCEPT"}},
		{`-A X --comment "say \"hi\" \\ there"`, []string{"-A", "X", "--comment", `say "hi" \ there`}},
		{`-A X --comment plain -j DROP`, []string{"-A", "X", "--comment", "plain", "-j", "DROP"}},
		{`-A X --comment ""`, []string{"-A", "X", "--comment", ""}},
	} {
		got, err := splitRule(tc.line)
		if err != nil || !slices.Equal(got, tc.want) {
			t.Errorf("splitRule(%q) = %q, %v", tc.line, got, err)
		}
	}
	if _, err := splitRule(`-A X --comment "open`); err == nil {
		t.Error("an open quote was taken")
	}
}

func TestTheTagIsCheckedBeforeAnyRuleCarriesIt(t *testing.T) {
	for tag, valid := range map[string]bool{
		testTag:                  true,
		"":                       false,
		"has space":              false,
		`quote"`:                 false,
		strings.Repeat("a", 240): false,
	} {
		if err := validTag(tag); (err == nil) != valid {
			t.Errorf("validTag(%q) = %v", tag, err)
		}
	}
}

func TestOnlyRulesCarryingTheTagAreDropped(t *testing.T) {
	runner := newFakeRunner()
	runner.chains["nat PREROUTING"] = [][]string{
		{"!", "-i", "awg0", "-p", "tcp", "--dport", "20000", "-m", "comment", "--comment", testTag + "10.8.1.5:tcp:20000",
			"-j", "DNAT", "--to-destination", "10.8.1.5:20000"},
		{"-p", "tcp", "--dport", "80", "-m", "comment", "--comment", "verqis-portmap:amnezia-awg:10.8.1.5:tcp:80",
			"-j", "DNAT", "--to-destination", "10.8.1.5:80"},
	}
	runner.chains["filter FORWARD"] = [][]string{
		{"-i", "awg0", "-j", "ACCEPT"},
		{"-o", "awg0", "-d", "10.8.1.5", "-p", "udp", "--dport", "20000", "-m", "comment", "--comment",
			testTag + "10.8.1.5:udp:20000", "-j", "ACCEPT"},
	}
	if err := dropTagged(runner, testTag); err != nil {
		t.Fatal(err)
	}
	if got := runner.laid("nat", "PREROUTING"); len(got) != 1 || !strings.Contains(got[0], "amnezia-awg:") {
		t.Fatalf("nat PREROUTING = %q", got)
	}
	if got := runner.laid("filter", "FORWARD"); !slices.Equal(got, []string{"-i awg0 -j ACCEPT"}) {
		t.Fatalf("FORWARD = %q", got)
	}
}

func TestALeaseIsLaidWholeOrNotAtAll(t *testing.T) {
	lease := Lease{Address: phone, Protocol: TCP, External: 20017, Internal: 8080}
	runner := newFakeRunner()
	if err := lay(runner, lease, "awg0", testTag); err != nil {
		t.Fatal(err)
	}
	want := []string{
		"-t nat -A PREROUTING ! -i awg0 -p tcp --dport 20017 -m comment --comment " + testTag +
			"10.8.1.5:tcp:20017 -j DNAT --to-destination 10.8.1.5:8080",
		"-A FORWARD -o awg0 -d 10.8.1.5 -p tcp --dport 8080 -m comment --comment " + testTag +
			"10.8.1.5:tcp:20017 -j ACCEPT",
	}
	if !slices.Equal(runner.commands, want) {
		t.Fatalf("commands = %q", runner.commands)
	}

	runner = newFakeRunner()
	runner.fail = func(command string) bool { return strings.HasPrefix(command, "-A FORWARD") }
	if err := lay(runner, lease, "awg0", testTag); err == nil {
		t.Fatal("a failed FORWARD rule went unnoticed")
	}
	if runner.ruleCount() != 0 {
		t.Fatalf("a half-laid lease stayed: %v", runner.chains)
	}
}

func TestARuleAlreadyGoneCountsAsRemoved(t *testing.T) {
	lease := Lease{Address: phone, Protocol: UDP, External: 20017, Internal: 20017}
	runner := newFakeRunner()
	if err := unlay(runner, lease, "awg0", testTag); err != nil {
		t.Fatalf("removing absent rules failed: %v", err)
	}
	if err := lay(runner, lease, "awg0", testTag); err != nil {
		t.Fatal(err)
	}
	runner.fail = func(command string) bool { return strings.Contains(command, "-D") }
	if err := unlay(runner, lease, "awg0", testTag); err == nil {
		t.Fatal("rules that stayed up were reported removed")
	}
}
