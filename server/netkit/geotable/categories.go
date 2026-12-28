package geotable

import (
	"fmt"
	"os"
	"regexp"
	"strings"

	"verqis.local/netkit/nameindex"
)

// The `Domain.Type` of v2geo.
const (
	domainKeyword = 0
	domainRegex   = 1
	domainZone    = 2
	domainName    = 3
)

// Category is the names of one `geosite` category, matched as the core matches them.
type Category struct {
	names    map[string]struct{}
	zones    map[string]struct{}
	keywords []string
	patterns []*regexp.Regexp
}

// Holds answers whether the category takes [name], given canonical.
func (c *Category) Holds(name string) bool {
	if _, found := c.names[name]; found {
		return true
	}
	for zone := name; zone != ""; _, zone, _ = strings.Cut(zone, ".") {
		if _, found := c.zones[zone]; found {
			return true
		}
	}
	for _, keyword := range c.keywords {
		if strings.Contains(name, keyword) {
			return true
		}
	}
	for _, pattern := range c.patterns {
		if pattern.MatchString(name) {
			return true
		}
	}
	return false
}

// LoadCategories reads [path], a `geosite.dat`, and answers the category of each of [codes].
// One the table lacks holds no name and is no error, a table that cannot be read is.
func LoadCategories(path string, codes []string) (map[string]*Category, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("read the geosite table: %w", err)
	}
	return Categories(data, codes)
}

// Categories is [LoadCategories] on bytes already in hand. The answer is keyed by the codes as
// asked: `google` is the whole category, `google@ads@cn` its names that carry both attributes.
func Categories(data []byte, codes []string) (map[string]*Category, error) {
	type wanted struct {
		attributes []string
		category   *Category
	}
	byBase := map[string][]wanted{}
	found := make(map[string]*Category, len(codes))
	for _, code := range codes {
		if _, seen := found[code]; seen {
			continue
		}
		parts := strings.Split(strings.ToLower(strings.TrimSpace(code)), "@")
		category := &Category{names: map[string]struct{}{}, zones: map[string]struct{}{}}
		found[code] = category
		byBase[parts[0]] = append(byBase[parts[0]], wanted{attributes: parts[1:], category: category})
	}

	err := eachField(data, func(number, wire int, value []byte, _ uint64) error {
		if number != 1 || wire != wireBytes {
			return nil
		}
		base, err := codeOf(value)
		if err != nil || len(byBase[base]) == 0 {
			return err
		}
		return eachField(value, func(number, wire int, value []byte, _ uint64) error {
			if number != 2 || wire != wireBytes {
				return nil
			}
			kind, text, attributes, err := readDomain(value)
			if err != nil {
				return err
			}
			for _, each := range byBase[base] {
				if !carriesAll(attributes, each.attributes) {
					continue
				}
				if err := each.category.add(kind, text); err != nil {
					return fmt.Errorf("the geosite category %q: %w", base, err)
				}
			}
			return nil
		})
	})
	if err != nil {
		return nil, err
	}
	return found, nil
}

func (c *Category) add(kind uint64, value string) error {
	if value == "" {
		return nil
	}
	switch kind {
	case domainKeyword:
		c.keywords = append(c.keywords, strings.ToLower(value))
	case domainRegex:
		pattern, err := regexp.Compile(value)
		if err != nil {
			return err
		}
		c.patterns = append(c.patterns, pattern)
	case domainZone:
		c.zones[nameindex.Canonical(value)] = struct{}{}
	case domainName:
		c.names[nameindex.Canonical(value)] = struct{}{}
	}
	return nil
}

// codeOf reads the code of one entry, lowered. A repeated scalar keeps its last value.
func codeOf(entry []byte) (string, error) {
	var code string
	err := eachField(entry, func(number, wire int, value []byte, _ uint64) error {
		if number == 1 && wire == wireBytes {
			code = strings.ToLower(string(value))
		}
		return nil
	})
	return code, err
}

func readDomain(data []byte) (kind uint64, text string, attributes []string, err error) {
	err = eachField(data, func(number, wire int, value []byte, scalar uint64) error {
		switch {
		case number == 1 && wire == wireVarint:
			kind = scalar
		case number == 2 && wire == wireBytes:
			text = string(value)
		case number == 3 && wire == wireBytes:
			attribute, err := codeOf(value)
			attributes = append(attributes, attribute)
			return err
		}
		return nil
	})
	return kind, text, attributes, err
}

func carriesAll(attributes, wanted []string) bool {
	for _, each := range wanted {
		carried := false
		for _, attribute := range attributes {
			carried = carried || attribute == each
		}
		if !carried {
			return false
		}
	}
	return true
}
