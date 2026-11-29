package statedb

import (
	"context"
	"os"
	"path/filepath"
	"testing"

	"zombiezen.com/go/sqlite"
	"zombiezen.com/go/sqlite/sqlitex"
)

func TestMigrateAppliesOnlyNewSteps(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "state.db")
	db, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	steps := []string{`CREATE TABLE t (v INTEGER)`}
	if err := db.Migrate(ctx, "c", steps); err != nil {
		t.Fatal(err)
	}
	if err := db.Write(ctx, func(conn *sqlite.Conn) error {
		return sqlitex.Execute(conn, `INSERT INTO t (v) VALUES (1)`, nil)
	}); err != nil {
		t.Fatal(err)
	}
	_ = db.Close()

	if db, err = Open(path); err != nil {
		t.Fatal(err)
	}
	defer db.Close() //nolint:errcheck
	// Re-running the first step would fail: the table exists.
	if err := db.Migrate(ctx, "c", append(steps, `ALTER TABLE t ADD COLUMN w INTEGER DEFAULT 2`)); err != nil {
		t.Fatal(err)
	}
	var v, w int
	if err := db.Read(ctx, func(conn *sqlite.Conn) error {
		return sqlitex.Execute(conn, `SELECT v, w FROM t`, &sqlitex.ExecOptions{ResultFunc: func(stmt *sqlite.Stmt) error {
			v, w = stmt.ColumnInt(0), stmt.ColumnInt(1)
			return nil
		}})
	}); err != nil {
		t.Fatal(err)
	}
	if v != 1 || w != 2 {
		t.Fatalf("row = (%d, %d), want (1, 2)", v, w)
	}

	var mode string
	if err := db.Read(ctx, func(conn *sqlite.Conn) error {
		return sqlitex.Execute(conn, `PRAGMA journal_mode`, &sqlitex.ExecOptions{ResultFunc: func(stmt *sqlite.Stmt) error {
			mode = stmt.ColumnText(0)
			return nil
		}})
	}); err != nil {
		t.Fatal(err)
	}
	if mode != "wal" {
		t.Fatalf("journal mode = %q", mode)
	}
	if _, err := os.Stat(path + "-shm"); !os.IsNotExist(err) {
		t.Fatalf("WAL index mapped to a file under exclusive locking: %v", err)
	}
}

func TestWriteRollsBackOnError(t *testing.T) {
	ctx := context.Background()
	db, err := Memory()
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close() //nolint:errcheck
	if err := db.Migrate(ctx, "c", []string{`CREATE TABLE t (v INTEGER)`}); err != nil {
		t.Fatal(err)
	}
	_ = db.Write(ctx, func(conn *sqlite.Conn) error {
		if err := sqlitex.Execute(conn, `INSERT INTO t (v) VALUES (1)`, nil); err != nil {
			return err
		}
		return context.Canceled
	})
	n := -1
	if err := db.Read(ctx, func(conn *sqlite.Conn) error {
		return sqlitex.Execute(conn, `SELECT COUNT(*) FROM t`, &sqlitex.ExecOptions{ResultFunc: func(stmt *sqlite.Stmt) error {
			n = stmt.ColumnInt(0)
			return nil
		}})
	}); err != nil {
		t.Fatal(err)
	}
	if n != 0 {
		t.Fatalf("rows after a failed write = %d", n)
	}
}
