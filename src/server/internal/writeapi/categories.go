package writeapi

import (
	"context"
	"errors"
	"strconv"
	"strings"

	"github.com/betty1116/moneyrill/src/server/internal/apierr"
	"github.com/betty1116/moneyrill/src/server/internal/db"
)

func notFound(what string) error { return apierr.New(404, what+" not found") }

// duplicate turns a unique violation into a message for the user; anything else is returned as it is.
func duplicate(what string, err error) error {
	if db.IsUnique(err) {
		return bad("A " + what + " with that name already exists")
	}
	return err
}

// oneName refuses the name just written to a row when another row has it but for case. The unique index sees that
// only for A to Z in SQLite; this sees it in any alphabet. A group's name is unique in its type.
func oneName(ctx context.Context, tx *db.Tx, table string, id int64) error {
	what, same := "category", ""
	if table == "category_groups" {
		what, same = "group", " AND o.type=n.type"
	}
	var n int
	err := tx.QueryRow(ctx, `SELECT count(*) FROM `+table+` n JOIN `+table+` o ON o.id<>n.id AND `+db.Fold(tx, "o.name")+`=`+db.Fold(tx, "n.name")+same+` WHERE n.id=$1`, id).Scan(&n)
	if err == nil && n > 0 {
		return bad("A " + what + " with that name already exists")
	}
	return err
}

// IDParam is idOf(): a positive integer in the path.
func IDParam(s string) (int64, error) {
	f, err := strconv.ParseFloat(strings.TrimSpace(s), 64)
	if s == "" {
		f, err = 0, nil
	}
	if err != nil || f != float64(int64(f)) || f < 1 {
		return 0, bad("Invalid id")
	}
	return int64(f), nil
}

func (a API) groupName(ctx context.Context, id int64) (string, error) {
	var name string
	err := a.DB.QueryRow(ctx, `SELECT name FROM category_groups WHERE id=$1`, id).Scan(&name)
	if errors.Is(err, db.ErrNoRows) {
		return "", bad("Unknown group")
	}
	return name, err
}

func emojiOK(v any) (string, bool) {
	s, ok := v.(string)
	return s, ok && utf16Len(s) <= 16
}

// CreateCategory is POST /api/categories.
func (a API) CreateCategory(ctx context.Context, body any) (any, error) {
	const msg = "Enter a category name of up to 60 characters"
	o, ok := asObj(body)
	if !ok || !onlyKeys(o, "name", "group_id", "emoji") {
		return nil, bad(msg)
	}
	name, ok1 := trimmed(o["name"], 60)
	gid, ok2 := posInt(o["group_id"])
	emoji := ""
	if v, ok := o["emoji"]; ok {
		var ok3 bool
		if emoji, ok3 = emojiOK(v); !ok3 {
			return nil, bad(msg)
		}
	}
	if !ok1 || !ok2 {
		return nil, bad(msg)
	}
	group, err := a.groupName(ctx, gid)
	if err != nil {
		return nil, err
	}
	var id int64
	err = a.Tx(ctx, func(tx *db.Tx) error {
		err := tx.QueryRow(ctx, `INSERT INTO categories(name,group_name,group_id,emoji,sort_order)
         VALUES($1,$2,$3,$4,(SELECT coalesce(max(sort_order),0)+1 FROM categories WHERE group_id=$3)) RETURNING id`,
			name, group, gid, emoji).Scan(&id)
		if err != nil {
			return err
		}
		return oneName(ctx, tx, "categories", id)
	})
	if err != nil {
		return nil, duplicate("category", err)
	}
	return obj2("id", id), nil
}

// UpdateCategory is PATCH /api/categories/:id.
func (a API) UpdateCategory(ctx context.Context, id int64, body any) (any, error) {
	const msg = "Enter a category name of up to 60 characters"
	o, ok := asObj(body)
	if !ok || !onlyKeys(o, "name", "group_id", "emoji") || len(o) == 0 {
		return nil, bad(msg)
	}
	var sets []string
	params := []any{id}
	set := func(col string, v any) {
		params = append(params, v)
		sets = append(sets, col+"=$"+strconv.Itoa(len(params)))
	}
	if v, ok := o["name"]; ok {
		s, ok := trimmed(v, 60)
		if !ok {
			return nil, bad(msg)
		}
		set("name", s)
	}
	if v, ok := o["emoji"]; ok {
		s, ok := emojiOK(v)
		if !ok {
			return nil, bad(msg)
		}
		set("emoji", s)
	}
	if v, ok := o["group_id"]; ok {
		gid, ok := posInt(v)
		if !ok {
			return nil, bad(msg)
		}
		group, err := a.groupName(ctx, gid)
		if err != nil {
			return nil, err
		}
		set("group_id", gid)
		set("group_name", group)
	}
	err := a.Tx(ctx, func(tx *db.Tx) error {
		n, err := tx.Exec(ctx, `UPDATE categories SET `+strings.Join(sets, ",")+` WHERE id=$1`, params...)
		if err != nil {
			return err
		}
		if n == 0 {
			return notFound("Category")
		}
		return oneName(ctx, tx, "categories", id)
	})
	if err != nil {
		return nil, duplicate("category", err)
	}
	return obj2("ok", true), nil
}

// DeleteCategory is DELETE /api/categories/:id.
func (a API) DeleteCategory(ctx context.Context, id int64) (any, error) {
	var key *string
	err := a.DB.QueryRow(ctx, `SELECT key FROM categories WHERE id=$1`, id).Scan(&key)
	if errors.Is(err, db.ErrNoRows) {
		return nil, notFound("Category")
	}
	if err != nil {
		return nil, err
	}
	if key != nil && *key == "uncategorized" {
		return nil, bad("Uncategorized is the fallback and cannot be deleted")
	}
	var used int
	if err := a.DB.QueryRow(ctx, `SELECT count(*) FROM rules WHERE category_id=$1`, id).Scan(&used); err != nil {
		return nil, err
	}
	if used > 0 {
		who, it := "A rule uses", "it"
		if used != 1 {
			who, it = strconv.Itoa(used)+" rules use", "them"
		}
		return nil, bad(who + " this category: change or delete " + it + " first")
	}
	if _, err := a.DB.Exec(ctx, `DELETE FROM categories WHERE id=$1`, id); err != nil {
		return nil, err
	}
	return obj2("ok", true), nil
}

// CreateGroup is POST /api/category-groups.
func (a API) CreateGroup(ctx context.Context, body any) (any, error) {
	const msg = "Enter a group name of up to 40 characters"
	o, ok := asObj(body)
	if !ok || !onlyKeys(o, "name", "type") {
		return nil, bad(msg)
	}
	name, ok1 := trimmed(o["name"], 40)
	typ, ok2 := oneOf(o["type"], "income", "expense", "transfer")
	if !ok1 || !ok2 {
		return nil, bad(msg)
	}
	var id int64
	err := a.Tx(ctx, func(tx *db.Tx) error {
		err := tx.QueryRow(ctx, `INSERT INTO category_groups(type,name,sort_order)
         VALUES($1,$2,(SELECT coalesce(max(sort_order),0)+10 FROM category_groups WHERE type=$1)) RETURNING id`, typ, name).Scan(&id)
		if err != nil {
			return err
		}
		return oneName(ctx, tx, "category_groups", id)
	})
	if err != nil {
		return nil, duplicate("group", err)
	}
	return obj2("id", id), nil
}

// UpdateGroup is PATCH /api/category-groups/:id.
func (a API) UpdateGroup(ctx context.Context, id int64, body any) (any, error) {
	const msg = "Enter a group name of up to 40 characters"
	o, ok := asObj(body)
	if !ok || !onlyKeys(o, "name") {
		return nil, bad(msg)
	}
	name, ok := trimmed(o["name"], 40)
	if !ok {
		return nil, bad(msg)
	}
	err := a.Tx(ctx, func(tx *db.Tx) error {
		n, err := tx.Exec(ctx, `UPDATE category_groups SET name=$2 WHERE id=$1`, id, name)
		if err != nil {
			return err
		}
		if n == 0 {
			return notFound("Group")
		}
		if err := oneName(ctx, tx, "category_groups", id); err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `UPDATE categories SET group_name=$2 WHERE group_id=$1`, id, name)
		return err
	})
	if err != nil {
		return nil, duplicate("group", err)
	}
	return obj2("ok", true), nil
}

// DeleteGroup is DELETE /api/category-groups/:id: only an empty group.
func (a API) DeleteGroup(ctx context.Context, id int64) (any, error) {
	var n int
	if err := a.DB.QueryRow(ctx, `SELECT count(*) FROM category_groups WHERE id=$1`, id).Scan(&n); err != nil {
		return nil, err
	}
	if n == 0 {
		return nil, notFound("Group")
	}
	if err := a.DB.QueryRow(ctx, `SELECT count(*) FROM (SELECT 1 FROM categories WHERE group_id=$1 LIMIT 1) x`, id).Scan(&n); err != nil {
		return nil, err
	}
	if n > 0 {
		return nil, bad("Move or delete the categories in this group first")
	}
	if _, err := a.DB.Exec(ctx, `DELETE FROM category_groups WHERE id=$1`, id); err != nil {
		return nil, err
	}
	return obj2("ok", true), nil
}
