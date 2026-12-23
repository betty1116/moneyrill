package tokencrypto

import (
	"encoding/base64"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestTokensRoundTripAndAreSealed(t *testing.T) {
	key, err := ParseKey(strings.Repeat("a", 64)+"\n", "test")
	if err != nil {
		t.Fatal(err)
	}
	const token = "access-production-1234"
	sealed, err := Encrypt(key, token)
	if err != nil {
		t.Fatal(err)
	}
	raw, _ := base64.StdEncoding.DecodeString(sealed)
	if strings.Contains(string(raw), token) {
		t.Error("stored in plain text")
	}
	if got, err := Decrypt(key, sealed); err != nil || got != token {
		t.Errorf("%q %v", got, err)
	}
	if again, _ := Encrypt(key, token); again == sealed {
		t.Error("every encryption needs a fresh nonce")
	}
	raw[len(raw)-1] ^= 1
	if _, err := Decrypt(key, base64.StdEncoding.EncodeToString(raw)); err != ErrWrongKey {
		t.Errorf("tampered: %v", err)
	}
	for _, bad := range []string{"", "AAAA", "not base64!"} {
		if _, err := Decrypt(key, bad); err == nil {
			t.Errorf("%q must fail", bad)
		}
	}
}

func TestKeyProblemsAreExplained(t *testing.T) {
	dir := t.TempDir()
	write := func(name, text string, mode os.FileMode) string {
		p := filepath.Join(dir, name)
		if err := os.WriteFile(p, []byte(text), mode); err != nil {
			t.Fatal(err)
		}
		return p
	}
	good := strings.Repeat("a", 64)
	if _, err := Load("", write("good", good, 0o600)); err != nil {
		t.Error(err)
	}
	if _, err := Load(good, filepath.Join(dir, "missing")); err != nil {
		t.Errorf("TOKEN_KEY wins over the file: %v", err)
	}
	cases := map[string][]string{
		filepath.Join(dir, "missing"):  {"does not exist", "setup.sh"},
		write("bad", "not hex", 0o600): {"64 hex characters"},
	}
	if os.Getuid() != 0 {
		cases[write("locked", good, 0)] = []string{"not readable", "user id 1000"}
	}
	for path, wants := range cases {
		_, err := Load("", path)
		for _, want := range wants {
			if err == nil || !strings.Contains(err.Error(), want) {
				t.Errorf("%s: %v, want %q", filepath.Base(path), err, want)
			}
		}
	}
}
