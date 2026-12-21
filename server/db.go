package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math/big"
	"path/filepath"
	"time"

	_ "modernc.org/sqlite"
)

const (
	pairCodeTTLMs = 10 * 60 * 1000 // 10 minutes, reusable for pairing multiple devices
)

var (
	ErrNotFound        = errors.New("not found")
	ErrInvalidPairCode = errors.New("invalid or expired pair code")
)

type DeviceRecord struct {
	TokenHash  string
	SpaceID    string
	DeviceID   string
	DeviceName string
}

type SyncChangeSet struct {
	Cursor          int64            `json:"cursor"`
	Boards          []map[string]any `json:"boards"`
	DeletedBoardIDs []string         `json:"deletedBoardIds"`
}

type Store struct {
	db *sql.DB
}

func OpenStore(dataDir string) (*Store, error) {
	dbPath := filepath.Join(dataDir, "board17_sync.db")
	dsn := fmt.Sprintf("file:%s?_pragma=journal_mode(WAL)&_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)", dbPath)
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, fmt.Errorf("open sqlite: %w", err)
	}
	// Single connection serializes SQLite writes cleanly without SQLITE_BUSY churn.
	db.SetMaxOpenConns(1)
	db.SetMaxIdleConns(1)

	if err := initSchema(db); err != nil {
		_ = db.Close()
		return nil, err
	}
	return &Store{db: db}, nil
}

func (s *Store) Close() error {
	return s.db.Close()
}

func initSchema(db *sql.DB) error {
	const schema = `
CREATE TABLE IF NOT EXISTS spaces (
	space_id TEXT PRIMARY KEY,
	created_at_ms INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS devices (
	token_hash TEXT PRIMARY KEY,
	space_id TEXT NOT NULL,
	device_id TEXT NOT NULL,
	device_name TEXT NOT NULL,
	created_at_ms INTEGER NOT NULL,
	last_seen_ms INTEGER NOT NULL,
	FOREIGN KEY(space_id) REFERENCES spaces(space_id) ON DELETE CASCADE
);
CREATE TABLE IF NOT EXISTS pair_codes (
	code TEXT PRIMARY KEY,
	space_id TEXT NOT NULL,
	expires_at_ms INTEGER NOT NULL,
	created_at_ms INTEGER NOT NULL,
	FOREIGN KEY(space_id) REFERENCES spaces(space_id) ON DELETE CASCADE
);
CREATE TABLE IF NOT EXISTS boards (
	space_id TEXT NOT NULL,
	board_id TEXT NOT NULL,
	rev INTEGER NOT NULL,
	updated_at_ms INTEGER NOT NULL,
	deleted_at_ms INTEGER NOT NULL DEFAULT 0,
	body_json TEXT NOT NULL,
	PRIMARY KEY(space_id, board_id),
	FOREIGN KEY(space_id) REFERENCES spaces(space_id) ON DELETE CASCADE
);
CREATE TABLE IF NOT EXISTS sync_log (
	cursor INTEGER PRIMARY KEY AUTOINCREMENT,
	space_id TEXT NOT NULL,
	board_id TEXT NOT NULL,
	action TEXT NOT NULL,
	rev INTEGER NOT NULL,
	device_id TEXT NOT NULL,
	ts_ms INTEGER NOT NULL,
	FOREIGN KEY(space_id) REFERENCES spaces(space_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_sync_log_space_cursor ON sync_log(space_id, cursor);
`
	if _, err := db.Exec(schema); err != nil {
		return fmt.Errorf("init schema: %w", err)
	}
	return nil
}

func nowMs() int64 {
	return time.Now().UnixMilli()
}

func hashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

func generateToken() (string, error) {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(b), nil
}

func generateUUID() (string, error) {
	b := make([]byte, 16)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	return fmt.Sprintf("%08x-%04x-%04x-%04x-%012x",
		b[0:4], b[4:6], b[6:8], b[8:10], b[10:16]), nil
}

func generatePairCode() (string, error) {
	n, err := rand.Int(rand.Reader, big.NewInt(1_000_000))
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("%06d", n.Int64()), nil
}

func insertPairCodeTx(ctx context.Context, tx *sql.Tx, spaceID string, now int64) (string, int64, error) {
	if _, err := tx.ExecContext(ctx, `DELETE FROM pair_codes WHERE expires_at_ms < ?`, now); err != nil {
		return "", 0, err
	}
	expires := now + pairCodeTTLMs
	for range 12 {
		code, err := generatePairCode()
		if err != nil {
			return "", 0, err
		}
		_, err = tx.ExecContext(
			ctx,
			`INSERT INTO pair_codes(code, space_id, expires_at_ms, created_at_ms) VALUES(?, ?, ?, ?)`,
			code, spaceID, expires, now,
		)
		if err == nil {
			return code, expires, nil
		}
	}
	return "", 0, errors.New("could not allocate unique pair code")
}

func (s *Store) CreateSpaceWithDevice(ctx context.Context, deviceID, deviceName string) (spaceID, token, code string, expiresAtMs int64, err error) {
	now := nowMs()
	spaceID, err = generateUUID()
	if err != nil {
		return
	}
	token, err = generateToken()
	if err != nil {
		return
	}
	if deviceID == "" {
		deviceID, err = generateUUID()
		if err != nil {
			return
		}
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return
	}
	defer func() {
		if err != nil {
			_ = tx.Rollback()
		}
	}()

	if _, err = tx.ExecContext(ctx, `INSERT INTO spaces(space_id, created_at_ms) VALUES(?, ?)`, spaceID, now); err != nil {
		return
	}
	if _, err = tx.ExecContext(
		ctx,
		`INSERT INTO devices(token_hash, space_id, device_id, device_name, created_at_ms, last_seen_ms) VALUES(?, ?, ?, ?, ?, ?)`,
		hashToken(token), spaceID, deviceID, deviceName, now, now,
	); err != nil {
		return
	}
	code, expiresAtMs, err = insertPairCodeTx(ctx, tx, spaceID, now)
	if err != nil {
		return
	}
	err = tx.Commit()
	return
}

func (s *Store) JoinSpaceWithCode(ctx context.Context, code, deviceID, deviceName string) (spaceID, token string, cursor int64, err error) {
	now := nowMs()
	token, err = generateToken()
	if err != nil {
		return
	}
	if deviceID == "" {
		deviceID, err = generateUUID()
		if err != nil {
			return
		}
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return
	}
	defer func() {
		if err != nil {
			_ = tx.Rollback()
		}
	}()

	_, _ = tx.ExecContext(ctx, `DELETE FROM pair_codes WHERE expires_at_ms < ?`, now)

	var expires int64
	scanErr := tx.QueryRowContext(ctx, `SELECT space_id, expires_at_ms FROM pair_codes WHERE code = ?`, code).Scan(&spaceID, &expires)
	if errors.Is(scanErr, sql.ErrNoRows) || expires < now {
		err = ErrInvalidPairCode
		return
	}
	if scanErr != nil {
		err = scanErr
		return
	}

	if _, err = tx.ExecContext(
		ctx,
		`INSERT INTO devices(token_hash, space_id, device_id, device_name, created_at_ms, last_seen_ms) VALUES(?, ?, ?, ?, ?, ?)`,
		hashToken(token), spaceID, deviceID, deviceName, now, now,
	); err != nil {
		return
	}
	// New device should start at cursor 0 so it pulls all existing boards.
	cursor = 0
	err = tx.Commit()
	return
}

func (s *Store) CreatePairCode(ctx context.Context, spaceID string) (string, int64, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return "", 0, err
	}
	defer func() {
		if err != nil {
			_ = tx.Rollback()
		}
	}()
	code, expires, err := insertPairCodeTx(ctx, tx, spaceID, nowMs())
	if err != nil {
		return "", 0, err
	}
	if err = tx.Commit(); err != nil {
		return "", 0, err
	}
	return code, expires, nil
}

func (s *Store) AuthDevice(ctx context.Context, rawToken string) (*DeviceRecord, error) {
	if rawToken == "" {
		return nil, ErrNotFound
	}
	th := hashToken(rawToken)
	var rec DeviceRecord
	err := s.db.QueryRowContext(
		ctx,
		`SELECT token_hash, space_id, device_id, device_name FROM devices WHERE token_hash = ?`,
		th,
	).Scan(&rec.TokenHash, &rec.SpaceID, &rec.DeviceID, &rec.DeviceName)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	_, _ = s.db.ExecContext(ctx, `UPDATE devices SET last_seen_ms = ? WHERE token_hash = ?`, nowMs(), th)
	return &rec, nil
}

func (s *Store) ListChanges(ctx context.Context, spaceID string, sinceCursor int64) (*SyncChangeSet, error) {
	out := &SyncChangeSet{
		Boards:          make([]map[string]any, 0),
		DeletedBoardIDs: make([]string, 0),
	}

	if err := s.db.QueryRowContext(
		ctx,
		`SELECT COALESCE(MAX(cursor), 0) FROM sync_log WHERE space_id = ?`,
		spaceID,
	).Scan(&out.Cursor); err != nil {
		return nil, err
	}

	var rows *sql.Rows
	var err error
	if sinceCursor <= 0 {
		rows, err = s.db.QueryContext(
			ctx,
			`SELECT board_id, deleted_at_ms, body_json FROM boards WHERE space_id = ? AND deleted_at_ms = 0 ORDER BY updated_at_ms DESC`,
			spaceID,
		)
	} else {
		rows, err = s.db.QueryContext(
			ctx,
			`SELECT DISTINCT b.board_id, b.deleted_at_ms, b.body_json
			 FROM sync_log l
			 JOIN boards b ON b.space_id = l.space_id AND b.board_id = l.board_id
			 WHERE l.space_id = ? AND l.cursor > ?`,
			spaceID, sinceCursor,
		)
	}
	if err != nil {
		return nil, err
	}
	defer func() { _ = rows.Close() }()

	for rows.Next() {
		var boardID, bodyJSON string
		var deletedAtMs int64
		if err := rows.Scan(&boardID, &deletedAtMs, &bodyJSON); err != nil {
			return nil, err
		}
		if deletedAtMs > 0 {
			out.DeletedBoardIDs = append(out.DeletedBoardIDs, boardID)
			continue
		}
		var doc map[string]any
		if err := json.Unmarshal([]byte(bodyJSON), &doc); err != nil {
			return nil, fmt.Errorf("decode board %s: %w", boardID, err)
		}
		out.Boards = append(out.Boards, doc)
	}
	return out, rows.Err()
}

func (s *Store) UpsertBoard(ctx context.Context, spaceID, boardID, deviceID string, incoming map[string]any) (rev int64, cursor int64, merged map[string]any, err error) {
	now := nowMs()
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return
	}
	defer func() {
		if err != nil {
			_ = tx.Rollback()
		}
	}()

	var existingRev, existingDeletedAt int64
	var existingBody string
	var existingDoc map[string]any
	scanErr := tx.QueryRowContext(
		ctx,
		`SELECT rev, deleted_at_ms, body_json FROM boards WHERE space_id = ? AND board_id = ?`,
		spaceID, boardID,
	).Scan(&existingRev, &existingDeletedAt, &existingBody)

	hasExisting := scanErr == nil
	if scanErr != nil && !errors.Is(scanErr, sql.ErrNoRows) {
		err = scanErr
		return
	}

	if hasExisting && existingDeletedAt == 0 && existingBody != "" {
		if decErr := json.Unmarshal([]byte(existingBody), &existingDoc); decErr != nil {
			err = decErr
			return
		}
	}

	incomingUpdated := asInt64(incoming["updatedAt"])
	if hasExisting && existingDeletedAt > 0 && incomingUpdated <= existingDeletedAt {
		// Stale push arriving after a newer deletion: keep board deleted.
		rev = existingRev
		_ = tx.QueryRowContext(ctx, `SELECT COALESCE(MAX(cursor), 0) FROM sync_log WHERE space_id = ?`, spaceID).Scan(&cursor)
		merged = cloneMap(incoming)
		merged["id"] = boardID
		merged["rev"] = rev
		err = tx.Commit()
		return
	}

	if existingDoc != nil {
		merged = MergeBoardDocs(existingDoc, incoming, now)
	} else {
		merged = cloneMap(incoming)
		if merged["deletedIds"] == nil {
			merged["deletedIds"] = map[string]any{}
		}
		pruneDeletedIDs(asMap(merged["deletedIds"]), now)
	}

	incomingRev := asInt64(incoming["rev"])
	rev = max(existingRev, incomingRev) + 1
	updatedAt := max(asInt64(merged["updatedAt"]), max(incomingUpdated, now))
	if existingDoc != nil {
		updatedAt = max(asInt64(existingDoc["updatedAt"]), max(incomingUpdated, now))
	}
	merged["id"] = boardID
	merged["rev"] = rev
	merged["updatedAt"] = updatedAt
	if asString(merged["deviceId"]) == "" && deviceID != "" {
		merged["deviceId"] = deviceID
	}

	raw, err := json.Marshal(merged)
	if err != nil {
		return
	}

	if _, err = tx.ExecContext(
		ctx,
		`INSERT INTO boards(space_id, board_id, rev, updated_at_ms, deleted_at_ms, body_json)
		 VALUES(?, ?, ?, ?, 0, ?)
		 ON CONFLICT(space_id, board_id) DO UPDATE SET
		   rev = excluded.rev,
		   updated_at_ms = excluded.updated_at_ms,
		   deleted_at_ms = 0,
		   body_json = excluded.body_json`,
		spaceID, boardID, rev, updatedAt, string(raw),
	); err != nil {
		return
	}

	res, err := tx.ExecContext(
		ctx,
		`INSERT INTO sync_log(space_id, board_id, action, rev, device_id, ts_ms) VALUES(?, ?, 'upsert', ?, ?, ?)`,
		spaceID, boardID, rev, deviceID, now,
	)
	if err != nil {
		return
	}
	cursor, err = res.LastInsertId()
	if err != nil {
		return
	}
	err = tx.Commit()
	return
}

func (s *Store) DeleteBoard(ctx context.Context, spaceID, boardID, deviceID string) (cursor int64, err error) {
	now := nowMs()
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return
	}
	defer func() {
		if err != nil {
			_ = tx.Rollback()
		}
	}()

	var existingRev int64
	scanErr := tx.QueryRowContext(
		ctx,
		`SELECT rev FROM boards WHERE space_id = ? AND board_id = ?`,
		spaceID, boardID,
	).Scan(&existingRev)
	if scanErr != nil && !errors.Is(scanErr, sql.ErrNoRows) {
		err = scanErr
		return
	}
	rev := existingRev + 1
	if _, err = tx.ExecContext(
		ctx,
		`INSERT INTO boards(space_id, board_id, rev, updated_at_ms, deleted_at_ms, body_json)
		 VALUES(?, ?, ?, ?, ?, '{}')
		 ON CONFLICT(space_id, board_id) DO UPDATE SET
		   rev = excluded.rev,
		   updated_at_ms = excluded.updated_at_ms,
		   deleted_at_ms = excluded.deleted_at_ms,
		   body_json = '{}'`,
		spaceID, boardID, rev, now, now,
	); err != nil {
		return
	}
	res, err := tx.ExecContext(
		ctx,
		`INSERT INTO sync_log(space_id, board_id, action, rev, device_id, ts_ms) VALUES(?, ?, 'delete', ?, ?, ?)`,
		spaceID, boardID, rev, deviceID, now,
	)
	if err != nil {
		return
	}
	cursor, err = res.LastInsertId()
	if err != nil {
		return
	}
	err = tx.Commit()
	return
}
