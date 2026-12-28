package awgrouter

import (
	"encoding/json"
	"reflect"

	"verqis-awg-router/classify"
	"verqis.local/netkit/crashes"
)

// A running session takes the rules and bypass sets on the fly, read by the classifier per flow.
// Open flows keep the old ones, and the resolver and relay read the rest once at start.
var liveKeys = []string{
	"rules", "default", "geoipPath", "geoipTables", "geositePath", "geositeTables", "ruleLists",
	"dpi", "dpiClimb", "dpiClimbMarks", "dpiStrategies", "dpiContent", "stalledToTunnel",
}

// SetPolicy gives the running session the rules, the default and the bypass sets of [policy].
// It answers false and changes nothing where the policy differs in anything else.
func (r *Router) SetPolicy(policy string) (_ bool, failure error) {
	defer crashes.Caught(&failure)
	r.mutex.Lock()
	classifier, current, tunnelled := r.classifier, r.policy, r.tunnelled
	r.mutex.Unlock()
	if classifier == nil {
		return false, errNoSession
	}
	same, err := sameBesideRules(current, policy)
	if err != nil || !same {
		return false, err
	}
	rules, err := classify.ParseRules(policy)
	if err != nil {
		return false, err
	}
	if !tunnelled && rules.NeedsTunnel() {
		return false, nil
	}

	r.mutex.Lock()
	defer r.mutex.Unlock()
	if r.classifier != classifier {
		return false, errNoSession
	}
	classifier.SetRules(rules)
	r.policy = policy
	r.log("the session took new rules")
	return true, nil
}

func sameBesideRules(current, next string) (bool, error) {
	var before, after map[string]any
	if err := json.Unmarshal([]byte(current), &before); err != nil {
		return false, err
	}
	if err := json.Unmarshal([]byte(next), &after); err != nil {
		return false, err
	}
	for _, key := range liveKeys {
		delete(before, key)
		delete(after, key)
	}
	return reflect.DeepEqual(before, after), nil
}
