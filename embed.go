// Package moneyrill holds the files the server embeds: the numbered migrations and, with -tags embedui, the web UI.
package moneyrill

import "embed"

// Migrations is src/server/migrations (PostgreSQL) and src/server/migrations-sqlite: numbered, additive SQL files.
//
//go:embed src/server/migrations/*.sql src/server/migrations-sqlite/*.sql
var Migrations embed.FS
