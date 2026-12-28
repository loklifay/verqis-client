// Package validate names the part of an XRay document the core refuses to
// build, for the desktop service and the Android wrapper alike.
package validate

import (
	"bytes"
	"encoding/json"
	"errors"
	"strings"

	"github.com/xtls/xray-core/infra/conf"
	"github.com/xtls/xray-core/infra/conf/serial"
)

// Rejection is the part of a document the core would not build. Message is the
// core's words, which name servers, for the asker alone.
type Rejection struct {
	Section string `json:"section"`
	Tag     string `json:"tag,omitempty"`
	Message string `json:"message"`
}

// The section of a rejection that no single part of the document accounts for.
const wholeDocument = "document"

// Document builds raw without starting anything. Nil means the core takes it.
func Document(raw []byte) *Rejection {
	config, err := serial.DecodeJSONConfig(bytes.NewReader(raw))
	if err != nil {
		return &Rejection{Section: decodedSection(err), Message: err.Error()}
	}
	return firstRejection(config)
}

// firstRejection builds each part on its own, in the order Build does, so the
// answer can say which part it was without reading the core's sentences.
func firstRejection(config *conf.Config) *Rejection {
	rejected := func(section string, err error) *Rejection {
		return &Rejection{Section: section, Message: err.Error()}
	}
	if config.Stats != nil {
		if _, err := config.Stats.Build(); err != nil {
			return rejected("stats", err)
		}
	}
	if config.RouterConfig != nil {
		if _, err := config.RouterConfig.Build(); err != nil {
			return rejected("routing", err)
		}
	}
	if config.DNSConfig != nil {
		if _, err := config.DNSConfig.Build(); err != nil {
			return rejected("dns", err)
		}
	}
	if config.Policy != nil {
		if _, err := config.Policy.Build(); err != nil {
			return rejected("policy", err)
		}
	}
	if config.FakeDNS != nil {
		if _, err := config.FakeDNS.Build(); err != nil {
			return rejected("fakeDns", err)
		}
	}
	for _, outbound := range config.OutboundConfigs {
		if _, err := outbound.Build(); err != nil {
			return &Rejection{Section: "outbounds", Tag: outbound.Tag, Message: err.Error()}
		}
	}
	if _, err := config.Build(); err != nil {
		return rejected(wholeDocument, err)
	}
	return nil
}

// decodedSection is the top-level key a decoding error sits under. The decoder
// names the path of a value of the wrong type, a syntax error has none.
func decodedSection(err error) string {
	var typed *json.UnmarshalTypeError
	if errors.As(err, &typed) && typed.Field != "" {
		section, _, _ := strings.Cut(typed.Field, ".")
		return section
	}
	return wholeDocument
}
