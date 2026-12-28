package classify

import (
	"encoding/json"
	"os"
	"testing"

	"verqis-awg-router/router"
)

// The cases the XRay document of the client and the desktop service are held to as well.
const flowCasesPath = "../../../test/data/traffic/flow_rule_cases.json"

func TestAFlowGoesAsTheSharedCasesSay(t *testing.T) {
	content, err := os.ReadFile(flowCasesPath)
	if err != nil {
		t.Fatal(err)
	}
	var shared struct {
		Cases []struct {
			About   string            `json:"about"`
			Default string            `json:"default"`
			Rules   []json.RawMessage `json:"rules"`
			Asked   []struct {
				Name    string `json:"name"`
				Network string `json:"network"`
				Port    uint16 `json:"port"`
				Decides int    `json:"decides"`
			} `json:"asked"`
		} `json:"cases"`
	}
	if err := json.Unmarshal(content, &shared); err != nil {
		t.Fatal(err)
	}
	if len(shared.Cases) == 0 {
		t.Fatal("no cases in the file")
	}
	protocols := map[string]uint8{"tcp": router.ProtocolTCP, "udp": router.ProtocolUDP}

	for _, testCase := range shared.Cases {
		t.Run(testCase.About, func(t *testing.T) {
			rulesJSON, err := json.Marshal(testCase.Rules)
			if err != nil {
				t.Fatal(err)
			}
			rules := parsed(t, `{"default": "`+testCase.Default+`", "rules": `+string(rulesJSON)+`}`)

			for _, asked := range testCase.Asked {
				matched, found := rules.MatchFlowRule(asked.Name, Traffic{Protocol: protocols[asked.Network], Port: asked.Port})
				if asked.Decides < 0 {
					if found {
						t.Errorf("%s %s/%d: %+v decides, want the default", asked.Name, asked.Network, asked.Port, matched.Rule)
					}
					continue
				}
				var want Rule
				if err := json.Unmarshal(testCase.Rules[asked.Decides], &want); err != nil {
					t.Fatal(err)
				}
				if !found || matched.Rule.Value != want.Value || matched.Rule.Direction != want.Direction {
					t.Errorf("%s %s/%d: %+v decides (%v), want %s %s",
						asked.Name, asked.Network, asked.Port, matched.Rule, found, want.Value, want.Direction)
				}
			}
		})
	}
}
