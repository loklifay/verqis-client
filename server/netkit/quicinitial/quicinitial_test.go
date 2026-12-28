package quicinitial

import (
	"crypto/hkdf"
	"crypto/sha256"
	"encoding/hex"
	"testing"
)

// RFC 9001 appendix A.1 and RFC 9369 appendix A.1.
func TestTheInitialKeysAreTheOnesTheRfcsDerive(t *testing.T) {
	destination, _ := hex.DecodeString("8394c8f03e515708")
	for name, test := range map[string]struct {
		version     Version
		key, iv, hp string
	}{
		"version 1": {V1, "1f369613dd76d5467730efcbe3b1a22d", "fa044b2f42a3fd3b46fb255c", "9f50449e04a0e810283a1e9933adedd2"},
		"version 2": {V2, "8b1a0bc121284290a29e0971b5cd045d", "91f73e2351d8fa91660e909f", "45b95e15235d6f45a6b19cbcb0294ba9"},
	} {
		t.Run(name, func(t *testing.T) {
			secret, err := hkdf.Extract(sha256.New, destination, test.version.Salt)
			if err != nil {
				t.Fatal(err)
			}
			client, err := ExpandLabel(secret, "client in", sha256.Size)
			if err != nil {
				t.Fatal(err)
			}
			for label, want := range map[string]string{
				test.version.KeyLabel: test.key,
				test.version.IVLabel:  test.iv,
				test.version.HPLabel:  test.hp,
			} {
				got, err := ExpandLabel(client, label, len(want)/2)
				if err != nil {
					t.Fatal(err)
				}
				if hex.EncodeToString(got) != want {
					t.Errorf("%s = %x, want %s", label, got, want)
				}
			}

			keys, err := Client(test.version, destination)
			if err != nil {
				t.Fatal(err)
			}
			if hex.EncodeToString(keys.IV) != test.iv {
				t.Errorf("Client() IV = %x, want %s", keys.IV, test.iv)
			}
		})
	}
}
