// Package moneyrill holds the files the Go server embeds from the rest of the repository, so the Go binary and the
// Node server read the very same numbered migrations.
package moneyrill

import "embed"

// Migrations is server/db/migrations: numbered, additive SQL files.
//
//go:embed server/db/migrations/*.sql
var Migrations embed.FS
