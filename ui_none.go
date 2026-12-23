//go:build !embedui

package moneyrill

import "embed"

// UI is empty in a build without -tags embedui; see ui_embed.go.
var UI embed.FS

// HasEmbeddedUI says whether UI holds the built files.
const HasEmbeddedUI = false
