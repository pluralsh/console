package statedb

import (
	"context"
	"os"
	"path/filepath"
	"testing"

	"zombiezen.com/go/sqlite"
	"zombiezen.com/go/sqlite/sqlitex"
)

func pragmaInt(t *testing.T, db *DB, name string) int64 {
	t.Helper()
	var v int64
	if err := db.Read(context.Background(), func(conn *sqlite.Conn) error {
		return sqlitex.ExecuteTransient(conn, "PRAGMA "+name, &sqlitex.ExecOptions{ResultFunc: func(stmt *sqlite.Stmt) error {
			v = stmt.ColumnInt64(0)
			return nil
		}})
	}); err != nil {
		t.Fatal(err)
	}
	return v
}

// A database opened by an older daemon is migrated forward on the next Open, keeping its rows.
func TestOpenAppliesNewMigrations(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "state.db")
	db, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	if v := pragmaInt(t, db, "user_version"); v != int64(len(migrations)) {
		t.Fatalf("user_version = %d, want %d", v, len(migrations))
	}
	if id := pragmaInt(t, db, "application_id"); id != int64(appID) {
		t.Fatalf("application_id = %#x, want %#x", id, appID)
	}
	if err := db.Write(ctx, func(conn *sqlite.Conn) error {
		return sqlitex.Execute(conn, `INSERT INTO transcript_entities VALUES ('s', 1, 'a', 1, 1, x'00')`, nil)
	}); err != nil {
		t.Fatal(err)
	}
	_ = db.Close()

	shipped := migrations
	t.Cleanup(func() { migrations = shipped })
	migrations = append(shipped[:len(shipped):len(shipped)], `CREATE TABLE later (v INTEGER)`)
	if db, err = Open(path); err != nil {
		t.Fatal(err)
	}
	defer db.Close() //nolint:errcheck
	if v := pragmaInt(t, db, "user_version"); v != int64(len(migrations)) {
		t.Fatalf("user_version after the upgrade = %d, want %d", v, len(migrations))
	}
	n := -1
	if err := db.Read(ctx, func(conn *sqlite.Conn) error {
		return sqlitex.Execute(conn, `SELECT (SELECT COUNT(*) FROM transcript_entities) + (SELECT COUNT(*) FROM later)`,
			&sqlitex.ExecOptions{ResultFunc: func(stmt *sqlite.Stmt) error { n = stmt.ColumnInt(0); return nil }})
	}); err != nil {
		t.Fatal(err)
	}
	if n != 1 {
		t.Fatalf("rows after the upgrade = %d, want 1", n)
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

func TestOpenRefusesAnotherDatabase(t *testing.T) {
	path := filepath.Join(t.TempDir(), "state.db")
	conn, err := sqlite.OpenConn(path, sqlite.OpenReadWrite|sqlite.OpenCreate)
	if err != nil {
		t.Fatal(err)
	}
	if err := sqlitex.ExecuteTransient(conn, `CREATE TABLE other (v INTEGER)`, nil); err != nil {
		t.Fatal(err)
	}
	_ = conn.Close()
	if db, err := Open(path); err == nil {
		_ = db.Close()
		t.Fatal("Open() of another application's database succeeded")
	}
}

func TestWriteRollsBackOnError(t *testing.T) {
	ctx := context.Background()
	db, err := Memory()
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close() //nolint:errcheck
	_ = db.Write(ctx, func(conn *sqlite.Conn) error {
		if err := sqlitex.Execute(conn, `INSERT INTO transcript_entities VALUES ('s', 1, 'a', 1, 1, x'00')`, nil); err != nil {
			return err
		}
		return context.Canceled
	})
	n := -1
	if err := db.Read(ctx, func(conn *sqlite.Conn) error {
		return sqlitex.Execute(conn, `SELECT COUNT(*) FROM transcript_entities`, &sqlitex.ExecOptions{ResultFunc: func(stmt *sqlite.Stmt) error {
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
