// Package ech reads the public names of an ECHConfigList and takes the blocked
// configurations out of it, for the two DNS paths that rewrite an answer. Rewriting the
// answer stays with each side: they speak different DNS libraries.
package ech

import (
	"encoding/binary"
	"strings"
)

// draft13 is the only configuration layout read, any other is skipped by its length as a client would.
const draft13 = 0xfe0d

// FrontsAs answers whether any configuration of an ECHConfigList names [front]
// as its public name.
func FrontsAs(list []byte, front string) bool {
	if len(list) < 2 {
		return false
	}
	configs := list[2:]
	if length := int(binary.BigEndian.Uint16(list)); length <= len(configs) {
		configs = configs[:length]
	}
	for len(configs) >= 4 {
		version := binary.BigEndian.Uint16(configs)
		length := int(binary.BigEndian.Uint16(configs[2:]))
		if len(configs) < 4+length {
			return false
		}
		contents := configs[4 : 4+length]
		configs = configs[4+length:]
		if version != draft13 {
			continue
		}
		if name, ok := publicName(contents); ok && strings.EqualFold(name, front) {
			return true
		}
	}
	return false
}

// Without answers [list] with every configuration that names [front] taken out,
// or nil where nothing else is left or the list cannot be walked to its end: a
// client handed what remains of a broken list might still find the front in it.
func Without(list []byte, front string) []byte {
	if len(list) < 2 || int(binary.BigEndian.Uint16(list)) != len(list)-2 {
		return nil
	}
	configs := list[2:]
	kept := make([]byte, 2, len(list))
	for len(configs) > 0 {
		if len(configs) < 4 {
			return nil
		}
		version := binary.BigEndian.Uint16(configs)
		length := int(binary.BigEndian.Uint16(configs[2:]))
		if len(configs) < 4+length {
			return nil
		}
		entry := configs[:4+length]
		configs = configs[4+length:]
		if version == draft13 {
			if name, ok := publicName(entry[4:]); ok && strings.EqualFold(name, front) {
				continue
			}
		}
		kept = append(kept, entry...)
	}
	if len(kept) == 2 {
		return nil
	}
	binary.BigEndian.PutUint16(kept, uint16(len(kept)-2))
	return kept
}

// publicName walks an ECHConfigContents to its public_name: the key config
// (id, KEM, key, suites), then the maximum name length.
func publicName(contents []byte) (string, bool) {
	if len(contents) < 3 {
		return "", false
	}
	cursor := contents[3:] // config id and KEM
	for range 2 {          // public key, cipher suites
		if len(cursor) < 2 {
			return "", false
		}
		length := int(binary.BigEndian.Uint16(cursor))
		if len(cursor) < 2+length {
			return "", false
		}
		cursor = cursor[2+length:]
	}
	if len(cursor) < 2 {
		return "", false
	}
	length := int(cursor[1]) // after the maximum name length
	if len(cursor) < 2+length {
		return "", false
	}
	return string(cursor[2 : 2+length]), true
}
