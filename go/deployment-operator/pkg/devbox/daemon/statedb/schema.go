package statedb

// appID marks the file as the daemon's state database (PRAGMA application_id), so Open refuses any other SQLite
// file found at its path.
const appID int32 = 0x706c7264 // "plrd"

// migrations is the database's schema. Migration i takes PRAGMA user_version from i to i+1 in one transaction
// (sqlitemigration). Append only: never edit, reorder or remove one that has shipped. Keep them additive, too: a box
// rolled back to an older image opens a newer database with an older daemon, which ignores what it doesn't know.
var migrations = []string{
	// 1: package transcript
	`CREATE TABLE transcript_entities (
		session  TEXT    NOT NULL,
		type     INTEGER NOT NULL,
		id       TEXT    NOT NULL,
		position INTEGER NOT NULL,
		revision INTEGER NOT NULL,
		entity   BLOB    NOT NULL,
		PRIMARY KEY (session, type, id)
	) WITHOUT ROWID;
	CREATE INDEX transcript_entities_position ON transcript_entities (session, position);`,
}
