package geotable

import (
	"bytes"
	"encoding/json"
	"flag"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"testing"

	"verqis.local/netkit/geotable/geotabletest"
)

var update = flag.Bool("update", false, "rewrite testdata, which the client's Dart reader shares")

// corpusCase is one valid or broken table and what each reader makes of it.
// The Dart side trims and counts by record without reading a range, so it
// takes the records it counts by code, and none where the file is no table.
type corpusCase struct {
	Name     string         `json:"name"`
	Prefixes []string       `json:"prefixes"`
	Fails    bool           `json:"fails"`
	Records  map[string]int `json:"records"`

	data []byte
}

func cidr(text string, extra ...byte) []byte {
	prefix := netip.MustParsePrefix(text)
	out := geotabletest.Field(1, prefix.Addr().AsSlice())
	out = append(out, geotabletest.Varint(2<<3|wireVarint, uint64(prefix.Bits()))...)
	return append(out, extra...)
}

func entry(fields ...[]byte) []byte { return geotabletest.Field(1, bytes.Join(fields, nil)) }

func code(text string) []byte { return geotabletest.Field(1, []byte(text)) }

func reverse(on uint64) []byte { return geotabletest.Varint(3<<3|wireVarint, on) }

func ranges(prefixes ...string) []byte {
	var out []byte
	for _, prefix := range prefixes {
		out = append(out, geotabletest.Field(2, cidr(prefix))...)
	}
	return out
}

func corpus() []corpusCase {
	plain := slices.Concat(
		entry(code("RU"), ranges("5.8.0.0/16", "2a00:1148::/32")),
		entry(code("CN"), ranges("1.2.4.0/24")),
	)
	return []corpusCase{
		{Name: "plain", data: plain,
			Prefixes: []string{"5.8.0.0/16", "2a00:1148::/32"}, Records: map[string]int{"RU": 2, "CN": 1}},
		{Name: "ranges-before-code", data: entry(ranges("5.8.0.0/16"), code("RU")),
			Prefixes: []string{"5.8.0.0/16"}, Records: map[string]int{"RU": 1}},
		{Name: "unknown-fields", data: entry(
			code("RU"),
			geotabletest.Field(4, []byte("a resource hash")),
			[]byte{5<<3 | wireFixed32, 1, 2, 3, 4},
			geotabletest.Field(2, cidr("5.8.0.0/16", geotabletest.Field(3, []byte("note"))...)),
		), Prefixes: []string{"5.8.0.0/16"}, Records: map[string]int{"RU": 1}},
		{Name: "reverse-before-code", data: entry(reverse(1), code("RU"), ranges("5.8.0.0/16")),
			Fails: true, Records: map[string]int{"RU": 1}},
		{Name: "reverse-cleared-later", data: entry(reverse(1), code("RU"), ranges("5.8.0.0/16"), reverse(0)),
			Prefixes: []string{"5.8.0.0/16"}, Records: map[string]int{"RU": 1}},
		{Name: "code-repeated", data: entry(code("CN"), ranges("5.8.0.0/16"), code("RU")),
			Prefixes: []string{"5.8.0.0/16"}, Records: map[string]int{"RU": 1}},
		{Name: "damaged-prefix", data: entry(
			code("RU"),
			geotabletest.Field(2, slices.Concat(
				geotabletest.Field(1, netip.MustParseAddr("5.8.0.0").AsSlice()),
				geotabletest.Varint(2<<3|wireVarint, 40),
			)),
			ranges("5.9.0.0/16"),
		), Prefixes: []string{"5.9.0.0/16"}, Records: map[string]int{"RU": 2}},
		{Name: "entries-sharing-a-code",
			data:     slices.Concat(entry(code("RU"), ranges("5.8.0.0/16")), entry(code("RU"), ranges("5.9.0.0/16"))),
			Prefixes: []string{"5.8.0.0/16", "5.9.0.0/16"}, Records: map[string]int{"RU": 2}},
		{Name: "truncated", data: plain[:len(plain)-3], Fails: true},
	}
}

// The corpus is written by this test and read by the Dart reader's tests too, so
// the files on disk have to match the cases here.
func TestTheCorpusOnDiskIsTheOneTheseCasesWrite(t *testing.T) {
	cases := corpus()
	described, err := json.MarshalIndent(cases, "", "  ")
	if err != nil {
		t.Fatalf("describe: %v", err)
	}
	described = append(described, '\n')
	files := map[string][]byte{"cases.json": described}
	for _, each := range cases {
		files[each.Name+".dat"] = each.data
	}
	for name, content := range files {
		path := filepath.Join("testdata", name)
		if *update {
			if err := os.WriteFile(path, content, 0o644); err != nil {
				t.Fatalf("write %s: %v", name, err)
			}
			continue
		}
		onDisk, err := os.ReadFile(path)
		if err != nil || !bytes.Equal(onDisk, content) {
			t.Errorf("testdata/%s differs from the cases; run go test -update", name)
		}
	}
}

func TestEveryCorpusCaseReadsAsDescribed(t *testing.T) {
	for _, each := range corpus() {
		t.Run(each.Name, func(t *testing.T) {
			found, err := Countries(each.data, map[string]bool{"ru": true})
			if each.Fails {
				if err == nil {
					t.Fatalf("read as %v, want a refusal", found)
				}
				return
			}
			if err != nil {
				t.Fatalf("read: %v", err)
			}
			var got []string
			for _, prefix := range found["ru"] {
				got = append(got, prefix.String())
			}
			if !slices.Equal(got, each.Prefixes) {
				t.Errorf("kept %v, want %v", got, each.Prefixes)
			}
		})
	}
}
