// Package tokencrypto encrypts the Plaid access tokens stored in the database. Format, shared with
// server/services/token-crypto.ts: base64( iv[12] | gcm tag[16] | ciphertext ), AES-256-GCM, key = 64 hex characters.
package tokencrypto

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"regexp"
	"strings"
)

var keyShape = regexp.MustCompile(`^[0-9a-fA-F]{64}$`)

// KeyFromFile reads the token key and says, in words that tell what to do, why it cannot be used.
func KeyFromFile(path string) ([]byte, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		switch {
		case errors.Is(err, os.ErrPermission):
			return nil, fmt.Errorf("Cannot read the token key %s: it is not readable by this process. The container runs as user id 1000 (node): make the file readable by that user (chmod 644, or chown 1000).", path)
		case errors.Is(err, os.ErrNotExist):
			return nil, fmt.Errorf("Cannot read the token key %s: it does not exist. Run ./scripts/setup.sh to create one, and keep it: connections cannot be decrypted without it.", path)
		}
		return nil, fmt.Errorf("Cannot read the token key %s: %v.", path, err)
	}
	return ParseKey(string(b), path)
}

// Load is the key from TOKEN_KEY when it is set (the Mac app keeps the key in the Keychain and hands it over this way,
// never in a file), else from the key file.
func Load(keyHex, path string) ([]byte, error) {
	if strings.TrimSpace(keyHex) != "" {
		return ParseKey(keyHex, "TOKEN_KEY")
	}
	return KeyFromFile(path)
}

// ParseKey checks 64 hex characters (openssl rand -hex 32).
func ParseKey(text, where string) ([]byte, error) {
	text = strings.TrimSpace(text)
	if !keyShape.MatchString(text) {
		return nil, fmt.Errorf("The token key %s must be 64 hex characters (openssl rand -hex 32).", where)
	}
	return hex.DecodeString(text)
}

func gcm(key []byte) (cipher.AEAD, error) {
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(block)
}

// Encrypt returns the base64 text stored in the database.
func Encrypt(key []byte, value string) (string, error) {
	g, err := gcm(key)
	if err != nil {
		return "", err
	}
	iv := make([]byte, g.NonceSize())
	if _, err := rand.Read(iv); err != nil {
		return "", err
	}
	sealed := g.Seal(nil, iv, []byte(value), nil) // ciphertext | tag
	n := len(sealed) - g.Overhead()
	out := make([]byte, 0, len(sealed)+len(iv))
	out = append(out, iv...)
	out = append(out, sealed[n:]...) // tag
	out = append(out, sealed[:n]...) // ciphertext
	return base64.StdEncoding.EncodeToString(out), nil
}

// ErrWrongKey: the value was encrypted with another key (or is damaged), so it cannot be read again.
var ErrWrongKey = errors.New("cannot decrypt: wrong key or damaged value")

// Decrypt reverses Encrypt, and anything the Node server wrote.
func Decrypt(key []byte, value string) (string, error) {
	b, err := base64.StdEncoding.DecodeString(value)
	if err != nil || len(b) < 28 {
		return "", errors.New("invalid encrypted value")
	}
	g, err := gcm(key)
	if err != nil {
		return "", err
	}
	iv, tag, data := b[:12], b[12:28], b[28:]
	plain, err := g.Open(nil, iv, append(append([]byte{}, data...), tag...), nil)
	if err != nil {
		return "", ErrWrongKey
	}
	return string(plain), nil
}
