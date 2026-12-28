package rulelist

import (
	"errors"
	"os"
	"strings"
	"testing"
)

// The list and digest the Dart writer of the client is held to as well.
const (
	samplePath   = "testdata/sample.list"
	digestPath   = "testdata/sample.sha256"
	sampleHeader = header + "\n"
)

func TestTheSampleIsWhatEncodeWritesAndHasItsDigest(t *testing.T) {
	sample, err := os.ReadFile(samplePath)
	if err != nil {
		t.Fatal(err)
	}
	digest, err := os.ReadFile(digestPath)
	if err != nil {
		t.Fatal(err)
	}
	encoded := Encode(
		[]string{"example.com", "ADS.example.net.", "_dmarc.example.org", "example.com"},
		[]string{"xn--e1afmkfd.xn--p1ai", "example.com"},
	)
	if string(encoded) != string(sample) {
		t.Fatalf("Encode wrote\n%s\nwant\n%s", encoded, sample)
	}
	if got, want := Digest(sample), strings.TrimSpace(string(digest)); got != want {
		t.Fatalf("digest %s, want %s", got, want)
	}
}

func TestAParsedListAnswersItsNamesAndZonesApart(t *testing.T) {
	set, err := Parse(Encode([]string{"example.com", "a.example.net"}, []string{"example.com", "org"}))
	if err != nil {
		t.Fatal(err)
	}
	if set.Len() != 4 || set.Names() != 2 || set.Zones() != 2 {
		t.Fatalf("%d entries, %d names, %d zones, want 4, 2, 2", set.Len(), set.Names(), set.Zones())
	}
	for value, want := range map[string]struct{ name, zone bool }{
		"example.com":   {name: true, zone: true},
		"a.example.net": {name: true},
		"org":           {zone: true},
		"example.net":   {},
		"a":             {},
		"zzz":           {},
	} {
		if set.HasName(value) != want.name || set.HasZone(value) != want.zone {
			t.Errorf("%q: name %v, zone %v, want %v, %v", value, set.HasName(value), set.HasZone(value), want.name, want.zone)
		}
	}
}

func TestAListWithNoEntriesIsTheHeaderLine(t *testing.T) {
	encoded := Encode(nil, nil)
	if string(encoded) != sampleHeader {
		t.Fatalf("Encode wrote %q, want the header line", encoded)
	}
	set, err := Parse(encoded)
	if err != nil {
		t.Fatal(err)
	}
	if set.Len() != 0 || set.HasName("example.com") || set.HasZone("com") {
		t.Fatal("an empty list holds something")
	}
}

func TestAMalformedListNamesTheLine(t *testing.T) {
	for name, test := range map[string]struct {
		data string
		line string
	}{
		"no header":                  {"=example.com\n", "line 1:"},
		"another version":            {"#verqis-rule-list 2\n", "line 1:"},
		"a header without line feed": {header, "line 1:"},
		"an entry without line feed": {sampleHeader + "=example.com", "line 2:"},
		"a carriage return":          {sampleHeader + "=example.com\r\n", "line 2:"},
		"a blank line":               {sampleHeader + ".com\n\n=example.com\n", "line 3:"},
		"an unknown mark":            {sampleHeader + "+example.com\n", "line 2:"},
		"an empty value":             {sampleHeader + "=\n", "line 2:"},
		"an empty label":             {sampleHeader + "=example..com\n", "line 2:"},
		"a trailing dot":             {sampleHeader + "=example.com.\n", "line 2:"},
		"a leading dot":              {sampleHeader + "=.example.com\n", "line 2:"},
		"upper case":                 {sampleHeader + "=Example.com\n", "line 2:"},
		"a space":                    {sampleHeader + "=example com\n", "line 2:"},
		"a name before a zone":       {sampleHeader + "=example.com\n.example.com\n", "line 3:"},
		"out of order":               {sampleHeader + "=b.com\n=a.com\n", "line 3:"},
		"a repeated entry":           {sampleHeader + ".com\n=a.com\n=a.com\n", "line 4:"},
	} {
		t.Run(name, func(t *testing.T) {
			_, err := Parse([]byte(test.data))
			if !errors.Is(err, ErrMalformed) {
				t.Fatalf("Parse = %v, want ErrMalformed", err)
			}
			if !strings.Contains(err.Error(), test.line) {
				t.Errorf("Parse = %v, want %s", err, test.line)
			}
		})
	}
}

func TestLoadRefusesBytesThatAreNotTheirDigest(t *testing.T) {
	ResetCache()
	t.Cleanup(ResetCache)
	path := writeList(t, Encode([]string{"example.com"}, nil))

	_, err := Load(path, Digest(Encode([]string{"example.org"}, nil)))
	if !errors.Is(err, ErrDigestMismatch) {
		t.Fatalf("Load = %v, want ErrDigestMismatch", err)
	}
}

func TestLoadRefusesAMalformedFileWithTheRightDigest(t *testing.T) {
	ResetCache()
	t.Cleanup(ResetCache)
	data := []byte(sampleHeader + "=b.com\n=a.com\n")
	path := writeList(t, data)

	if _, err := Load(path, Digest(data)); !errors.Is(err, ErrMalformed) {
		t.Fatalf("Load = %v, want ErrMalformed", err)
	}
}

func TestALoadedListIsSharedWithoutReadingTheFileAgain(t *testing.T) {
	ResetCache()
	t.Cleanup(ResetCache)
	data := Encode([]string{"example.com"}, nil)
	path := writeList(t, data)

	first, err := Load(path, Digest(data))
	if err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}
	again, err := Load(path, Digest(data))
	if err != nil {
		t.Fatalf("a cached list was read again: %v", err)
	}
	if again != first || !again.HasName("example.com") {
		t.Fatal("the cached list is not the one parsed first")
	}
}

func TestTheCacheForgetsTheLeastRecentlyUsedList(t *testing.T) {
	ResetCache()
	t.Cleanup(ResetCache)
	directory := t.TempDir()
	paths := make([]string, cachedSets+1)
	digests := make([]string, cachedSets+1)
	for index := range paths {
		data := Encode([]string{strings.Repeat("a", index+1) + ".com"}, nil)
		digests[index] = Digest(data)
		paths[index] = directory + "/" + digests[index] + ".list"
		if err := os.WriteFile(paths[index], data, 0o600); err != nil {
			t.Fatal(err)
		}
		if _, err := Load(paths[index], digests[index]); err != nil {
			t.Fatal(err)
		}
		if index == 1 {
			if _, err := Load(paths[0], digests[0]); err != nil {
				t.Fatal(err)
			}
		}
	}
	for _, path := range paths {
		if err := os.Remove(path); err != nil {
			t.Fatal(err)
		}
	}

	if _, err := Load(paths[0], digests[0]); err != nil {
		t.Errorf("the list used again was forgotten: %v", err)
	}
	if _, err := Load(paths[1], digests[1]); err == nil {
		t.Error("the least recently used list is still kept")
	}
}

func writeList(t *testing.T, data []byte) string {
	t.Helper()
	path := t.TempDir() + "/" + Digest(data) + ".list"
	if err := os.WriteFile(path, data, 0o600); err != nil {
		t.Fatal(err)
	}
	return path
}
