package nameindex

import (
	"slices"
	"strings"
	"testing"
)

type suffixCategory string

func (c suffixCategory) Holds(name string) bool { return strings.HasSuffix(name, string(c)) }

func TestACategoryIsAskedAfterEverythingElseByItsRank(t *testing.T) {
	var index Index[string]
	index.AddCategory("late", suffixCategory("example.com"), 2, "late category")
	index.AddCategory("early", suffixCategory("www.example.com"), 0, "early category")
	index.AddPattern(`^img\.`, 1, "pattern")
	index.AddZone("shop.example.com", "zone")

	for name, want := range map[string]string{
		"a.shop.example.com": "zone",
		"img.example.com":    "pattern",
		"www.example.com.":   "early category",
		"mail.example.com":   "late category",
	} {
		if got, found := index.Match(name); !found || got != want {
			t.Errorf("%s: %q %v, want %q", name, got, found, want)
		}
		if got, _, found := index.Find(name); !found || got != want {
			t.Errorf("%s found by %q %v, want %q", name, got, found, want)
		}
	}
	if _, value, _ := index.Find("mail.example.com"); value != (Value{By: ByCategory, Text: "late"}) {
		t.Errorf("matched by %+v, want the code of the category", value)
	}
	if !(Value{By: ByPattern, Text: "a"}).Outranks(Value{By: ByCategory, Text: "late"}, nil) {
		t.Error("a category outranks a pattern")
	}
}

func TestListsYieldTheirCategoriesLast(t *testing.T) {
	var lists Lists[string]
	lists.AddCategory("video", suffixCategory("example.com"), 0, "category")
	if lists.Empty() {
		t.Fatal("lists holding a category are empty")
	}
	lists.AddPattern(`example`, 1, "pattern")
	if got := slices.Collect(lists.Matching("www.example.com")); !slices.Equal(got, []string{"pattern", "category"}) {
		t.Errorf("matching %v, want the pattern, then the category", got)
	}
}
