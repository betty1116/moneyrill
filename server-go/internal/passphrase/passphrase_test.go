package passphrase

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestHashIsSaltedAndVerifies(t *testing.T) {
	const pass = "correct horse battery staple"
	a, err := Hash(pass)
	if err != nil {
		t.Fatal(err)
	}
	b, _ := Hash(pass)
	if a.Hash == b.Hash || a.Salt == b.Salt {
		t.Error("every hash needs its own salt")
	}
	if text, _ := json.Marshal(a); strings.Contains(string(text), pass) {
		t.Error("the passphrase must not be stored")
	}
	if !Verify(pass, *a) || Verify(pass+"x", *a) {
		t.Error("verify")
	}
	if _, err := Hash("short"); err == nil || !strings.Contains(err.Error(), "at least 12") {
		t.Error(err)
	}
}
