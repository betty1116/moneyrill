// Package pgjson runs a query and returns rows that serialise to the same JSON the Node server produces from
// node-postgres: numeric and bigint as strings, int and float as numbers, timestamps as ISO strings with
// milliseconds in UTC, json/jsonb parsed, NULL as null. Columns keep their order; a repeated column name keeps its
// first position and its last value (as a JavaScript object does).
//
// Results are read in the text format (simple protocol), so numeric keeps exactly the digits Postgres prints.
package pgjson

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Row is one result row.
type Row struct {
	keys []string
	vals []any
}

func (r *Row) set(key string, v any) {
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

func writeValue(w io.Writer, v any) error {
	switch x := v.(type) {
	case nil:
		_, err := io.WriteString(w, "null")
		return err
	case json.RawMessage:
		_, err := w.Write(x)
		return err
	default:
		b, err := json.Marshal(x)
		if err != nil {
			return err
		}
		_, err = w.Write(b)
		return err
	}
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

// Query runs sql and converts every row.
func Query(ctx context.Context, pool *pgxpool.Pool, sql string, args ...any) (Rows, error) {
	rows, err := pool.Query(ctx, sql, append([]any{pgx.QueryExecModeSimpleProtocol}, args...)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	fds := rows.FieldDescriptions()
	out := Rows{}
	for rows.Next() {
		raw := rows.RawValues()
		var r Row
		for i, fd := range fds {
			v, err := convert(fd.DataTypeOID, raw[i])
			if err != nil {
				return nil, fmt.Errorf("column %s: %w", fd.Name, err)
			}
			r.set(fd.Name, v)
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

var tsLayouts = []string{
	"2006-01-02 15:04:05.999999999-07",
	"2006-01-02 15:04:05.999999999-07:00",
	"2006-01-02 15:04:05.999999999-07:00:00",
}

const isoMs = "2006-01-02T15:04:05.000Z"

func convert(oid uint32, b []byte) (any, error) {
	if b == nil {
		return nil, nil
	}
	s := string(b)
	switch oid {
	case pgtype.BoolOID:
		return s == "t", nil
	case pgtype.Int2OID, pgtype.Int4OID:
		return strconv.ParseInt(s, 10, 64)
	case pgtype.Int8OID, pgtype.NumericOID, pgtype.OIDOID:
		return s, nil // node-postgres keeps these as strings
	case pgtype.Float4OID, pgtype.Float8OID:
		return strconv.ParseFloat(s, 64)
	case pgtype.TextOID, pgtype.VarcharOID, pgtype.BPCharOID, pgtype.NameOID, pgtype.UUIDOID:
		return s, nil
	case pgtype.DateOID:
		// node-postgres makes a Date at local midnight; the server runs in UTC.
		t, err := time.Parse("2006-01-02", s)
		if err != nil {
			return nil, err
		}
		return t.UTC().Format(isoMs), nil
	case pgtype.TimestamptzOID:
		for _, l := range tsLayouts {
			if t, err := time.Parse(l, s); err == nil {
				return t.UTC().Format(isoMs), nil
			}
		}
		return nil, fmt.Errorf("unparsable timestamptz %q", s)
	case pgtype.TimestampOID:
		t, err := time.Parse("2006-01-02 15:04:05.999999999", s)
		if err != nil {
			return nil, err
		}
		return t.UTC().Format(isoMs), nil
	case pgtype.JSONOID, pgtype.JSONBOID:
		var buf bytes.Buffer
		if err := json.Compact(&buf, b); err != nil {
			return nil, err
		}
		return json.RawMessage(buf.Bytes()), nil
	}
	return nil, fmt.Errorf("unsupported column type oid %d (%s)", oid, strings.TrimSpace(s))
}
