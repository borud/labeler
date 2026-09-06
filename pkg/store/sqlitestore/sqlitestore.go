// Package sqlitestore implements store.Store on SQLite.
//
// The driver is modernc.org/sqlite, a pure Go translation with no cgo. That
// matters here: the deployment target is a Raspberry Pi, and cross-compiling a
// single static binary for it is only simple as long as nothing needs a C
// toolchain.
package sqlitestore

import (
	"embed"
	"fmt"

	"github.com/borud/dbx"
	"github.com/jmoiron/sqlx"

	_ "modernc.org/sqlite" // register the sqlite driver

	"github.com/borud/labeler/pkg/store"
)

//go:embed migrations/*.sql
var migrations embed.FS

// Store is the SQLite implementation of store.Store.
type Store struct {
	db       *sqlx.DB
	media    mediaStmts
	labels   labelStmts
	printers printerStmts
}

// verify at compile time that we satisfy the interface.
var _ store.Store = (*Store)(nil)

// Create opens the database at dsn, runs migrations, and prepares every
// statement.
//
// Preparing everything up front means a malformed statement panics at startup
// rather than failing the one request that happens to use it, which is the
// whole reason the dbx constructors behave that way.
func Create(dsn string) (*Store, error) {
	db, err := dbx.OpenSQLX(
		dbx.WithDSN(dsn),
		dbx.WithDriver("sqlite"),
		dbx.WithPragmas(
			"PRAGMA foreign_keys = ON",
			"PRAGMA journal_mode = WAL",
			"PRAGMA synchronous = NORMAL",
			"PRAGMA busy_timeout = 5000",
		),
		dbx.WithMigrations(migrations, "migrations"),
	)
	if err != nil {
		return nil, fmt.Errorf("open database %q: %w", dsn, err)
	}

	return &Store{
		db:       db,
		media:    newMediaStmts(db),
		labels:   newLabelStmts(db),
		printers: newPrinterStmts(db),
	}, nil
}

// Close releases the database connection.
func (s *Store) Close() error {
	return s.db.Close()
}
