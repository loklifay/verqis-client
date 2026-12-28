package classify

import "verqis.local/dpi"

// ContentKind is a shape of a first datagram, read by its bytes as zapret2 does.
// A voice call reaches an address a gateway named, so no name rule sees it.
type ContentKind uint8

const (
	ContentSTUN ContentKind = iota
	ContentDiscord
	ContentQUIC
)

var contentKinds = map[string]ContentKind{
	dpi.ShapeSTUN:    ContentSTUN,
	dpi.ShapeDiscord: ContentDiscord,
	dpi.ShapeQUIC:    ContentQUIC,
}

func (k ContentKind) match(payload []byte) bool {
	switch k {
	case ContentSTUN:
		return dpi.IsSTUN(payload)
	case ContentDiscord:
		return dpi.IsDiscordIPDiscovery(payload)
	case ContentQUIC:
		return dpi.IsQUICInitial(payload)
	default:
		return false
	}
}

// contentRule pairs a shape with the strategy its datagram is written with.
type contentRule struct {
	kind     ContentKind
	strategy dpi.Strategy
}
