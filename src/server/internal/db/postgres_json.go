package db

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgtype"

	"github.com/betty1116/moneyrill/src/server/internal/pgjson"
)

// Results are read in the text format, so numeric keeps exactly the digits the database prints.
func (c pgStatements) queryJSON(ctx context.Context, sql string, args []any) (pgjson.Rows, error) {
	rows, err := c.d.Query(ctx, sql, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	fds := rows.FieldDescriptions()
	out := pgjson.Rows{}
	for rows.Next() {
		raw := rows.RawValues()
		var r pgjson.Row
		for i, fd := range fds {
			v, err := convert(fd.DataTypeOID, raw[i])
			if err != nil {
				return nil, fmt.Errorf("column %s: %w", fd.Name, err)
			}
			name, _, _ := strings.Cut(fd.Name, ":") // the type is for SQLite
			r.Set(name, v)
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
