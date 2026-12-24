// Package compat proves this server reads the secrets existing installations hold: encrypted tokens and passphrases.
//
//	from-node.json  was written by the Node server this one replaced; it cannot be made again, so never edit it.
//	from-go.json    was written here (go test ./src/server/internal/compat -update); a changed format fails on it.
//
// All values are made up.
package compat

import (
	"encoding/json"
	"flag"
	"os"
	"testing"

	"github.com/betty1116/moneyrill/src/server/internal/passphrase"
	"github.com/betty1116/moneyrill/src/server/internal/tokencrypto"
)

var update = flag.Bool("update", false, "rewrite testdata/from-go.json")

type fixture struct {
	Note             string            `json:"note,omitempty"`
	TokenKeyHex      string            `json:"tokenKeyHex"`
	Token            string            `json:"token"`
	EncryptedToken   string            `json:"encryptedToken"`
	Passphrase       string            `json:"passphrase"`
	PassphraseRecord passphrase.Record `json:"passphraseRecord"`
}

func load(t *testing.T, name string) fixture {
	t.Helper()
	b, err := os.ReadFile("../../testdata/" + name)
	if err != nil {
		t.Fatal(err)
	}
	var f fixture
	if err := json.Unmarshal(b, &f); err != nil {
		t.Fatal(err)
	}
	return f
}

func TestGoReadsWhatNodeWrote(t *testing.T) {
	f := load(t, "from-node.json")
	key, err := tokencrypto.ParseKey(f.TokenKeyHex, "fixture")
	if err != nil {
		t.Fatal(err)
	}
	got, err := tokencrypto.Decrypt(key, f.EncryptedToken)
	if err != nil || got != f.Token {
		t.Fatalf("decrypt: %q, %v", got, err)
	}
	other, _ := tokencrypto.ParseKey("ff"+f.TokenKeyHex[2:], "other")
	if _, err := tokencrypto.Decrypt(other, f.EncryptedToken); err == nil {
		t.Fatal("a wrong key must fail")
	}
	if !passphrase.Verify(f.Passphrase, f.PassphraseRecord) {
		t.Fatal("the Node passphrase record must verify in Go (scrypt, NFKC)")
	}
	if passphrase.Verify(f.Passphrase+"x", f.PassphraseRecord) {
		t.Fatal("a wrong passphrase must fail")
	}
}

func TestGoWritesWhatNodeReads(t *testing.T) {
	if !*update {
		t.Skip("run with -update to rewrite from-go.json")
	}
	base := load(t, "from-node.json")
	key, _ := tokencrypto.ParseKey(base.TokenKeyHex, "fixture")
	enc, err := tokencrypto.Encrypt(key, base.Token)
	if err != nil {
		t.Fatal(err)
	}
	rec, err := passphrase.Hash(base.Passphrase)
	if err != nil {
		t.Fatal(err)
	}
	out := fixture{
		Note:        "Made-up values written by the Go server code. Regenerate with: go test ./src/server/internal/compat -update",
		TokenKeyHex: base.TokenKeyHex, Token: base.Token, EncryptedToken: enc,
		Passphrase: base.Passphrase, PassphraseRecord: *rec,
	}
	b, _ := json.MarshalIndent(out, "", "  ")
	if err := os.WriteFile("../../testdata/from-go.json", append(b, '\n'), 0o644); err != nil {
		t.Fatal(err)
	}
}

// Also checked without -update: what is committed still reads back in Go.
func TestCommittedGoFixtureReadsInGo(t *testing.T) {
	if _, err := os.Stat("../../testdata/from-go.json"); err != nil {
		t.Skip("no from-go.json yet")
	}
	f := load(t, "from-go.json")
	key, _ := tokencrypto.ParseKey(f.TokenKeyHex, "fixture")
	if got, err := tokencrypto.Decrypt(key, f.EncryptedToken); err != nil || got != f.Token {
		t.Fatalf("%q %v", got, err)
	}
	if !passphrase.Verify(f.Passphrase, f.PassphraseRecord) {
		t.Fatal("record must verify")
	}
}
