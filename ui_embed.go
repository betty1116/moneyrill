//go:build embedui

package moneyrill

import "embed"

// UI is the built web UI (npm run build -> dist/), compiled into the binary when building with -tags embedui, so the
// server is one file. Without the tag (day-to-day `go build`) the server serves a dist/ folder instead (UI_DIR).
//
//go:embed all:dist
var UI embed.FS

// HasEmbeddedUI says whether UI holds the built files.
const HasEmbeddedUI = true
