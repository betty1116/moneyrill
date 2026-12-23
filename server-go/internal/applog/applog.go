// Package applog writes one JSON line per event, like server/lib/log.ts.
// Never pass tokens, balances or other financial data.
package applog

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"sync"
	"time"
)

var (
	mu  sync.Mutex
	out io.Writer = os.Stdout
	err io.Writer = os.Stderr
)

// Fields are extra key/values of one event.
type Fields map[string]any

func write(level, event string, fields Fields) {
	line := map[string]any{"time": time.Now().UTC().Format("2006-01-02T15:04:05.000Z"), "level": level, "event": event}
	for k, v := range fields {
		if k != "time" && k != "level" && k != "event" {
			line[k] = v
		}
	}
	b, _ := json.Marshal(line)
	mu.Lock()
	defer mu.Unlock()
	w := out
	if level == "error" {
		w = err
	}
	fmt.Fprintln(w, string(b))
}

func Info(event string, f Fields)  { write("info", event, f) }
func Warn(event string, f Fields)  { write("warn", event, f) }
func Error(event string, f Fields) { write("error", event, f) }
