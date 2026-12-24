package httpapi

import "net/http"

// The page the native apps open to connect or reconnect a bank (docs/plans/macos-app.md, "A. A Link sheet opened from
// native SwiftUI"): it makes a link token, opens Plaid Link, and hands the result to the app's web view through the
// script message handler "link" ({ok, cancelled, error}). It is plain HTML and one script file (the CSP allows no
// inline script besides the web app's own), both public: they hold nothing, and every call they make is a signed-in
// /api call. Link's OAuth pop-ups are the web view's job (the Mac app shows them in a sheet).
const linkPageHTML = `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Connect a bank</title>
<style>body{font:15px -apple-system,system-ui,sans-serif;color:#2b2f2b;background:#fff;margin:0;display:flex;min-height:100vh;align-items:center;justify-content:center}
@media (prefers-color-scheme:dark){body{color:#e6e9e5;background:#151815}}p{max-width:30em;text-align:center;padding:0 24px}</style>
<script src="https://cdn.plaid.com/link/v2/stable/link-initialize.js"></script>
</head><body><p id="msg">Connecting to your bank…</p><script src="/plaid/link.js"></script></body></html>`

const linkPageJS = `(function () {
  var msg = document.getElementById('msg');
  var connection = new URLSearchParams(location.search).get('connection');
  function finish(result) {
    try { window.webkit.messageHandlers.link.postMessage(result); } catch (e) { /* opened in a browser: just say it */ }
    msg.textContent = result.ok ? 'Connected. You can close this window.' : (result.cancelled ? 'Cancelled.' : (result.error || 'Something went wrong.'));
  }
  function api(path, body) {
    return fetch('/api' + path, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body || {}) })
      .then(function (r) { return r.json().then(function (d) { if (!r.ok) throw new Error(d.error || 'Request failed'); return d; }); });
  }
  if (!window.Plaid) { finish({ ok: false, error: 'Plaid Link could not be loaded. Check the connection and try again.' }); return; }
  api('/link', connection ? { connectionId: connection } : {}).then(function (config) {
    window.Plaid.create({
      token: config.link_token,
      onSuccess: function (publicToken) {
        msg.textContent = 'Saving the connection…';
        (connection ? api('/sync', {}) : api('/exchange', { public_token: publicToken, products: config.products }))
          .then(function () { finish({ ok: true }); })
          .catch(function (e) { finish({ ok: false, error: 'Connection could not be completed: ' + e.message }); });
      },
      onExit: function (error) { finish(error ? { ok: false, error: error.error_message } : { ok: false, cancelled: true }); },
    }).open();
  }).catch(function (e) { finish({ ok: false, error: e.message }); });
})();`

func registerLinkPage(mux *http.ServeMux) {
	mux.HandleFunc("GET /plaid/link", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store")
		_, _ = w.Write([]byte(linkPageHTML))
	})
	mux.HandleFunc("GET /plaid/link.js", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/javascript; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store")
		_, _ = w.Write([]byte(linkPageJS))
	})
}
