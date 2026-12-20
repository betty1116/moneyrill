package httpapi

import (
	"crypto/sha256"
	"encoding/base64"
	"io/fs"
	"mime"
	"net/http"
	"path"
	"regexp"
	"strings"
)

func init() {
	// Go's built-in table lacks these; the Node server sends them.
	mime.AddExtensionType(".webmanifest", "application/manifest+json")
	mime.AddExtensionType(".ico", "image/vnd.microsoft.icon")
	mime.AddExtensionType(".js", "application/javascript; charset=utf-8")
}

var inlineScript = regexp.MustCompile(`<script([^>]*)>([\s\S]*?)</script>`)
var hasSrc = regexp.MustCompile(`\ssrc=`)

// ContentSecurityPolicy is server/app.ts contentSecurityPolicy(): scripts only from the app itself, Plaid Link, and
// the inline scripts of index.html by hash (the theme script that runs before the first paint).
func ContentSecurityPolicy(indexHTML string) string {
	var hashes []string
	for _, m := range inlineScript.FindAllStringSubmatch(indexHTML, -1) {
		if hasSrc.MatchString(m[1]) {
			continue
		}
		sum := sha256.Sum256([]byte(m[2]))
		hashes = append(hashes, "'sha256-"+base64.StdEncoding.EncodeToString(sum[:])+"'")
	}
	return strings.Join([]string{
		"default-src 'self'",
		strings.TrimSpace("script-src 'self' https://cdn.plaid.com " + strings.Join(hashes, " ")),
		"style-src 'self' 'unsafe-inline'",
		"img-src 'self' data: https:",
		"font-src 'self' data:",
		"connect-src 'self' https://*.plaid.com",
		"frame-src https://cdn.plaid.com",
		"object-src 'none'",
		"base-uri 'self'",
		"form-action 'self'",
		"frame-ancestors 'none'",
	}, "; ")
}

// staticHandler serves the built UI: a file when one matches, otherwise index.html (the app routes in the browser).
func staticHandler(ui fs.FS) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet && r.Method != http.MethodHead {
			writeJSON(w, 404, map[string]string{"error": "Unknown endpoint"})
			return
		}
		if ui == nil {
			http.Error(w, "The web UI is not built: run npm run build, or set UI_DIR", http.StatusNotFound)
			return
		}
		w.Header().Set("Cache-Control", "public, max-age=0")
		name := strings.TrimPrefix(path.Clean("/"+r.URL.Path), "/")
		if name != "" && name != "index.html" {
			if st, err := fs.Stat(ui, name); err == nil && !st.IsDir() {
				http.ServeFileFS(w, r, ui, name)
				return
			}
		}
		serveIndex(w, r, ui)
	})
}

// serveIndex writes index.html directly (not through ServeFileFS, which redirects /index.html to ./).
func serveIndex(w http.ResponseWriter, r *http.Request, ui fs.FS) {
	b, err := fs.ReadFile(ui, "index.html")
	if err != nil {
		http.Error(w, "The web UI is not built: run npm run build, or set UI_DIR", http.StatusNotFound)
		return
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	if r.Method != http.MethodHead {
		w.Write(b) //nolint:errcheck
	}
}
