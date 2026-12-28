package classify

import (
	"fmt"
	"testing"
)

func learnedNames(count, paths int) []AutoName {
	names := make([]AutoName, 0, count*paths)
	for index := range count {
		for path := PathTCP4; path < PathTCP4+Path(paths); path++ {
			names = append(names, AutoName{
				Name: fmt.Sprintf("host%d.service.example", index), Rung: 1, Path: path, Source: SourceSilence,
			})
		}
	}
	return names
}

func eachListSize(b *testing.B, run func(b *testing.B, names []AutoName)) {
	for _, count := range []int{16, 256} {
		for _, paths := range []int{1, 4} {
			b.Run(fmt.Sprintf("names=%d/paths=%d", count, paths), func(b *testing.B) {
				run(b, learnedNames(count, paths))
			})
		}
	}
}

func BenchmarkLoadingTheLearnedNames(b *testing.B) {
	eachListSize(b, func(b *testing.B, names []AutoName) {
		b.ReportAllocs()
		for b.Loop() {
			NewAutoList(names, []string{"first", "second"}, 2)
		}
	})
}

func BenchmarkAdoptingTheNamesOfANetwork(b *testing.B) {
	eachListSize(b, func(b *testing.B, names []AutoName) {
		list := NewAutoList(names, []string{"first", "second"}, 2)
		b.ReportAllocs()
		for b.Loop() {
			list.NetworkChanged()
			list.Adopt(names)
		}
	})
}
