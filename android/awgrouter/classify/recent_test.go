package classify

import (
	"fmt"
	"slices"
	"testing"

	"golang.org/x/net/dns/dnsmessage"
)

func TestARecentNameMovesToTheFrontRatherThanRepeating(t *testing.T) {
	var recent Recent
	recent.Note("a.example")
	recent.Note("b.example")
	recent.Note("a.example")

	if got := recent.Names(); !slices.Equal(got, []string{"a.example", "b.example"}) {
		t.Fatalf("got %v", got)
	}
}

func TestTheOldestNameGivesWayPastTheLimit(t *testing.T) {
	var recent Recent
	for index := range recentLimit + 5 {
		recent.Note(fmt.Sprintf("n%d.example", index))
	}

	names := recent.Names()
	if len(names) != recentLimit {
		t.Fatalf("kept %d names", len(names))
	}
	if names[0] != fmt.Sprintf("n%d.example", recentLimit+4) || names[len(names)-1] != "n5.example" {
		t.Fatalf("kept %s to %s", names[0], names[len(names)-1])
	}
}

func TestAnAnswerTeachesTheNameItWasAskedFor(t *testing.T) {
	classifier := NewClassifier(Rules{}, nil, nil, nil)
	classifier.ObserveDNS(response(t, "video.example.",
		dnsmessage.Resource{
			Header: header("video.example.", dnsmessage.TypeA, 60),
			Body:   &dnsmessage.AResource{A: [4]byte{203, 0, 113, 7}},
		},
	))

	if got := classifier.RecentNames(); !slices.Equal(got, []string{"video.example"}) {
		t.Fatalf("got %v", got)
	}
}
