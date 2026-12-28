package xray

import (
	"encoding/json"
	"reflect"
	"testing"
)

func TestVerqisValidateAnswersTheRefusedPartAsJSON(t *testing.T) {
	for name, test := range map[string]struct {
		document string
		want     map[string]string
	}{
		"a document the core takes": {
			`{"outbounds": [{"protocol": "freedom", "tag": "proxy"}]}`, nil,
		},
		"an outbound with a tag": {
			`{"outbounds": [{"protocol": "freedom", "tag": "proxy", "settings": {"redirect": 5}}]}`,
			map[string]string{"section": "outbounds", "tag": "proxy"},
		},
		"a section without one": {
			`{"outbounds": [{"protocol": "freedom"}], "policy": {"levels": "none"}}`,
			map[string]string{"section": "policy"},
		},
	} {
		t.Run(name, func(t *testing.T) {
			answer, err := Validate(test.document)
			if err != nil {
				t.Fatal(err)
			}
			if test.want == nil {
				if answer != "" {
					t.Errorf("answered %s, want nothing", answer)
				}
				return
			}
			var got map[string]string
			if err := json.Unmarshal([]byte(answer), &got); err != nil {
				t.Fatal(err)
			}
			if got["message"] == "" {
				t.Error("the core's words were lost")
			}
			delete(got, "message")
			if !reflect.DeepEqual(got, test.want) {
				t.Errorf("answered %v, want %v", got, test.want)
			}
		})
	}
}
