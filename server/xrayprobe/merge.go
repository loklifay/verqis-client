package xrayprobe

import (
	"encoding/json"
	"fmt"
	"strconv"
)

// Sections a probe core never reads: no inbound dials it, and the outbound to
// ask is forced, never routed or balanced.
var unread = []string{"outbounds", "inbounds", "routing", "observatory", "burstObservatory"}

// merge puts each document's first outbound, with the outbounds it dials through, into
// one core under tags of its own and answers the tag to force for each. The same
// entrance asked twice shares one tag. Other sections come from the first document, as they differ only by outbounds.
func merge(documents [][]byte) (map[string]any, []string, []error) {
	tags := make([]string, len(documents))
	failures := make([]error, len(documents))
	var merged map[string]any
	var outbounds []any
	asked := map[string]string{}
	for index, raw := range documents {
		var document map[string]any
		if err := json.Unmarshal(raw, &document); err != nil || document == nil {
			failures[index] = fmt.Errorf("%w: not a JSON object", ErrInvalidDocument)
			continue
		}
		chain, err := entrance(document)
		if err != nil {
			failures[index] = err
			continue
		}
		key, err := json.Marshal(chain)
		if err != nil {
			failures[index] = fmt.Errorf("%w: %v", ErrInvalidDocument, err)
			continue
		}
		if tag, ok := asked[string(key)]; ok {
			tags[index] = tag
			continue
		}
		if merged == nil {
			merged = document
			for _, section := range unread {
				delete(merged, section)
			}
		}
		retagged := retag(chain, "probe"+strconv.Itoa(index))
		tags[index] = tagOf(retagged[0])
		asked[string(key)] = tags[index]
		for _, outbound := range retagged {
			outbounds = append(outbounds, outbound)
		}
	}
	if merged != nil {
		merged["outbounds"] = outbounds
	}
	return merged, tags, failures
}

// entrance is the first outbound and every outbound it dials through, as a
// session reaches its server.
func entrance(document map[string]any) ([]map[string]any, error) {
	list, _ := document["outbounds"].([]any)
	if len(list) == 0 {
		return nil, fmt.Errorf("%w: no outbounds", ErrInvalidDocument)
	}
	first, ok := list[0].(map[string]any)
	if !ok {
		return nil, fmt.Errorf("%w: the first outbound is not an object", ErrInvalidDocument)
	}
	byTag := map[string]map[string]any{}
	for _, item := range list {
		if outbound, ok := item.(map[string]any); ok && tagOf(outbound) != "" {
			byTag[tagOf(outbound)] = outbound
		}
	}
	chain := []map[string]any{first}
	taken := map[string]bool{tagOf(first): true}
	for next := 0; next < len(chain); next++ {
		for _, tag := range dialsThrough(chain[next]) {
			if outbound, ok := byTag[tag]; ok && !taken[tag] {
				taken[tag] = true
				chain = append(chain, outbound)
			}
		}
	}
	return chain, nil
}

// dialsThrough names the outbounds [outbound] reaches its server through:
// `sockopt.dialerProxy` and the older `proxySettings.tag`.
func dialsThrough(outbound map[string]any) []string {
	var tags []string
	if stream, ok := outbound["streamSettings"].(map[string]any); ok {
		if sockopt, ok := stream["sockopt"].(map[string]any); ok {
			if tag, ok := sockopt["dialerProxy"].(string); ok && tag != "" {
				tags = append(tags, tag)
			}
		}
	}
	if proxy, ok := outbound["proxySettings"].(map[string]any); ok {
		if tag, ok := proxy["tag"].(string); ok && tag != "" {
			tags = append(tags, tag)
		}
	}
	return tags
}

// retag copies [chain] under tags led by [prefix], references included. The
// first outbound, which may have no tag, is [prefix] itself.
func retag(chain []map[string]any, prefix string) []map[string]any {
	renamed := map[string]string{}
	for index, outbound := range chain {
		if index == 0 {
			renamed[tagOf(outbound)] = prefix
		} else {
			renamed[tagOf(outbound)] = prefix + "." + tagOf(outbound)
		}
	}
	copies := make([]map[string]any, len(chain))
	for index, outbound := range chain {
		copied := deepCopy(outbound)
		copied["tag"] = renamed[tagOf(outbound)]
		if stream, ok := copied["streamSettings"].(map[string]any); ok {
			if sockopt, ok := stream["sockopt"].(map[string]any); ok {
				if tag, ok := sockopt["dialerProxy"].(string); ok && renamed[tag] != "" {
					sockopt["dialerProxy"] = renamed[tag]
				}
			}
		}
		if proxy, ok := copied["proxySettings"].(map[string]any); ok {
			if tag, ok := proxy["tag"].(string); ok && renamed[tag] != "" {
				proxy["tag"] = renamed[tag]
			}
		}
		copies[index] = copied
	}
	return copies
}

func tagOf(outbound map[string]any) string {
	tag, _ := outbound["tag"].(string)
	return tag
}

func deepCopy(outbound map[string]any) map[string]any {
	copied := make(map[string]any, len(outbound))
	for key, value := range outbound {
		copied[key] = deepCopyValue(value)
	}
	return copied
}

func deepCopyValue(value any) any {
	switch typed := value.(type) {
	case map[string]any:
		return deepCopy(typed)
	case []any:
		copied := make([]any, len(typed))
		for index, item := range typed {
			copied[index] = deepCopyValue(item)
		}
		return copied
	default:
		return value
	}
}
