package syncer

import (
	"context"
	"fmt"
	"strconv"
	"strings"
	"time"
	_ "time/tzdata"

	"github.com/betty1116/moneyrill/src/server/internal/applog"
	"github.com/betty1116/moneyrill/src/server/internal/readapi"
)

// Cron is a five-field cron expression (minute hour day-of-month month day-of-week): numbers, ranges, lists, steps
// (*/5, 1-10/2), and 0 or 7 for Sunday. When both day fields are restricted a day matches if either does, as in cron.
type Cron struct {
	min, hour, dom, month, dow uint64
	domAny, dowAny             bool
}

func parseField(f string, lo, hi int, sunday7 bool) (uint64, bool, error) {
	var set uint64
	any := f == "*"
	for _, part := range strings.Split(f, ",") {
		step := 1
		if base, st, ok := strings.Cut(part, "/"); ok {
			n, err := strconv.Atoi(st)
			if err != nil || n < 1 {
				return 0, false, fmt.Errorf("bad step in %q", f)
			}
			part, step = base, n
		}
		a, b := lo, hi
		switch {
		case part == "*":
		case strings.Contains(part, "-"):
			x, y, _ := strings.Cut(part, "-")
			var err1, err2 error
			a, err1 = strconv.Atoi(x)
			b, err2 = strconv.Atoi(y)
			if err1 != nil || err2 != nil {
				return 0, false, fmt.Errorf("bad range in %q", f)
			}
		default:
			n, err := strconv.Atoi(part)
			if err != nil {
				return 0, false, fmt.Errorf("bad value in %q", f)
			}
			a, b = n, n
			if step > 1 {
				b = hi
			}
		}
		max := hi
		if sunday7 {
			max = 7
		}
		if a < lo || b > max || a > b {
			return 0, false, fmt.Errorf("out of range in %q", f)
		}
		for v := a; v <= b; v += step {
			if sunday7 && v == 7 {
				v = 0
				set |= 1
				break
			}
			set |= 1 << uint(v)
		}
	}
	return set, any, nil
}

// ParseCron reads a cron expression.
func ParseCron(expr string) (Cron, error) {
	f := strings.Fields(expr)
	if len(f) != 5 {
		return Cron{}, fmt.Errorf("a cron expression has five fields")
	}
	var c Cron
	var err error
	if c.min, _, err = parseField(f[0], 0, 59, false); err != nil {
		return c, err
	}
	if c.hour, _, err = parseField(f[1], 0, 23, false); err != nil {
		return c, err
	}
	if c.dom, c.domAny, err = parseField(f[2], 1, 31, false); err != nil {
		return c, err
	}
	if c.month, _, err = parseField(f[3], 1, 12, false); err != nil {
		return c, err
	}
	if c.dow, c.dowAny, err = parseField(f[4], 0, 6, true); err != nil {
		return c, err
	}
	return c, nil
}

// Matches reports whether the minute of t (in t's own zone) is one the expression names.
func (c Cron) Matches(t time.Time) bool {
	if c.min&(1<<uint(t.Minute())) == 0 || c.hour&(1<<uint(t.Hour())) == 0 || c.month&(1<<uint(t.Month())) == 0 {
		return false
	}
	domOK := c.dom&(1<<uint(t.Day())) != 0
	dowOK := c.dow&(1<<uint(t.Weekday())) != 0
	switch {
	case c.domAny && c.dowAny:
		return true
	case c.domAny:
		return dowOK
	case c.dowAny:
		return domOK
	}
	return domOK || dowOK
}

// catchUpWindow is how far back a missed scheduled sync is still worth running (a Mac that slept or was closed).
const catchUpWindow = 36 * time.Hour

// LastDue is the latest scheduled minute at or before now (within the window), in the schedule's zone.
func (c Cron) LastDue(now time.Time, window time.Duration) (time.Time, bool) {
	m := now.Truncate(time.Minute)
	for i := 0; i <= int(window/time.Minute); i++ {
		if t := m.Add(-time.Duration(i) * time.Minute); c.Matches(t) {
			return t, true
		}
	}
	return time.Time{}, false
}

// missedSync says whether the sync due at `due` never ran: there is an earlier run (so this is not a first start) and
// none started since. The app is not always awake or open at the scheduled minute.
func (s *Service) missedSync(ctx context.Context, due time.Time) bool {
	var earlier, since int
	err := s.DB.QueryRow(ctx, "SELECT count(*) FILTER (WHERE started_at < $1), count(*) FILTER (WHERE started_at >= $1) FROM sync_runs", due).Scan(&earlier, &since)
	return err == nil && earlier > 0 && since == 0
}

// Schedule is the saved choice (or the deployment's default), as the worker needs it.
type Schedule struct {
	Enabled  bool
	Cron     string
	Timezone string
}

func (s *Service) schedule(ctx context.Context) (Schedule, error) {
	v, err := (readapi.API{DB: s.DB, Cfg: s.Cfg}).SyncSchedule(ctx)
	if err != nil {
		return Schedule{}, err
	}
	row := v.(interface{ Get(string) any })
	enabled, _ := row.Get("enabled").(bool)
	cron, _ := row.Get("cron").(string)
	tz, _ := row.Get("timezone").(string)
	return Schedule{enabled, cron, tz}, nil
}

// RunScheduler syncs on the saved schedule while ctx lives; it follows a change made in Settings within half a minute.
// Several processes can run it: SyncAll takes an advisory lock, so a second one just answers "busy".
func (s *Service) RunScheduler(ctx context.Context) {
	applied := ""
	var cron Cron
	var loc *time.Location
	var enabled bool
	lastMinute := ""
	caughtUp := ""
	check := func(now time.Time) {
		sch, err := s.schedule(ctx)
		if err != nil {
			applog.Error("sync.schedule", applog.Fields{"message": err.Error()})
			return
		}
		key := fmt.Sprint(sch.Enabled, sch.Cron, sch.Timezone)
		if key != applied {
			c, err1 := ParseCron(sch.Cron)
			l, err2 := time.LoadLocation(sch.Timezone)
			if err1 != nil || err2 != nil {
				applog.Error("sync.schedule", applog.Fields{"message": "the schedule cannot be read"})
				return
			}
			cron, loc, enabled, applied = c, l, sch.Enabled, key
			if enabled {
				applog.Info("sync.worker_ready", applog.Fields{"cron": sch.Cron, "timezone": sch.Timezone})
			} else {
				applog.Info("sync.worker_ready", applog.Fields{"scheduled": "off"})
			}
		}
		if !enabled {
			return
		}
		minute := now.In(loc).Truncate(time.Minute)
		run := func(why string) {
			go func() {
				if r, err := s.SyncAll(context.WithoutCancel(ctx)); err != nil {
					applog.Error("sync.scheduled_failed", applog.Fields{"message": err.Error()})
				} else {
					applog.Info("sync.scheduled", applog.Fields{"status": r.Status, "why": why})
				}
			}()
		}
		if mk := minute.Format(time.RFC3339); cron.Matches(minute) && mk != lastMinute {
			lastMinute = mk
			run("on time")
		} else if due, ok := cron.LastDue(minute, catchUpWindow); ok && due.Format(time.RFC3339) != caughtUp && due.Before(minute) {
			caughtUp = due.Format(time.RFC3339) // ask once per missed minute, whatever the answer
			if s.missedSync(ctx, due) {
				run("catch-up")
			}
		}
	}
	check(time.Now())
	t := time.NewTicker(20 * time.Second)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case now := <-t.C:
			check(now)
		}
	}
}
