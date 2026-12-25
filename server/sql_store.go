package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
)

type sqlStore struct {
	db     *sql.DB
	driver string
}

func openSQLStore(ctx context.Context, driver, dsn string) (*sqlStore, error) {
	if driver == "sqlite" {
		if dsn == "" {
			dsn = "postbaby.db"
		}
		dsn += "?_pragma=busy_timeout(5000)&_pragma=journal_mode(WAL)"
	}
	db, err := sql.Open(driver, dsn)
	if err != nil {
		return nil, fmt.Errorf("open %s: %w", driver, err)
	}
	if driver == "sqlite" {
		db.SetMaxOpenConns(1)
	}
	if err := db.PingContext(ctx); err != nil {
		return nil, fmt.Errorf("ping %s: %w", driver, err)
	}
	s := &sqlStore{db: db, driver: driver}
	if err := s.migrate(ctx); err != nil {
		return nil, err
	}
	return s, nil
}

func (s *sqlStore) ph(i int) string {
	if s.driver == "mysql" {
		return "?"
	}
	return fmt.Sprintf("$%d", i)
}

func (s *sqlStore) blobType() string {
	if s.driver == "mysql" {
		return "LONGBLOB"
	}
	return "BLOB"
}

func (s *sqlStore) textType() string {
	return "TEXT"
}

func (s *sqlStore) migrate(ctx context.Context) error {
	stmts := []string{
		`CREATE TABLE IF NOT EXISTS users (
			id VARCHAR(64) PRIMARY KEY,
			username VARCHAR(190) NOT NULL UNIQUE,
			password_hash VARCHAR(255) NOT NULL,
			is_admin BIGINT NOT NULL DEFAULT 0,
			create_at BIGINT NOT NULL
		)`,
		`CREATE TABLE IF NOT EXISTS sessions (
			token VARCHAR(64) PRIMARY KEY,
			user_id VARCHAR(64) NOT NULL,
			expire_at BIGINT NOT NULL
		)`,
		fmt.Sprintf(`CREATE TABLE IF NOT EXISTS sync_files (
			id VARCHAR(160) PRIMARY KEY,
			user_id VARCHAR(64) NOT NULL,
			path VARCHAR(500) NOT NULL,
			content %s NOT NULL,
			etag VARCHAR(80) NOT NULL,
			update_at BIGINT NOT NULL
		)`, s.blobType()),
		fmt.Sprintf(`CREATE TABLE IF NOT EXISTS docs (
			id VARCHAR(64) PRIMARY KEY,
			user_id VARCHAR(64) NOT NULL,
			name %s NOT NULL,
			password VARCHAR(255) NOT NULL,
			collection %s NOT NULL,
			update_at BIGINT NOT NULL,
			refresh_hours BIGINT NOT NULL DEFAULT 3
		)`, s.textType(), s.blobType()),
	}
	for _, stmt := range stmts {
		if _, err := s.db.ExecContext(ctx, stmt); err != nil {
			return fmt.Errorf("migrate: %w", err)
		}
	}
	hasRefresh := false
	if s.driver == "mysql" {
		var n int
		if err := s.db.QueryRowContext(ctx,
			"SELECT COUNT(*) FROM information_schema.columns WHERE table_schema=DATABASE() AND table_name='docs' AND column_name='refresh_hours'").Scan(&n); err != nil {
			return fmt.Errorf("migrate: %w", err)
		}
		hasRefresh = n > 0
	} else {
		rows, err := s.db.QueryContext(ctx, "PRAGMA table_info(docs)")
		if err != nil {
			return fmt.Errorf("migrate: %w", err)
		}
		for rows.Next() {
			var cid int
			var name, typ string
			var notnull, pk int
			var dflt sql.NullString
			if err := rows.Scan(&cid, &name, &typ, &notnull, &dflt, &pk); err != nil {
				rows.Close()
				return fmt.Errorf("migrate: %w", err)
			}
			if name == "refresh_hours" {
				hasRefresh = true
			}
		}
		rows.Close()
		if err := rows.Err(); err != nil {
			return fmt.Errorf("migrate: %w", err)
		}
	}
	if !hasRefresh {
		if _, err := s.db.ExecContext(ctx,
			"ALTER TABLE docs ADD COLUMN refresh_hours BIGINT NOT NULL DEFAULT 3"); err != nil {
			return fmt.Errorf("migrate: %w", err)
		}
	}
	return nil
}

func (s *sqlStore) close() error { return s.db.Close() }

func (s *sqlStore) ensureAdmin(ctx context.Context, username, passwordHash string) error {
	u, err := s.userByName(ctx, username)
	if err == nil && u != nil {
		if !u.IsAdmin {
			_, err = s.db.ExecContext(ctx,
				"UPDATE users SET is_admin=1 WHERE id="+s.ph(1), u.ID)
			return err
		}
		return nil
	}
	if !errors.Is(err, errNotFound) {
		return err
	}
	return s.createUser(ctx, user{
		ID: newID(), Username: username, PasswordHash: passwordHash,
		IsAdmin: true, CreateAt: nowMs(),
	})
}

func (s *sqlStore) createUser(ctx context.Context, u user) error {
	_, err := s.db.ExecContext(ctx,
		fmt.Sprintf("INSERT INTO users (id,username,password_hash,is_admin,create_at) VALUES (%s,%s,%s,%s,%s)",
			s.ph(1), s.ph(2), s.ph(3), s.ph(4), s.ph(5)),
		u.ID, u.Username, u.PasswordHash, boolInt(u.IsAdmin), u.CreateAt)
	return err
}

func boolInt(b bool) int {
	if b {
		return 1
	}
	return 0
}

func (s *sqlStore) scanUser(row *sql.Row) (*user, error) {
	var u user
	var isAdmin int
	err := row.Scan(&u.ID, &u.Username, &u.PasswordHash, &isAdmin, &u.CreateAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	u.IsAdmin = isAdmin != 0
	return &u, nil
}

func (s *sqlStore) userByName(ctx context.Context, username string) (*user, error) {
	return s.scanUser(s.db.QueryRowContext(ctx,
		"SELECT id,username,password_hash,is_admin,create_at FROM users WHERE username="+s.ph(1), username))
}

func (s *sqlStore) userByID(ctx context.Context, id string) (*user, error) {
	return s.scanUser(s.db.QueryRowContext(ctx,
		"SELECT id,username,password_hash,is_admin,create_at FROM users WHERE id="+s.ph(1), id))
}

func (s *sqlStore) listUsers(ctx context.Context, offset, limit int64) ([]user, error) {
	rows, err := s.db.QueryContext(ctx,
		fmt.Sprintf("SELECT id,username,password_hash,is_admin,create_at FROM users ORDER BY create_at LIMIT %s OFFSET %s", s.ph(1), s.ph(2)),
		limit, offset)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []user
	for rows.Next() {
		var u user
		var isAdmin int
		if err := rows.Scan(&u.ID, &u.Username, &u.PasswordHash, &isAdmin, &u.CreateAt); err != nil {
			return nil, err
		}
		u.IsAdmin = isAdmin != 0
		out = append(out, u)
	}
	return out, rows.Err()
}

func (s *sqlStore) deleteUser(ctx context.Context, id string) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for _, stmt := range []string{
		"DELETE FROM sessions WHERE user_id=" + s.ph(1),
		"DELETE FROM sync_files WHERE user_id=" + s.ph(1),
		"DELETE FROM docs WHERE user_id=" + s.ph(1),
		"DELETE FROM users WHERE id=" + s.ph(1),
	} {
		if _, err := tx.ExecContext(ctx, stmt, id); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func (s *sqlStore) setPassword(ctx context.Context, id, passwordHash string) error {
	_, err := s.db.ExecContext(ctx,
		"UPDATE users SET password_hash="+s.ph(1)+" WHERE id="+s.ph(2), passwordHash, id)
	return err
}

func (s *sqlStore) createSession(ctx context.Context, sess session) error {
	_, err := s.db.ExecContext(ctx,
		fmt.Sprintf("INSERT INTO sessions (token,user_id,expire_at) VALUES (%s,%s,%s)", s.ph(1), s.ph(2), s.ph(3)),
		sess.Token, sess.UserID, sess.ExpireAt)
	return err
}

func (s *sqlStore) sessionByToken(ctx context.Context, token string) (*session, error) {
	var sess session
	err := s.db.QueryRowContext(ctx,
		"SELECT token,user_id,expire_at FROM sessions WHERE token="+s.ph(1), token).
		Scan(&sess.Token, &sess.UserID, &sess.ExpireAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	return &sess, nil
}

func (s *sqlStore) deleteSession(ctx context.Context, token string) error {
	_, err := s.db.ExecContext(ctx, "DELETE FROM sessions WHERE token="+s.ph(1), token)
	return err
}

func (s *sqlStore) purgeExpiredSessions(ctx context.Context) (int64, error) {
	res, err := s.db.ExecContext(ctx, "DELETE FROM sessions WHERE expire_at < "+s.ph(1), nowMs())
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

func fileKey(userID, path string) string { return userID + "/" + path }

func (s *sqlStore) getFile(ctx context.Context, userID, path string) (*syncFile, error) {
	var f syncFile
	err := s.db.QueryRowContext(ctx,
		"SELECT id,user_id,path,content,etag,update_at FROM sync_files WHERE id="+s.ph(1),
		fileKey(userID, path)).Scan(&f.Key, &f.UserID, &f.Path, &f.Content, &f.Etag, &f.UpdateAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	return &f, nil
}

func (s *sqlStore) putFile(ctx context.Context, f syncFile) error {
	f.Key = fileKey(f.UserID, f.Path)
	stmt := fmt.Sprintf(`INSERT INTO sync_files (id,user_id,path,content,etag,update_at) VALUES (%s,%s,%s,%s,%s,%s)
		ON CONFLICT(id) DO UPDATE SET content=excluded.content, etag=excluded.etag, update_at=excluded.update_at`,
		s.ph(1), s.ph(2), s.ph(3), s.ph(4), s.ph(5), s.ph(6))
	if s.driver == "mysql" {
		stmt = fmt.Sprintf(`INSERT INTO sync_files (id,user_id,path,content,etag,update_at) VALUES (%s,%s,%s,%s,%s,%s)
			ON DUPLICATE KEY UPDATE content=VALUES(content), etag=VALUES(etag), update_at=VALUES(update_at)`,
			s.ph(1), s.ph(2), s.ph(3), s.ph(4), s.ph(5), s.ph(6))
	}
	_, err := s.db.ExecContext(ctx, stmt, f.Key, f.UserID, f.Path, f.Content, f.Etag, f.UpdateAt)
	return err
}

func (s *sqlStore) deleteFile(ctx context.Context, userID, path string) error {
	_, err := s.db.ExecContext(ctx,
		"DELETE FROM sync_files WHERE id="+s.ph(1), fileKey(userID, path))
	return err
}

func (s *sqlStore) listFiles(ctx context.Context, userID string) ([]syncFile, error) {
	rows, err := s.db.QueryContext(ctx,
		"SELECT id,user_id,path,content,etag,update_at FROM sync_files WHERE user_id="+s.ph(1), userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []syncFile
	for rows.Next() {
		var f syncFile
		if err := rows.Scan(&f.Key, &f.UserID, &f.Path, &f.Content, &f.Etag, &f.UpdateAt); err != nil {
			return nil, err
		}
		out = append(out, f)
	}
	return out, rows.Err()
}

func (s *sqlStore) listFilePaths(ctx context.Context, userID, prefix string) ([]string, error) {
	rows, err := s.db.QueryContext(ctx,
		"SELECT path FROM sync_files WHERE user_id="+s.ph(1)+" ORDER BY path", userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []string{}
	for rows.Next() {
		var path string
		if err := rows.Scan(&path); err != nil {
			return nil, err
		}
		if strings.HasPrefix(path, prefix) {
			out = append(out, path)
		}
	}
	return out, rows.Err()
}

func (s *sqlStore) upsertDoc(ctx context.Context, d publishDoc) error {
	stmt := fmt.Sprintf(`INSERT INTO docs (id,user_id,name,password,collection,update_at,refresh_hours) VALUES (%s,%s,%s,%s,%s,%s,%s)
		ON CONFLICT(id) DO UPDATE SET name=excluded.name, password=excluded.password, collection=excluded.collection, update_at=excluded.update_at, refresh_hours=excluded.refresh_hours
		WHERE docs.user_id=excluded.user_id`,
		s.ph(1), s.ph(2), s.ph(3), s.ph(4), s.ph(5), s.ph(6), s.ph(7))
	if s.driver == "mysql" {
		stmt = fmt.Sprintf(`INSERT INTO docs (id,user_id,name,password,collection,update_at,refresh_hours) VALUES (%s,%s,%s,%s,%s,%s,%s)
			ON DUPLICATE KEY UPDATE
			name=IF(user_id=VALUES(user_id), VALUES(name), name),
			password=IF(user_id=VALUES(user_id), VALUES(password), password),
			collection=IF(user_id=VALUES(user_id), VALUES(collection), collection),
			update_at=IF(user_id=VALUES(user_id), VALUES(update_at), update_at),
			refresh_hours=IF(user_id=VALUES(user_id), VALUES(refresh_hours), refresh_hours)`,
			s.ph(1), s.ph(2), s.ph(3), s.ph(4), s.ph(5), s.ph(6), s.ph(7))
	}
	_, err := s.db.ExecContext(ctx, stmt, d.ID, d.UserID, d.Name, d.Password, d.Collection, d.UpdateAt, d.RefreshHours)
	return err
}

func (s *sqlStore) getDoc(ctx context.Context, id string) (*publishDoc, error) {
	var d publishDoc
	err := s.db.QueryRowContext(ctx,
		"SELECT id,user_id,name,password,collection,update_at,refresh_hours FROM docs WHERE id="+s.ph(1), id).
		Scan(&d.ID, &d.UserID, &d.Name, &d.Password, &d.Collection, &d.UpdateAt, &d.RefreshHours)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	return &d, nil
}

func (s *sqlStore) deleteDoc(ctx context.Context, userID, id string) error {
	_, err := s.db.ExecContext(ctx,
		fmt.Sprintf("DELETE FROM docs WHERE id=%s AND user_id=%s", s.ph(1), s.ph(2)), id, userID)
	return err
}

func (s *sqlStore) listDocs(ctx context.Context, userID string) ([]publishDoc, error) {
	rows, err := s.db.QueryContext(ctx,
		"SELECT id,user_id,name,password,collection,update_at,refresh_hours FROM docs WHERE user_id="+s.ph(1)+" ORDER BY update_at DESC", userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []publishDoc
	for rows.Next() {
		var d publishDoc
		if err := rows.Scan(&d.ID, &d.UserID, &d.Name, &d.Password, &d.Collection, &d.UpdateAt, &d.RefreshHours); err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

func (s *sqlStore) exportAll(ctx context.Context) (map[string][]json.RawMessage, error) {
	out := map[string][]json.RawMessage{}
	users, err := s.queryRaw(ctx, "SELECT id,username,password_hash,is_admin,create_at FROM users",
		func(rows *sql.Rows) (any, error) {
			var u user
			var isAdmin int
			if err := rows.Scan(&u.ID, &u.Username, &u.PasswordHash, &isAdmin, &u.CreateAt); err != nil {
				return nil, err
			}
			u.IsAdmin = isAdmin != 0
			return u, nil
		})
	if err != nil {
		return nil, err
	}
	out["users"] = users
	sessions, err := s.queryRaw(ctx, "SELECT token,user_id,expire_at FROM sessions",
		func(rows *sql.Rows) (any, error) {
			var sess session
			err := rows.Scan(&sess.Token, &sess.UserID, &sess.ExpireAt)
			return sess, err
		})
	if err != nil {
		return nil, err
	}
	out["sessions"] = sessions
	files, err := s.queryRaw(ctx, "SELECT id,user_id,path,content,etag,update_at FROM sync_files",
		func(rows *sql.Rows) (any, error) {
			var f syncFile
			err := rows.Scan(&f.Key, &f.UserID, &f.Path, &f.Content, &f.Etag, &f.UpdateAt)
			return f, err
		})
	if err != nil {
		return nil, err
	}
	out["sync_files"] = files
	docs, err := s.queryRaw(ctx, "SELECT id,user_id,name,password,collection,update_at,refresh_hours FROM docs",
		func(rows *sql.Rows) (any, error) {
			var d publishDoc
			err := rows.Scan(&d.ID, &d.UserID, &d.Name, &d.Password, &d.Collection, &d.UpdateAt, &d.RefreshHours)
			return d, err
		})
	if err != nil {
		return nil, err
	}
	out["docs"] = docs
	return out, nil
}

func (s *sqlStore) queryRaw(ctx context.Context, query string, scan func(*sql.Rows) (any, error)) ([]json.RawMessage, error) {
	rows, err := s.db.QueryContext(ctx, query)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []json.RawMessage
	for rows.Next() {
		item, err := scan(rows)
		if err != nil {
			return nil, err
		}
		raw, err := json.Marshal(item)
		if err != nil {
			return nil, err
		}
		out = append(out, raw)
	}
	return out, rows.Err()
}

func (s *sqlStore) importAll(ctx context.Context, data map[string][]json.RawMessage) error {
	for _, raw := range data["users"] {
		var u user
		if err := json.Unmarshal(raw, &u); err != nil {
			return err
		}
		if _, err := s.userByID(ctx, u.ID); errors.Is(err, errNotFound) {
			if err := s.createUser(ctx, u); err != nil {
				return err
			}
		}
	}
	for _, raw := range data["sessions"] {
		var sess session
		if err := json.Unmarshal(raw, &sess); err != nil {
			return err
		}
		if _, err := s.sessionByToken(ctx, sess.Token); errors.Is(err, errNotFound) {
			if err := s.createSession(ctx, sess); err != nil {
				return err
			}
		}
	}
	for _, raw := range data["sync_files"] {
		var f syncFile
		if err := json.Unmarshal(raw, &f); err != nil {
			return err
		}
		if err := s.putFile(ctx, f); err != nil {
			return err
		}
	}
	for _, raw := range data["docs"] {
		var d publishDoc
		if err := json.Unmarshal(raw, &d); err != nil {
			return err
		}
		d.RefreshHours = normalizeRefreshHours(d.RefreshHours)
		if err := s.upsertDoc(ctx, d); err != nil {
			return err
		}
	}
	return nil
}
