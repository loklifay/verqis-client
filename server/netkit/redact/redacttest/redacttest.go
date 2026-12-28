// Package redacttest reads the redaction corpus every half of the seam is held
// to, for the tests of this module, of the Android router and of the service.
package redacttest

import (
	"encoding/hex"
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"strings"
	"testing"
)

// Case is one line and what the seam makes of it.
type Case struct {
	Line   string   `json:"line"`
	Output string   `json:"output"`
	Hidden []string `json:"hidden"`
	Kept   []string `json:"kept"`
}

// Corpus is the lines with placeholders and the lines aliased under [Corpus.Key].
type Corpus struct {
	Cases   []Case
	Aliased []Case
	Key     []byte
}

// Read skips the test where the corpus at [path] is absent, as in a checkout
// without the client.
func Read(t *testing.T, path string) Corpus {
	t.Helper()
	content, err := os.ReadFile(path)
	if errors.Is(err, fs.ErrNotExist) {
		t.Skipf("no corpus beside this module: %s", path)
	}
	if err != nil {
		t.Fatalf("no corpus: %v", err)
	}
	var parsed struct {
		Cases   []Case `json:"cases"`
		Aliased struct {
			Key   string `json:"key"`
			Cases []Case `json:"cases"`
		} `json:"aliased"`
	}
	if err = json.Unmarshal(content, &parsed); err != nil {
		t.Fatalf("unreadable corpus: %v", err)
	}
	if len(parsed.Cases) == 0 || len(parsed.Aliased.Cases) == 0 {
		t.Fatal("the corpus is empty")
	}
	for _, one := range parsed.Aliased.Cases {
		if one.Output == "" {
			t.Fatalf("an aliased line of the corpus has no output: %q", one.Line)
		}
	}
	key, err := hex.DecodeString(parsed.Aliased.Key)
	if err != nil {
		t.Fatalf("unreadable corpus key: %v", err)
	}
	return Corpus{Cases: parsed.Cases, Aliased: parsed.Aliased.Cases, Key: key}
}

// CheckParts checks that [got] lost every hidden part of the line and no other.
func (c Case) CheckParts(t *testing.T, got string) {
	t.Helper()
	for _, secret := range c.Hidden {
		if strings.Contains(got, secret) {
			t.Errorf("%q left %q in %q", c.Line, secret, got)
		}
	}
	for _, plain := range c.Kept {
		if !strings.Contains(got, plain) {
			t.Errorf("%q lost %q, which is not a secret, in %q", c.Line, plain, got)
		}
	}
}

// Check is [Case.CheckParts] for rules that write the output of the corpus, which
// not every line states.
func (c Case) Check(t *testing.T, got string) {
	t.Helper()
	if c.Output != "" && got != c.Output {
		t.Errorf("%q\n  got  %q\n  want %q", c.Line, got, c.Output)
	}
	c.CheckParts(t, got)
}
