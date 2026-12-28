// Package contract loads the client documents into the core the engines are built from.
package contract

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf/serial"
)

// Written by test/data/install/xray_configurator_test.dart.
const documents = "../../test/data/install/xray_client"

func TestTheEngineCoreTakesEveryClientDocument(t *testing.T) {
	paths, err := filepath.Glob(filepath.Join(documents, "*.json"))
	if err != nil {
		t.Fatal(err)
	}
	if len(paths) == 0 {
		t.Fatalf("no documents in %s", documents)
	}
	for _, path := range paths {
		t.Run(strings.TrimSuffix(filepath.Base(path), ".json"), func(t *testing.T) {
			raw, err := os.ReadFile(path)
			if err != nil {
				t.Fatal(err)
			}
			config, err := serial.DecodeJSONConfig(strings.NewReader(string(raw)))
			if err != nil {
				t.Fatal(err)
			}
			built, err := config.Build()
			if err != nil {
				t.Fatal(err)
			}
			instance, err := core.New(built)
			if err != nil {
				t.Fatal(err)
			}
			if err = instance.Close(); err != nil {
				t.Fatal(err)
			}
		})
	}
}
