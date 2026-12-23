package readapi

import (
	"context"
	"encoding/json"
	"math"
	"regexp"
	"strconv"
	"strings"
	"time"
	_ "time/tzdata" // zone names work on a machine (or a distroless image) without a zone database

	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
)

var hourSteps = []int{1, 2, 3, 4, 6, 8, 12}
var timeRe = regexp.MustCompile(`^([01]\d|2[0-3]):[0-5]\d$`)

// Schedule is server/lib/sync-schedule.ts SyncSchedule. Frequency is empty when the deployment's cron has a shape the
// Settings page cannot show.
type Schedule struct {
	Enabled   bool
	Frequency string
	Every     int
	Weekday   int
	Day       int
	Time      string
	Timezone  string
}

func isTimeZone(z string) bool {
	if z == "" {
		return false
	}
	_, err := time.LoadLocation(z)
	return err == nil
}

func intIn(raw json.RawMessage, lo, hi int) (int, bool) {
	var f float64
	if json.Unmarshal(raw, &f) != nil || f != math.Trunc(f) || f < float64(lo) || f > float64(hi) {
		return 0, false
	}
	return int(f), true
}

// ParseSchedule validates a saved value like the zod schema does (defaults for absent fields, failure otherwise).
func ParseSchedule(raw json.RawMessage) (Schedule, bool) {
	var m map[string]json.RawMessage
	if json.Unmarshal(raw, &m) != nil || m == nil {
		return Schedule{}, false
	}
	s := Schedule{Frequency: "days", Every: 1, Weekday: 1, Day: 1}
	if json.Unmarshal(m["enabled"], &s.Enabled) != nil {
		return Schedule{}, false
	}
	if v, ok := m["frequency"]; ok {
		var f string
		if json.Unmarshal(v, &f) != nil || (f != "hours" && f != "days" && f != "weekly" && f != "monthly") {
			return Schedule{}, false
		}
		s.Frequency = f
	}
	for _, f := range []struct {
		key    string
		lo, hi int
		dst    *int
	}{{"every", 1, 15, &s.Every}, {"weekday", 0, 6, &s.Weekday}, {"day", 1, 28, &s.Day}} {
		if v, ok := m[f.key]; ok {
			n, ok := intIn(v, f.lo, f.hi)
			if !ok {
				return Schedule{}, false
			}
			*f.dst = n
		}
	}
	if json.Unmarshal(m["time"], &s.Time) != nil || !timeRe.MatchString(s.Time) {
		return Schedule{}, false
	}
	if json.Unmarshal(m["timezone"], &s.Timezone) != nil || len(s.Timezone) > 64 || !isTimeZone(s.Timezone) {
		return Schedule{}, false
	}
	if s.Frequency == "hours" {
		ok := false
		for _, h := range hourSteps {
			ok = ok || h == s.Every
		}
		if !ok {
			return Schedule{}, false
		}
	}
	return s, true
}

func stepField(every int) string {
	if every == 1 {
		return "*"
	}
	return "*/" + strconv.Itoa(every)
}

// ScheduleCron is scheduleCron(): the five-field cron expression for a schedule.
func ScheduleCron(s Schedule) string {
	h, _ := strconv.Atoi(s.Time[:2])
	m, _ := strconv.Atoi(s.Time[3:])
	switch s.Frequency {
	case "hours":
		return strconv.Itoa(m) + " " + stepField(s.Every) + " * * *"
	case "weekly":
		return strconv.Itoa(m) + " " + strconv.Itoa(h) + " * * " + strconv.Itoa(s.Weekday)
	case "monthly":
		return strconv.Itoa(m) + " " + strconv.Itoa(h) + " " + strconv.Itoa(s.Day) + " * *"
	}
	return strconv.Itoa(m) + " " + strconv.Itoa(h) + " " + stepField(s.Every) + " * *"
}

var num = regexp.MustCompile(`^\d{1,2}$`)
var stepRe = regexp.MustCompile(`^\*/\d{1,2}$`)

func step(v string) int {
	if v == "*" {
		return 1
	}
	if stepRe.MatchString(v) {
		n, _ := strconv.Atoi(v[2:])
		return n
	}
	return 0
}

func atoi(s string) int { n, _ := strconv.Atoi(s); return n }

func pad(s string) string {
	if len(s) < 2 {
		return "0" + s
	}
	return s
}

// CronSchedule is cronSchedule(): the schedule a cron expression stands for, or false for a shape Settings cannot show.
// The result has Frequency, Every, Weekday, Day and Time set (the same defaults as the Node base object).
func CronSchedule(cron string) (Schedule, bool) {
	f := strings.Fields(cron)
	if len(f) != 5 || f[3] != "*" {
		return Schedule{}, false
	}
	mi, h, dom, dow := f[0], f[1], f[2], f[4]
	if !num.MatchString(mi) || atoi(mi) > 59 {
		return Schedule{}, false
	}
	base := Schedule{Weekday: 1, Day: 1, Every: 1}
	if dom == "*" && dow == "*" && !num.MatchString(h) {
		every := step(h)
		for _, s := range hourSteps {
			if every != 0 && s == every {
				base.Frequency, base.Every, base.Time = "hours", every, "00:"+pad(mi)
				return base, true
			}
		}
		return Schedule{}, false
	}
	if !num.MatchString(h) || atoi(h) > 23 {
		return Schedule{}, false
	}
	base.Time = pad(h) + ":" + pad(mi)
	if dom == "*" && len(dow) == 1 && dow[0] >= '0' && dow[0] <= '6' {
		base.Frequency, base.Weekday = "weekly", atoi(dow)
		return base, true
	}
	if num.MatchString(dom) && dow == "*" && atoi(dom) >= 1 && atoi(dom) <= 28 {
		base.Frequency, base.Day = "monthly", atoi(dom)
		return base, true
	}
	if dow == "*" {
		if every := step(dom); every != 0 && every <= 15 {
			base.Frequency, base.Every = "days", every
			return base, true
		}
	}
	return Schedule{}, false
}

// SyncSchedule is GET /api/sync/schedule: the saved choice, else the deployment's SYNC_CRON and SYNC_TIMEZONE.
func (a API) SyncSchedule(ctx context.Context) (any, error) {
	raw, err := a.setting(ctx, "sync_schedule")
	if err != nil {
		return nil, err
	}
	var saved *Schedule
	if raw != nil {
		if s, ok := ParseSchedule(raw); ok {
			saved = &s
		}
	}
	// The fallback's keys come out in the order the Node object literal builds them.
	var fb pgjson.Row
	fb.Set("enabled", true)
	if c, ok := CronSchedule(a.Cfg.SyncCron); ok {
		fb.Set("weekday", c.Weekday)
		fb.Set("day", c.Day)
		fb.Set("every", c.Every)
		fb.Set("frequency", c.Frequency)
		fb.Set("time", c.Time)
	} else {
		fb.Set("frequency", nil)
		fb.Set("every", 1)
		fb.Set("weekday", 1)
		fb.Set("day", 1)
		fb.Set("time", "13:00")
	}
	fb.Set("timezone", a.Cfg.SyncTimezone)

	var s pgjson.Row
	var cron string
	if saved != nil {
		s = obj("enabled", saved.Enabled, "frequency", saved.Frequency, "every", saved.Every, "weekday", saved.Weekday,
			"day", saved.Day, "time", saved.Time, "timezone", saved.Timezone)
		cron = ScheduleCron(*saved)
	} else {
		s = fb
		cron = a.Cfg.SyncCron
		if f, _ := fb.Get("frequency").(string); f != "" {
			cron = ScheduleCron(Schedule{Frequency: f, Every: fb.Get("every").(int), Weekday: fb.Get("weekday").(int),
				Day: fb.Get("day").(int), Time: fb.Get("time").(string)})
		}
	}
	source := "default"
	if saved != nil {
		source = "settings"
	}
	s.Set("cron", cron)
	s.Set("source", source)
	s.Set("default", fb)
	return s, nil
}

// ValidTime is the HH:MM (24 hour) check.
func ValidTime(s string) bool { return timeRe.MatchString(s) }
