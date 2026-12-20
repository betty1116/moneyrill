// Package jstext has the few string behaviours of JavaScript that Go does not share: what trim() removes, and lengths
// and cuts in UTF-16 code units.
package jstext

import (
	"strings"
	"unicode/utf16"
)

func isSpace(r rune) bool {
	switch r {
	case '\t', '\n', '\v', '\f', '\r', ' ', 0xa0, 0x1680, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff:
		return true
	}
	return r >= 0x2000 && r <= 0x200a
}

// Trim is String.prototype.trim.
func Trim(s string) string { return strings.TrimFunc(s, isSpace) }

// Len is String.prototype.length.
func Len(s string) int { return len(utf16.Encode([]rune(s))) }

// Prefix is s.slice(0, n): the first n UTF-16 units (a cut inside a surrogate pair drops the half).
func Prefix(s string, n int) string {
	if Len(s) <= n {
		return s
	}
	u := utf16.Encode([]rune(s))[:n]
	if n > 0 && utf16.IsSurrogate(rune(u[n-1])) && u[n-1] < 0xdc00 {
		u = u[:n-1] // a high half with its pair cut off
	}
	return string(utf16.Decode(u))
}
