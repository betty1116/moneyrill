// Package passphrase hashes and checks the sign-in passphrase. Same record as server/auth/passphrase.ts, so a
// passphrase created by the Node server keeps working: scrypt N=2^15 r=8 p=1, 64-byte key, 16-byte salt, NFKC.
package passphrase

import (
	"crypto/rand"
	"crypto/subtle"
	"encoding/base64"
	"fmt"
	"unicode/utf8"

	"golang.org/x/crypto/scrypt"
	"golang.org/x/text/unicode/norm"
)

const (
	KeyLen    = 64
	MinLength = 12
)

// Record is the JSON stored in settings.auth_passphrase.
type Record struct {
	Salt string `json:"salt"`
	Hash string `json:"hash"`
	N    int    `json:"N"`
	R    int    `json:"r"`
	P    int    `json:"p"`
}

var defaultParams = Record{N: 1 << 15, R: 8, P: 1}

func derive(pass string, salt []byte, n, r, p int) ([]byte, error) {
	return scrypt.Key([]byte(norm.NFKC.String(pass)), salt, n, r, p, KeyLen)
}

func Hash(pass string) (*Record, error) {
	// Node counts UTF-16 units; for the 12-character minimum the difference only matters for astral characters.
	if utf8.RuneCountInString(pass) < MinLength {
		return nil, fmt.Errorf("Use at least %d characters", MinLength)
	}
	salt := make([]byte, 16)
	if _, err := rand.Read(salt); err != nil {
		return nil, err
	}
	key, err := derive(pass, salt, defaultParams.N, defaultParams.R, defaultParams.P)
	if err != nil {
		return nil, err
	}
	return &Record{
		Salt: base64.StdEncoding.EncodeToString(salt), Hash: base64.StdEncoding.EncodeToString(key),
		N: defaultParams.N, R: defaultParams.R, P: defaultParams.P,
	}, nil
}

func Verify(pass string, rec Record) bool {
	salt, err := base64.StdEncoding.DecodeString(rec.Salt)
	if err != nil {
		return false
	}
	want, err := base64.StdEncoding.DecodeString(rec.Hash)
	if err != nil {
		return false
	}
	key, err := derive(pass, salt, rec.N, rec.R, rec.P)
	if err != nil {
		return false
	}
	return subtle.ConstantTimeCompare(key, want) == 1
}
