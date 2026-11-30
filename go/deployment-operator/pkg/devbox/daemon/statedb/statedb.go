// Package statedb is the daemon's SQLite database (~/.plural/state.db). It lives on the workspace volume, so it
// survives suspends, snapshots and daemon restarts. Its schema is the migrations in schema.go, which Open applies
// with sqlitemigration.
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
	"zombiezen.com/go/sqlite/sqlitemigration"
	"zombiezen.com/go/sqlite/sqlitex"
)

// pragmas run one by one, outside a transaction: they can't change inside one.
var pragmas = []string{
	`PRAGMA locking_mode = EXCLUSIVE`,
	`PRAGMA journal_mode = WAL`,
	`PRAGMA synchronous = NORMAL`,
}

// DB is the daemon's state database. It is safe for concurrent use; callers take turns on its connection.
type DB struct {
	pool *sqlitemigration.Pool
}

// Open opens (creating) the database at path and migrates it to the current schema.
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
	pool := sqlitemigration.NewPool(uri, sqlitemigration.Schema{AppID: appID, Migrations: migrations}, sqlitemigration.Options{
		Flags:    flags,
		PoolSize: 1,
		PrepareConn: func(conn *sqlite.Conn) error {
			for _, p := range pragmas {
				if err := sqlitex.ExecuteTransient(conn, p, nil); err != nil {
					return fmt.Errorf("%s: %w", p, err)
				}
			}
			return nil
		},
	})
	// The first connection waits for the migrations, so a database that can't be opened or migrated fails here.
	conn, err := pool.Take(context.Background())
	if err != nil {
		_ = pool.Close()
		return nil, fmt.Errorf("opening state database: %w", err)
	}
	pool.Put(conn)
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
