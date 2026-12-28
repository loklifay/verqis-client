// Package contract loads the server documents into the core the XRay container installs.
package contract

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/pem"
	"math/big"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf/serial"
	_ "github.com/xtls/xray-core/main/distro/all"
)

// Written by test/data/install/xray_configurator_test.dart.
const documents = "../../test/data/install/xray_server"

const (
	certificateInContainer = "/opt/amnezia/xray/tls_cert.pem"
	keyInContainer         = "/opt/amnezia/xray/tls_key.pem"
)

func TestTheServerCoreTakesEveryDocument(t *testing.T) {
	paths, err := filepath.Glob(filepath.Join(documents, "*.json"))
	if err != nil {
		t.Fatal(err)
	}
	if len(paths) == 0 {
		t.Fatalf("no documents in %s", documents)
	}
	certificate, key := certificatePair(t)
	for _, path := range paths {
		name := filepath.Base(filepath.Dir(path)) + "/" + strings.TrimSuffix(filepath.Base(path), ".json")
		t.Run(name, func(t *testing.T) {
			raw, err := os.ReadFile(path)
			if err != nil {
				t.Fatal(err)
			}
			raw = bytes.ReplaceAll(raw, []byte(certificateInContainer), []byte(filepath.ToSlash(certificate)))
			raw = bytes.ReplaceAll(raw, []byte(keyInContainer), []byte(filepath.ToSlash(key)))
			config, err := serial.DecodeJSONConfig(bytes.NewReader(raw))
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

func certificatePair(t *testing.T) (string, string) {
	t.Helper()
	private, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	template := &x509.Certificate{
		SerialNumber: big.NewInt(1),
		Subject:      pkix.Name{CommonName: "contract.invalid"},
		DNSNames:     []string{"contract.invalid"},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(time.Hour),
	}
	der, err := x509.CreateCertificate(rand.Reader, template, template, &private.PublicKey, private)
	if err != nil {
		t.Fatal(err)
	}
	encodedKey, err := x509.MarshalECPrivateKey(private)
	if err != nil {
		t.Fatal(err)
	}
	directory := t.TempDir()
	certificate := filepath.Join(directory, "server.crt")
	key := filepath.Join(directory, "server.key")
	write(t, certificate, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}))
	write(t, key, pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: encodedKey}))
	return certificate, key
}

func write(t *testing.T, path string, content []byte) {
	t.Helper()
	if err := os.WriteFile(path, content, 0o600); err != nil {
		t.Fatal(err)
	}
}
