package nameindex

import (
	"slices"
	"testing"
)

func TestListsKeepEveryRuleOfAValueMostSpecificFirst(t *testing.T) {
	var lists Lists[string]
	lists.AddZone("example.com", "zone first")
	lists.AddName("cdn.example.com", "name")
	lists.AddZone("example.com", "zone second")
	lists.AddZone("com", "wide zone")
	if !lists.AddPattern(`^cdn\.`, 1, "late pattern") || !lists.AddPattern(`example`, 0, "early pattern") {
		t.Fatal("a pattern was refused")
	}

	got := slices.Collect(lists.Matching("CDN.Example.com."))
	want := []string{"name", "zone first", "zone second", "wide zone", "early pattern", "late pattern"}
	if !slices.Equal(got, want) {
		t.Fatalf("matching %v, want %v", got, want)
	}
}

func TestListsFirstSkipsWhatTheCallerRefuses(t *testing.T) {
	var lists Lists[string]
	lists.AddZone("example.com", "refused")
	lists.AddZone("example.com", "taken")
	lists.AddPattern(`.`, 0, "pattern")

	taken, found := lists.First("a.example.com", func(rule string) bool { return rule != "refused" })
	if !found || taken != "taken" {
		t.Fatalf("first %q %v, want taken", taken, found)
	}
	if _, found := lists.First("other.org", func(rule string) bool { return rule != "pattern" }); found {
		t.Fatal("a refused pattern was answered")
	}
}

func TestListsRefuseWhatRE2Refuses(t *testing.T) {
	var lists Lists[int]
	if lists.AddPattern(`(?<=a)b`, 0, 1) {
		t.Fatal("a lookbehind was accepted")
	}
	if !lists.Empty() {
		t.Fatal("a refused pattern was kept")
	}
}

func TestListsAskTheSetsAfterTheirOwnRulesAtEveryStep(t *testing.T) {
	var lists Lists[string]
	lists.AddSet(fakeSet{names: []string{"cdn.example.com"}, zones: []string{"example.com"}}, "first set")
	lists.AddZone("example.com", "zone")
	lists.AddSet(fakeSet{zones: []string{"cdn.example.com", "example.com"}}, "second set")
	lists.AddName("cdn.example.com", "name")
	lists.AddPattern(`cdn`, 0, "pattern")

	got := slices.Collect(lists.Matching("cdn.example.com"))
	want := []string{"name", "first set", "second set", "zone", "first set", "second set", "pattern"}
	if !slices.Equal(got, want) {
		t.Fatalf("matching %v, want %v", got, want)
	}
	if taken, _ := lists.First("cdn.example.com", func(rule string) bool { return rule != "name" }); taken != "first set" {
		t.Fatalf("first %q, want the first set", taken)
	}
}

func TestListsWithOnlyASetAreNotEmpty(t *testing.T) {
	var lists Lists[int]
	lists.AddSet(fakeSet{}, 1)
	if lists.Empty() {
		t.Fatal("lists holding a set are empty")
	}
}
