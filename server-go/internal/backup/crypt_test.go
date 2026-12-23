package backup

import (
	"bytes"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
)

func roundTrip(t *testing.T, size int) {
	plain := bytes.Repeat([]byte("moneyrill backup "), size/17+1)[:size]
	var enc bytes.Buffer
	w, err := NewEncryptWriter(&enc, "a-test-password")
	if err != nil {
		t.Fatal(err)
	}
	// Write in odd pieces: the writer must not care about block boundaries.
	for i := 0; i < len(plain); i += 1000 {
		end := i + 1000
		if end > len(plain) {
			end = len(plain)
		}
		w.Write(plain[i:end])
	}
	if err := w.Close(); err != nil {
		t.Fatal(err)
	}
	var out bytes.Buffer
	if err := Decrypt(&out, bytes.NewReader(enc.Bytes()), "a-test-password"); err != nil {
		t.Fatalf("size %d: %v", size, err)
	}
	if !bytes.Equal(out.Bytes(), plain) {
		t.Fatalf("size %d: the round trip changed the data", size)
	}
}

func TestRoundTripAtEveryBlockEdge(t *testing.T) {
	for _, n := range []int{0, 1, 15, 16, 17, 31, 32, 1000, 65536, 3<<20 + 5} {
		roundTrip(t, n)
	}
}

func TestWrongKeyIsRefused(t *testing.T) {
	var enc bytes.Buffer
	w, _ := NewEncryptWriter(&enc, "right")
	w.Write([]byte("secret"))
	w.Close()
	if err := Decrypt(&bytes.Buffer{}, bytes.NewReader(enc.Bytes()), "wrong"); err == nil {
		t.Fatal("a wrong key must not decrypt")
	}
	if err := Decrypt(&bytes.Buffer{}, bytes.NewReader([]byte("not a backup at all....")), "x"); err == nil {
		t.Fatal("a plain file is not a backup")
	}
}

// The format is scripts/backup.sh's: the openssl command must read what Go wrote, and Go must read what openssl wrote.
func TestSameFormatAsOpenSSL(t *testing.T) {
	openssl, err := exec.LookPath("openssl")
	if err != nil {
		t.Skip("no openssl command")
	}
	dir := t.TempDir()
	plain := bytes.Repeat([]byte("0123456789"), 5000)
	os.WriteFile(filepath.Join(dir, "plain"), plain, 0o600)
	// openssl -> Go
	if out, err := exec.Command(openssl, "enc", "-aes-256-cbc", "-pbkdf2", "-iter", "600000", "-salt", "-pass", "pass:the-key", "-in", filepath.Join(dir, "plain"), "-out", filepath.Join(dir, "from-openssl")).CombinedOutput(); err != nil {
		t.Skipf("this openssl cannot make the file: %v %s", err, out)
	}
	f, _ := os.Open(filepath.Join(dir, "from-openssl"))
	defer f.Close()
	var got bytes.Buffer
	if err := Decrypt(&got, f, "the-key"); err != nil || !bytes.Equal(got.Bytes(), plain) {
		t.Fatalf("Go cannot read an openssl file: %v", err)
	}
	// Go -> openssl
	var enc bytes.Buffer
	w, _ := NewEncryptWriter(&enc, "the-key")
	w.Write(plain)
	w.Close()
	os.WriteFile(filepath.Join(dir, "from-go"), enc.Bytes(), 0o600)
	out, err := exec.Command(openssl, "enc", "-d", "-aes-256-cbc", "-pbkdf2", "-iter", "600000", "-pass", "pass:the-key", "-in", filepath.Join(dir, "from-go")).Output()
	if err != nil || !bytes.Equal(out, plain) {
		t.Fatalf("openssl cannot read a Go file: %v", err)
	}
}

func TestDecryptDumpRefusesAWrongKeyBeforeWriting(t *testing.T) {
	var enc bytes.Buffer
	w, _ := NewEncryptWriter(&enc, "right")
	w.Write(append([]byte("PGDMP"), bytes.Repeat([]byte{1}, 5000)...))
	w.Close()
	var ok bytes.Buffer
	if err := DecryptDump(&ok, bytes.NewReader(enc.Bytes()), "right"); err != nil || ok.Len() != 5005 {
		t.Fatalf("right key: %v, %d bytes", err, ok.Len())
	}
	// Many wrong keys: every one is refused and nothing is written.
	for i := 0; i < 40; i++ {
		var out bytes.Buffer
		if err := DecryptDump(&out, bytes.NewReader(enc.Bytes()), fmt.Sprintf("wrong-%d", i)); err == nil || out.Len() != 0 {
			t.Fatalf("wrong key %d: err %v, %d bytes written", i, err, out.Len())
		}
	}
	// Not a dump at all.
	enc.Reset()
	w, _ = NewEncryptWriter(&enc, "right")
	w.Write([]byte("hello, not a database"))
	w.Close()
	if err := DecryptDump(&bytes.Buffer{}, bytes.NewReader(enc.Bytes()), "right"); err == nil {
		t.Fatal("a file that is not a pg_dump archive must be refused")
	}
}
