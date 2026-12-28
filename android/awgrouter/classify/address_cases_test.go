package classify

import (
	"encoding/json"
	"net/netip"
	"os"
	"strconv"
	"testing"

	"verqis-awg-router/router"
)

// The cases the client's draft and the desktop service are held to as well.
const addressCasesPath = "../../../test/data/traffic/address_rule_cases.json"

func TestAnAddressGoesAsTheSharedCasesSay(t *testing.T) {
	content, err := os.ReadFile(addressCasesPath)
	if err != nil {
		t.Fatal(err)
	}
	var shared struct {
		Cases []struct {
			About     string              `json:"about"`
			Default   string              `json:"default"`
			Countries map[string][]string `json:"countries"`
			Rules     []json.RawMessage   `json:"rules"`
			Asked     string              `json:"asked"`
			Goes      string              `json:"goes"`
			Decides   int                 `json:"decides"`
		} `json:"cases"`
	}
	if err := json.Unmarshal(content, &shared); err != nil {
		t.Fatal(err)
	}
	if len(shared.Cases) == 0 {
		t.Fatal("no cases in the file")
	}
	goes := map[string]router.Direction{
		"tunnel": router.DirectionTunnel,
		"bypass": router.DirectionDirect,
		"block":  router.DirectionBlock,
	}

	for _, testCase := range shared.Cases {
		t.Run(testCase.About, func(t *testing.T) {
			rulesJSON, err := json.Marshal(testCase.Rules)
			if err != nil {
				t.Fatal(err)
			}
			rules := parsed(t, `{
				"default": "`+testCase.Default+`",
				"geoipPath": `+strconv.Quote(geoTable(t, testCase.Countries))+`,
				"rules": `+string(rulesJSON)+`
			}`)

			matched, found := rules.MatchAddressRule(netip.MustParseAddr(testCase.Asked))
			direction := rules.Default
			if found {
				direction = matched.Direction
			}
			if want, known := goes[testCase.Goes]; !known || direction != want {
				t.Errorf("%s goes %v, want %s", testCase.Asked, direction, testCase.Goes)
			}
			switch {
			case testCase.Decides < 0 && found:
				t.Errorf("%+v decides, want the default", matched.Rule)
			case testCase.Decides >= 0:
				var want Rule
				if err := json.Unmarshal(testCase.Rules[testCase.Decides], &want); err != nil {
					t.Fatal(err)
				}
				if !found || matched.Rule.Kind != want.Kind || matched.Rule.Value != want.Value {
					t.Errorf("%+v decides (%v), want %s %s", matched.Rule, found, want.Kind, want.Value)
				}
			}
		})
	}
}
