package rulelist

import (
	"fmt"
	"runtime"
	"slices"
	"testing"
)

func BenchmarkALookupInALargeList(b *testing.B) {
	for _, entries := range []int{100_000, 300_000} {
		names, zones := syntheticList(entries)
		set, held := parsedWithHeap(b, names, zones)
		b.Run(fmt.Sprintf("%d entries/name", entries), func(b *testing.B) {
			b.ReportAllocs()
			b.ReportMetric(float64(held), "held-B")
			for index := range b.N {
				if !set.HasName(names[index%len(names)]) {
					b.Fatal("a name of the list was not found")
				}
			}
		})
		b.Run(fmt.Sprintf("%d entries/zone", entries), func(b *testing.B) {
			b.ReportAllocs()
			b.ReportMetric(float64(held), "held-B")
			for index := range b.N {
				if !set.HasZone(zones[index%len(zones)]) {
					b.Fatal("a zone of the list was not found")
				}
			}
		})
	}
}

func syntheticList(entries int) (names, zones []string) {
	for index := range entries {
		value := fmt.Sprintf("host%06d.site%04d.example.com", index, index%7919)
		if index%2 == 0 {
			names = append(names, value)
		} else {
			zones = append(zones, value)
		}
	}
	return names, zones
}

// parsedWithHeap answers the heap a parsed set holds, its file bytes included,
// read into a slice of the file's size as [os.ReadFile] does.
func parsedWithHeap(b *testing.B, names, zones []string) (*Set, uint64) {
	encoded := Encode(names, zones)
	var before, after runtime.MemStats
	runtime.GC()
	runtime.ReadMemStats(&before)
	set, err := Parse(slices.Clone(encoded))
	if err != nil {
		b.Fatal(err)
	}
	runtime.GC()
	runtime.ReadMemStats(&after)
	runtime.KeepAlive(set)
	runtime.KeepAlive(encoded)
	return set, after.HeapAlloc - before.HeapAlloc
}
