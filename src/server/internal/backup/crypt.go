// Package backup makes the Mac app's daily encrypted database backups. The file format is the one scripts/backup.sh
// writes (`openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -salt`, the key file's text as the password), done here in Go so
// the app needs no OpenSSL, and so a backup from Docker restores into the Mac app and the reverse. Inside is a pg_dump archive (.dump.enc), or the
// SQLite database file itself (.db.enc).
package backup

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"errors"
	"io"
	"strings"
)

const (
	iterations = 600000
	magic      = "Salted__"
)

func keyIV(password string, salt []byte) (key, iv []byte, err error) {
	k, err := pbkdf2.Key(sha256.New, password, salt, iterations, 48)
	if err != nil {
		return nil, nil, err
	}
	return k[:32], k[32:], nil
}

// encryptWriter encrypts what is written to it, with PKCS#7 padding added by Close.
type encryptWriter struct {
	out  io.Writer
	mode cipher.BlockMode
	buf  []byte
}

// NewEncryptWriter writes the "Salted__" header and returns a writer to encrypt into out. Close it to finish.
func NewEncryptWriter(out io.Writer, password string) (io.WriteCloser, error) {
	salt := make([]byte, 8)
	if _, err := rand.Read(salt); err != nil {
		return nil, err
	}
	key, iv, err := keyIV(password, salt)
	if err != nil {
		return nil, err
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	if _, err := out.Write(append([]byte(magic), salt...)); err != nil {
		return nil, err
	}
	return &encryptWriter{out: out, mode: cipher.NewCBCEncrypter(block, iv)}, nil
}

func (w *encryptWriter) Write(p []byte) (int, error) {
	w.buf = append(w.buf, p...)
	n := len(w.buf) - len(w.buf)%aes.BlockSize
	if n > 0 {
		chunk := make([]byte, n)
		w.mode.CryptBlocks(chunk, w.buf[:n])
		if _, err := w.out.Write(chunk); err != nil {
			return 0, err
		}
		w.buf = append(w.buf[:0], w.buf[n:]...)
	}
	return len(p), nil
}

func (w *encryptWriter) Close() error {
	pad := aes.BlockSize - len(w.buf)
	last := append(w.buf, make([]byte, pad)...)
	for i := len(w.buf); i < len(last); i++ {
		last[i] = byte(pad)
	}
	w.mode.CryptBlocks(last, last)
	_, err := w.out.Write(last)
	return err
}

// ErrBadKey is a wrong password or a damaged file (the padding does not check out).
var ErrBadKey = errors.New("cannot decrypt the backup: wrong key, or the file is damaged")

// Decrypt reads an encrypted backup from in and writes the plain dump to out.
func Decrypt(out io.Writer, in io.Reader, password string) error {
	header := make([]byte, 16)
	if _, err := io.ReadFull(in, header); err != nil || string(header[:8]) != magic {
		return errors.New("this is not an encrypted Moneyrill backup")
	}
	key, iv, err := keyIV(password, header[8:])
	if err != nil {
		return err
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return err
	}
	mode := cipher.NewCBCDecrypter(block, iv)
	buf := make([]byte, 1<<20)
	var held []byte // the last block is held back: it carries the padding
	for {
		n, rerr := in.Read(buf)
		if n > 0 {
			held = append(held, buf[:n]...)
			full := len(held) - len(held)%aes.BlockSize
			if len(held)%aes.BlockSize == 0 {
				full -= aes.BlockSize // keep the last whole block back
			}
			if full > 0 {
				plain := make([]byte, full)
				mode.CryptBlocks(plain, held[:full])
				if _, err := out.Write(plain); err != nil {
					return err
				}
				held = append(held[:0], held[full:]...)
			}
		}
		if rerr == io.EOF {
			break
		}
		if rerr != nil {
			return rerr
		}
	}
	if len(held) != aes.BlockSize {
		return ErrBadKey
	}
	last := make([]byte, aes.BlockSize)
	mode.CryptBlocks(last, held)
	pad := int(last[aes.BlockSize-1])
	if pad < 1 || pad > aes.BlockSize {
		return ErrBadKey
	}
	for _, b := range last[aes.BlockSize-pad:] {
		if int(b) != pad {
			return ErrBadKey
		}
	}
	_, err = out.Write(last[:aes.BlockSize-pad])
	return err
}

// kind is what a backup holds, known by how its plain text starts.
type kind struct{ start, what string }

var (
	postgresBackup = kind{"PGDMP", "PostgreSQL"}
	sqliteBackup   = kind{"SQLite format 3\x00", "SQLite"}
)

// DecryptDump is Decrypt for a database backup: the plain text must start as a pg_dump archive or a SQLite file does,
// which catches a wrong key at once, before anything is written (the padding check alone lets about one wrong key in
// 16 through).
func DecryptDump(out io.Writer, in io.Reader, password string) error {
	return decryptAs(out, in, password, postgresBackup, sqliteBackup)
}

// decryptAs is DecryptDump for the given kinds only.
func decryptAs(out io.Writer, in io.Reader, password string, want ...kind) error {
	d := &dumpStart{w: out, want: want}
	if err := Decrypt(d, in, password); err != nil {
		return err
	}
	if !d.ok { // ended before it could be recognised
		return ErrBadKey
	}
	return nil
}

type dumpStart struct {
	w    io.Writer
	want []kind
	head []byte
	ok   bool
}

func (d *dumpStart) Write(p []byte) (int, error) {
	if d.ok {
		return d.w.Write(p)
	}
	d.head = append(d.head, p...)
	starts := func(k kind) bool { return strings.HasPrefix(string(d.head), k.start) }
	for _, k := range d.want {
		if starts(k) {
			d.ok = true
			if _, err := d.w.Write(d.head); err != nil {
				return 0, err
			}
			return len(p), nil
		}
	}
	if len(d.head) < len(sqliteBackup.start) {
		return len(p), nil
	}
	for _, k := range []kind{postgresBackup, sqliteBackup} {
		if starts(k) {
			if k == postgresBackup {
				return 0, errors.New("this backup is of a PostgreSQL installation: update that Moneyrill to a version with SQLite, then make a new backup there")
			}
			return 0, errors.New("this backup is of a " + k.what + " installation, and this one uses " + d.want[0].what)
		}
	}
	return 0, ErrBadKey
}
