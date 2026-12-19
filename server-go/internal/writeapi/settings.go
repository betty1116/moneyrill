package writeapi

import (
	"context"
	"encoding/json"
	"time"
	_ "time/tzdata"

	"github.com/betty1116/moneyrill/server-go/internal/readapi"
)

func validZone(z string) bool {
	if z == "" || z == "Local" || utf16Len(z) > 64 {
		return false
	}
	_, err := time.LoadLocation(z)
	return err == nil
}

// SetSyncSchedule is PUT /api/sync/schedule: save the schedule, or {reset:true} for the deployment's default.
func (a API) SetSyncSchedule(ctx context.Context, body any) (any, error) {
	const msg = "Choose how often, a time such as 13:00 and a time zone such as America/New_York"
	o, _ := asObj(body)
	if reset, _ := o["reset"].(bool); reset {
		if _, err := a.DB.Exec(ctx, `DELETE FROM settings WHERE key=$1`, "sync_schedule"); err != nil {
			return nil, err
		}
		return a.reader().SyncSchedule(ctx)
	}
	if o == nil {
		return nil, bad(msg)
	}
	// Unknown keys are dropped (a plain z.object), absent ones get their defaults.
	enabled, ok := o["enabled"].(bool)
	if !ok {
		return nil, bad(msg)
	}
	freq := "days"
	if v, has := o["frequency"]; has {
		f, ok := oneOf(v, "hours", "days", "weekly", "monthly")
		if !ok {
			return nil, bad(msg)
		}
		freq = f
	}
	intField := func(key string, def, lo, hi int64) (int64, bool) {
		v, has := o[key]
		if !has {
			return def, true
		}
		n, ok := isInt(v)
		return n, ok && n >= lo && n <= hi
	}
	every, ok1 := intField("every", 1, 1, 15)
	weekday, ok2 := intField("weekday", 1, 0, 6)
	day, ok3 := intField("day", 1, 1, 28)
	tm, ok4 := o["time"].(string)
	zone, ok5 := o["timezone"].(string)
	if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 || !readapi.ValidTime(tm) || !validZone(zone) {
		return nil, bad(msg)
	}
	if freq == "hours" {
		okStep := false
		for _, h := range []int64{1, 2, 3, 4, 6, 8, 12} {
			okStep = okStep || h == every
		}
		if !okStep {
			return nil, bad(msg)
		}
	}
	saved, _ := json.Marshal(struct {
		Enabled   bool   `json:"enabled"`
		Frequency string `json:"frequency"`
		Every     int64  `json:"every"`
		Weekday   int64  `json:"weekday"`
		Day       int64  `json:"day"`
		Time      string `json:"time"`
		Timezone  string `json:"timezone"`
	}{enabled, freq, every, weekday, day, tm, zone})
	if _, err := a.DB.Exec(ctx, `INSERT INTO settings(key,value) VALUES($1,$2::jsonb) ON CONFLICT (key) DO UPDATE SET value=excluded.value`,
		"sync_schedule", string(saved)); err != nil {
		return nil, err
	}
	return a.reader().SyncSchedule(ctx)
}

// SetCashFlowsFrom is PUT /api/investments/cash-flows-from: a date (not after tomorrow), or null for the automatic one.
func (a API) SetCashFlowsFrom(ctx context.Context, body any) (any, error) {
	const msg = "Use a real date (YYYY-MM-DD) that is not in the future, or null for the automatic one"
	o, ok := asObj(body)
	if !ok {
		return nil, bad(msg)
	}
	v, has := o["date"]
	if !has {
		return nil, bad(msg)
	}
	if v == nil {
		if _, err := a.DB.Exec(ctx, `DELETE FROM settings WHERE key=$1`, "cash_flows_from"); err != nil {
			return nil, err
		}
		return obj2("ok", true), nil
	}
	d, ok := isoDay(v)
	if !ok || d > time.Now().UTC().Add(24*time.Hour).Format("2006-01-02") {
		return nil, bad(msg)
	}
	j, _ := json.Marshal(d)
	if _, err := a.DB.Exec(ctx, `INSERT INTO settings(key,value) VALUES($1,$2::jsonb) ON CONFLICT (key) DO UPDATE SET value=excluded.value`,
		"cash_flows_from", string(j)); err != nil {
		return nil, err
	}
	return obj2("ok", true), nil
}
