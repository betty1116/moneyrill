// Package pgjson is the ordered rows the API answers with. They marshal as JSON.stringify would: columns keep their
// order; a repeated column name keeps its first position and its last value. db.QueryJSON makes them from a query.
package pgjson

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"strconv"
	"strings"
)

// Row is one result row.
type Row struct {
	keys []string
	vals []any
}

// Set adds a column or replaces its value in place (a repeated name keeps its first position, as a JS object does).
func (r *Row) Set(key string, v any) {
	for i, k := range r.keys {
		if k == key {
			r.vals[i] = v
			return
		}
	}
	r.keys = append(r.keys, key)
	r.vals = append(r.vals, v)
}

// Get returns a column value (nil when absent or NULL).
func (r Row) Get(key string) any {
	for i, k := range r.keys {
		if k == key {
			return r.vals[i]
		}
	}
	return nil
}

func (r Row) writeTo(w io.Writer) error {
	if _, err := io.WriteString(w, "{"); err != nil {
		return err
	}
	for i, k := range r.keys {
		if i > 0 {
			io.WriteString(w, ",") //nolint:errcheck
		}
		kb, _ := json.Marshal(k)
		w.Write(kb)            //nolint:errcheck
		io.WriteString(w, ":") //nolint:errcheck
		if err := writeValue(w, r.vals[i]); err != nil {
			return err
		}
	}
	_, err := io.WriteString(w, "}")
	return err
}

// Marshal writes v as JSON the way JSON.stringify does: no HTML escaping, objects in insertion order. v may be nil,
// bool, ints, float64, string, json.RawMessage, Row, Rows or []any.
func Marshal(v any) ([]byte, error) {
	var b bytes.Buffer
	err := writeValue(&b, v)
	return b.Bytes(), err
}

func (r Row) MarshalJSON() ([]byte, error) { return Marshal(r) }

func writeString(w io.Writer, s string) error {
	var b bytes.Buffer
	enc := json.NewEncoder(&b)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(s); err != nil {
		return err
	}
	// Encode adds a newline; JSON.stringify writes U+2028/2029 as they are, Go escapes them.
	out := strings.TrimSuffix(b.String(), "\n")
	out = strings.ReplaceAll(out, `\u2028`, "\u2028")
	out = strings.ReplaceAll(out, `\u2029`, "\u2029")
	_, err := io.WriteString(w, out)
	return err
}

func writeValue(w io.Writer, v any) error {
	switch x := v.(type) {
	case nil:
		_, err := io.WriteString(w, "null")
		return err
	case json.RawMessage:
		_, err := w.Write(x)
		return err
	case string:
		return writeString(w, x)
	case bool:
		_, err := io.WriteString(w, strconv.FormatBool(x))
		return err
	case int:
		_, err := io.WriteString(w, strconv.Itoa(x))
		return err
	case int64:
		_, err := io.WriteString(w, strconv.FormatInt(x, 10))
		return err
	case float64:
		if x == 0 { // JSON.stringify(-0) is "0"
			x = 0
		}
		b, err := json.Marshal(x)
		if err != nil {
			return err
		}
		_, err = w.Write(b)
		return err
	case Row:
		return x.writeTo(w)
	case Rows:
		return x.WriteJSON(w)
	case []any:
		io.WriteString(w, "[") //nolint:errcheck
		for i, e := range x {
			if i > 0 {
				io.WriteString(w, ",") //nolint:errcheck
			}
			if err := writeValue(w, e); err != nil {
				return err
			}
		}
		_, err := io.WriteString(w, "]")
		return err
	}
	return fmt.Errorf("pgjson: cannot write %T", v)
}

// Rows is a result set; it marshals as a JSON array of objects.
type Rows []Row

func (rs Rows) WriteJSON(w io.Writer) error {
	io.WriteString(w, "[") //nolint:errcheck
	for i, r := range rs {
		if i > 0 {
			io.WriteString(w, ",") //nolint:errcheck
		}
		if err := r.writeTo(w); err != nil {
			return err
		}
	}
	_, err := io.WriteString(w, "]")
	return err
}

func (rs Rows) MarshalJSON() ([]byte, error) {
	var b bytes.Buffer
	err := rs.WriteJSON(&b)
	return b.Bytes(), err
}

// AsNumber turns bigint columns (strings, as node-postgres gives them) into JSON numbers, like Number(row.id) does.
func (rs Rows) AsNumber(keys ...string) error {
	for i := range rs {
		for _, k := range keys {
			if s, ok := rs[i].Get(k).(string); ok {
				n, err := strconv.ParseInt(s, 10, 64)
				if err != nil {
					return err
				}
				rs[i].Set(k, n)
			}
		}
	}
	return nil
}

// Keys lists the columns in order.
func (r Row) Keys() []string { return r.keys }

// Delete removes a column.
func (r *Row) Delete(key string) {
	for i, k := range r.keys {
		if k == key {
			r.keys = append(r.keys[:i:i], r.keys[i+1:]...)
			r.vals = append(r.vals[:i:i], r.vals[i+1:]...)
			return
		}
	}
}
