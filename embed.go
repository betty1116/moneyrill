// Package moneyrill holds the files the server embeds: the numbered migrations and, with -tags embedui, the web UI.
package moneyrill

import "embed"

// Migrations is server-go/migrations (PostgreSQL) and server-go/migrations-sqlite: numbered, additive SQL files.
//
//go:embed server-go/migrations/*.sql server-go/migrations-sqlite/*.sql
var Migrations embed.FS
