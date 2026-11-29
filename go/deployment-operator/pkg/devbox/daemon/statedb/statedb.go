// Package statedb is the daemon's SQLite database (~/.plural/state.db). It lives on the workspace volume, so it
// survives suspends, snapshots and daemon restarts. Components own their tables and migrate them under their own
// name with Migrate.
//
// The database has a single connection in WAL mode with exclusive locking: the daemon is its only process, and
// exclusive locking keeps the WAL index in heap memory instead of a shared-memory mapping of a -shm file, which
// the volumes homes live on (virtio-fs, gVisor's gofer) aren't trusted with.
package statedb

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"net/url"
	"os"
	"path/filepath"

	"zombiezen.com/go/sqlite"
	"zombiezen.com/go/sqlite/sqlitex"
)

// pragmas run one by one, outside a transaction: they can't change inside one.
var pragmas = []string{
	`PRAGMA locking_mode = EXCLUSIVE`,
	`PRAGMA journal_mode = WAL`,
	`PRAGMA synchronous = NORMAL`,
}

const createMigrations = `CREATE TABLE IF NOT EXISTS migrations (component TEXT PRIMARY KEY, version INTEGER NOT NULL)`

// DB is the daemon's state database. It is safe for concurrent use; callers take turns on its connection.
type DB struct {
	pool *sqlitex.Pool
}

// Open opens (creating) the database at path.
func Open(path string) (*DB, error) {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return nil, err
	}
	// Not OpenWAL: it switches to WAL on open, before the pragmas can make locking exclusive.
	return open((&url.URL{Scheme: "file", OmitHost: true, Path: path}).String(), sqlite.OpenReadWrite|sqlite.OpenCreate|sqlite.OpenURI)
}

// Memory opens a private in-memory database (tests).
func Memory() (*DB, error) {
	var b [8]byte
	_, _ = rand.Read(b[:])
	return open("file:statedb-"+hex.EncodeToString(b[:])+"?mode=memory", sqlite.OpenReadWrite|sqlite.OpenCreate|sqlite.OpenURI|sqlite.OpenMemory)
}

func open(uri string, flags sqlite.OpenFlags) (*DB, error) {
	pool, err := sqlitex.NewPool(uri, sqlitex.PoolOptions{
		Flags:    flags,
		PoolSize: 1,
		PrepareConn: func(conn *sqlite.Conn) error {
			for _, p := range pragmas {
				if err := sqlitex.ExecuteTransient(conn, p, nil); err != nil {
					return fmt.Errorf("%s: %w", p, err)
				}
			}
			return sqlitex.ExecuteTransient(conn, createMigrations, nil)
		},
	})
	if err != nil {
		return nil, fmt.Errorf("opening state database: %w", err)
	}
	return &DB{pool: pool}, nil
}

// Close closes the database.
func (db *DB) Close() error { return db.pool.Close() }

// Write runs fn in an immediate transaction, committed if fn returns nil. ctx bounds the wait for the connection
// and interrupts fn's statements when it ends.
func (db *DB) Write(ctx context.Context, fn func(*sqlite.Conn) error) (err error) {
	conn, err := db.pool.Take(ctx)
	if err != nil {
		return err
	}
	defer db.pool.Put(conn)
	end, err := sqlitex.ImmediateTransaction(conn)
	if err != nil {
		return err
	}
	defer end(&err)
	return fn(conn)
}

// Read runs fn in a read transaction.
func (db *DB) Read(ctx context.Context, fn func(*sqlite.Conn) error) (err error) {
	conn, err := db.pool.Take(ctx)
	if err != nil {
		return err
	}
	defer db.pool.Put(conn)
	defer sqlitex.Transaction(conn)(&err)
	return fn(conn)
}

// Migrate applies the steps of component past the last one it applied, each script with its version bump in one
// transaction. Steps are append-only: never edit or reorder one that has shipped.
func (db *DB) Migrate(ctx context.Context, component string, steps []string) error {
	var version int
	err := db.Read(ctx, func(conn *sqlite.Conn) error {
		return sqlitex.Execute(conn, `SELECT version FROM migrations WHERE component = ?`, &sqlitex.ExecOptions{
			Args:       []any{component},
			ResultFunc: func(stmt *sqlite.Stmt) error { version = stmt.ColumnInt(0); return nil },
		})
	})
	if err != nil {
		return err
	}
	for i := version; i < len(steps); i++ {
		err := db.Write(ctx, func(conn *sqlite.Conn) error {
			if err := sqlitex.ExecuteScript(conn, steps[i], nil); err != nil {
				return err
			}
			return sqlitex.Execute(conn, `INSERT INTO migrations (component, version) VALUES (?, ?)
				ON CONFLICT (component) DO UPDATE SET version = excluded.version`, &sqlitex.ExecOptions{Args: []any{component, i + 1}})
		})
		if err != nil {
			return fmt.Errorf("migrating %s to version %d: %w", component, i+1, err)
		}
	}
	return nil
}
