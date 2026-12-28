package awgrouter

import (
	"encoding/json"
	"errors"
	"fmt"
	"strings"

	"verqis-awg-router/classify"
	"verqis-awg-router/resolve"
	"verqis.local/netkit/crashes"
)

// errNoSession is a question about a route asked with no session to answer it.
var errNoSession = errors.New("no session is running")

// explainedResolver is who answers for a name, in the words of the desktop service.
type explainedResolver struct {
	Route   resolve.Answerer `json:"route"`
	Address string           `json:"address,omitempty"`
}

// ExplainRoute answers where this session sends a flow named [name] to each comma-separated [addresses], either may be empty.
// The answer is JSON `{"engine": "classifier", "explanations": [...]}` of [classify.Explanation] items, the engine named
// because the client reads three of them, with a `resolver` beside them when the session resolves names itself.
func (r *Router) ExplainRoute(name string, addresses string) (_ string, failure error) {
	defer crashes.Caught(&failure)
	targets, err := readAddresses(addresses)
	if err != nil {
		return "", fmt.Errorf("the address list is not readable: %w", err)
	}

	r.mutex.Lock()
	classifier, resolver := r.classifier, r.resolver
	r.mutex.Unlock()
	if classifier == nil {
		return "", errNoSession
	}

	name = strings.TrimSpace(name)
	var answerer *explainedResolver
	if resolver != nil {
		if by, address, chosen := resolver.Forecast(name); chosen {
			answerer = &explainedResolver{Route: by}
			if address.IsValid() {
				answerer.Address = address.String()
			}
		}
	}
	answer, err := json.Marshal(struct {
		Engine       string                 `json:"engine"`
		Explanations []classify.Explanation `json:"explanations"`
		Resolver     *explainedResolver     `json:"resolver,omitempty"`
	}{"classifier", classifier.Explain(name, targets), answerer})
	if err != nil {
		return "", err
	}
	return string(answer), nil
}

// RecentNames is what the session resolved last, newest first, one name a line.
func (r *Router) RecentNames() (_ string, failure error) {
	defer crashes.Caught(&failure)
	r.mutex.Lock()
	classifier := r.classifier
	r.mutex.Unlock()
	if classifier == nil {
		return "", errNoSession
	}
	return strings.Join(classifier.RecentNames(), "\n"), nil
}
