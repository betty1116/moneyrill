package httpapi

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"strings"

	"github.com/betty1116/moneyrill/server-go/internal/apierr"
	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
	"github.com/betty1116/moneyrill/server-go/internal/syncer"
	"github.com/betty1116/moneyrill/server-go/internal/writeapi"
)

// jsonBody reads a request body the way Fastify does: none without a content type, JSON when the type says so (an
// empty or invalid body is a 400), plain text as a string. limit is the body limit in bytes.
func jsonBody(w http.ResponseWriter, r *http.Request, limit int64) (any, error) {
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, limit))
	if err != nil {
		return nil, apierr.New(413, "Request body is too large")
	}
	ct := strings.ToLower(r.Header.Get("Content-Type"))
	switch {
	case ct == "":
		return nil, nil
	case strings.HasPrefix(ct, "application/json"):
		if len(raw) == 0 {
			return nil, apierr.Bad("Body cannot be empty when content-type is set to 'application/json'")
		}
		var v any
		if err := json.Unmarshal(raw, &v); err != nil {
			return nil, apierr.Bad("Body is not valid JSON but content-type is set to 'application/json'")
		}
		return v, nil
	case strings.HasPrefix(ct, "text/plain"):
		return string(raw), nil
	}
	return nil, apierr.New(415, "Unsupported Media Type: "+r.Header.Get("Content-Type"))
}

type writeFn func(ctx context.Context, r *http.Request, body any) (any, error)

// writeRoute registers a route that answers with a JSON value (200) or an error.
func writeRoute(mux *http.ServeMux, pattern string, limit int64, fn writeFn) {
	mux.HandleFunc(pattern, func(w http.ResponseWriter, r *http.Request) {
		var body any
		if r.Method != http.MethodGet && r.Method != http.MethodDelete {
			var err error
			if body, err = jsonBody(w, r, limit); err != nil {
				fail(w, r, err)
				return
			}
		}
		v, err := fn(r.Context(), r, body)
		if err != nil {
			fail(w, r, err)
			return
		}
		b, err := pgjson.Marshal(v)
		if err != nil {
			fail(w, r, err)
			return
		}
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.Write(b) //nolint:errcheck
	})
}

const defaultBodyLimit = 12 * 1024 * 1024

func registerWrites(mux *http.ServeMux, wr writeapi.API) {
	writeRoute(mux, "POST /api/accounts", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.CreateAccount(ctx, b)
	})
	writeRoute(mux, "PATCH /api/accounts/{id}", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.UpdateAccount(ctx, r.PathValue("id"), b)
	})
	writeRoute(mux, "PUT /api/accounts/{id}/holdings", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.SetManualHoldings(ctx, r.PathValue("id"), b)
	})
	writeRoute(mux, "POST /api/transactions", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.CreateTransaction(ctx, b)
	})
	writeRoute(mux, "PATCH /api/transactions/{id}", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.UpdateTransaction(ctx, r.PathValue("id"), b)
	})
	writeRoute(mux, "DELETE /api/transactions/{id}", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.DeleteTransaction(ctx, r.PathValue("id"))
	})
	writeRoute(mux, "PUT /api/transactions/{id}/splits", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.SetSplits(ctx, r.PathValue("id"), b)
	})
	writeRoute(mux, "DELETE /api/transactions/{id}/splits", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.RemoveSplits(ctx, r.PathValue("id"))
	})
	idRoute := func(method, path string, fn func(ctx context.Context, id int64, body any) (any, error)) {
		writeRoute(mux, method+" "+path, defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
			id, err := writeapi.IDParam(r.PathValue("id"))
			if err != nil {
				return nil, err
			}
			return fn(ctx, id, b)
		})
	}
	writeRoute(mux, "POST /api/categories", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.CreateCategory(ctx, b)
	})
	idRoute("PATCH", "/api/categories/{id}", wr.UpdateCategory)
	idRoute("DELETE", "/api/categories/{id}", func(ctx context.Context, id int64, _ any) (any, error) { return wr.DeleteCategory(ctx, id) })
	writeRoute(mux, "POST /api/category-groups", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.CreateGroup(ctx, b)
	})
	idRoute("PATCH", "/api/category-groups/{id}", wr.UpdateGroup)
	idRoute("DELETE", "/api/category-groups/{id}", func(ctx context.Context, id int64, _ any) (any, error) { return wr.DeleteGroup(ctx, id) })
	writeRoute(mux, "POST /api/rules", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.CreateRule(ctx, b)
	})
	writeRoute(mux, "POST /api/rules/preview", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.PreviewRule(ctx, b)
	})
	writeRoute(mux, "POST /api/rules/order", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.ReorderRules(ctx, b)
	})
	idRoute("PATCH", "/api/rules/{id}", wr.UpdateRule)
	writeRoute(mux, "POST /api/rules/{id}/apply", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		id, err := writeapi.IDParam(r.PathValue("id"))
		if err != nil {
			return nil, err
		}
		return wr.ApplyRule(ctx, id)
	})
	writeRoute(mux, "DELETE /api/rules/{id}", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		id, err := writeapi.IDParam(r.PathValue("id"))
		if err != nil {
			return nil, err
		}
		return wr.DeleteRule(ctx, id, r.URL.Query().Get("revert") == "true")
	})
	writeRoute(mux, "PUT /api/sync/schedule", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.SetSyncSchedule(ctx, b)
	})
	writeRoute(mux, "PUT /api/investments/cash-flows-from", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.SetCashFlowsFrom(ctx, b)
	})
	writeRoute(mux, "POST /api/import", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.ImportArchive(ctx, b)
	})
	writeRoute(mux, "POST /api/transactions/import-monarch", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return wr.ImportMonarch(ctx, b)
	})
}

// registerSync adds the routes that talk to Plaid. A sync keeps going if the browser goes away.
func registerSync(mux *http.ServeMux, sv *syncer.Service) {
	detached := func(ctx context.Context) context.Context { return context.WithoutCancel(ctx) }
	writeRoute(mux, "POST /api/sync", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		res, err := sv.SyncAll(detached(ctx))
		return res.Row(), err
	})
	writeRoute(mux, "POST /api/sandbox-samples", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		res, err := sv.SandboxSamples(detached(ctx))
		return res.Row(), err
	})
	writeRoute(mux, "POST /api/link", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return sv.CreateLink(ctx, b)
	})
	writeRoute(mux, "POST /api/exchange", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		res, err := sv.Exchange(detached(ctx), b)
		return res.Row(), err
	})
	writeRoute(mux, "POST /api/connections/{id}/disconnect", defaultBodyLimit, func(ctx context.Context, r *http.Request, b any) (any, error) {
		return sv.Disconnect(ctx, r.PathValue("id"))
	})
}
