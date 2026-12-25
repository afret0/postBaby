package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"sync"
)

type apiServer struct {
	cfg      config
	st       store
	manageMu sync.Map
}

type ctxKey string

const ctxUserKey ctxKey = "user"

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func writeErr(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, map[string]string{"error": message})
}

func readJSON(r *http.Request, v any, maxBytes int64) error {
	body, err := io.ReadAll(io.LimitReader(r.Body, maxBytes))
	if err != nil {
		return err
	}
	if len(body) == 0 {
		return errors.New("empty body")
	}
	return json.Unmarshal(body, v)
}

func (s *apiServer) currentUser(r *http.Request) *user {
	u, _ := r.Context().Value(ctxUserKey).(*user)
	return u
}

func (s *apiServer) lockManage(userID string) func() {
	v, _ := s.manageMu.LoadOrStore(userID, &sync.Mutex{})
	mu := v.(*sync.Mutex)
	mu.Lock()
	return mu.Unlock
}

func (s *apiServer) auth(next http.HandlerFunc, requireAdmin bool) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		header := r.Header.Get("Authorization")
		token := strings.TrimPrefix(header, "Bearer ")
		if token == "" || token == header {
			writeErr(w, http.StatusUnauthorized, "missing bearer token")
			return
		}
		ctx := r.Context()
		sess, err := s.st.sessionByToken(ctx, token)
		if err != nil {
			writeErr(w, http.StatusUnauthorized, "invalid token")
			return
		}
		if sess.ExpireAt < nowMs() {
			_ = s.st.deleteSession(ctx, token)
			writeErr(w, http.StatusUnauthorized, "token expired, login again")
			return
		}
		u, err := s.st.userByID(ctx, sess.UserID)
		if err != nil {
			writeErr(w, http.StatusUnauthorized, "account removed")
			return
		}
		if requireAdmin && !u.IsAdmin {
			writeErr(w, http.StatusForbidden, "admin only")
			return
		}
		next(w, r.WithContext(context.WithValue(ctx, ctxUserKey, u)))
	}
}

func (s *apiServer) routes(mux *http.ServeMux) {
	mux.HandleFunc("POST /api/login", s.handleLogin)
	mux.HandleFunc("POST /api/logout", s.auth(s.handleLogout, false))
	mux.HandleFunc("GET /api/me", s.auth(s.handleMe, false))

	mux.HandleFunc("GET /api/admin/users", s.auth(s.handleListUsers, true))
	mux.HandleFunc("POST /api/admin/users", s.auth(s.handleCreateUser, true))
	mux.HandleFunc("DELETE /api/admin/users/{id}", s.auth(s.handleDeleteUser, true))
	mux.HandleFunc("PUT /api/admin/users/{id}/password", s.auth(s.handleResetPassword, true))

	mux.HandleFunc("GET /api/sync/manifest", s.auth(s.handleSyncManifestGet, false))
	mux.HandleFunc("PUT /api/sync/manifest", s.auth(s.handleSyncManifestPut, false))
	mux.HandleFunc("GET /api/sync/file", s.auth(s.handleSyncFileGet, false))
	mux.HandleFunc("PUT /api/sync/file", s.auth(s.handleSyncFilePut, false))
	mux.HandleFunc("DELETE /api/sync/file", s.auth(s.handleSyncFileDelete, false))
	mux.HandleFunc("GET /api/sync/list", s.auth(s.handleSyncList, false))

	mux.HandleFunc("GET /api/manage/tree", s.auth(s.handleManageTree, false))
	mux.HandleFunc("GET /api/manage/requests/{id}", s.auth(s.handleManageRequestGet, false))
	mux.HandleFunc("PUT /api/manage/workspaces", s.auth(s.handleManageWorkspace, false))
	mux.HandleFunc("PUT /api/manage/collections", s.auth(s.handleManageCollection, false))
	mux.HandleFunc("PUT /api/manage/requests", s.auth(s.handleManageRequest, false))
	mux.HandleFunc("DELETE /api/manage/records", s.auth(s.handleManageDelete, false))

	mux.HandleFunc("GET /api/docs", s.auth(s.handleListDocs, false))
	mux.HandleFunc("POST /api/docs", s.auth(s.handlePublishDoc, false))
	mux.HandleFunc("DELETE /api/docs/{id}", s.auth(s.handleDeleteDoc, false))
	mux.HandleFunc("GET /api/docs/{id}/view", s.handleDocView)
	mux.HandleFunc("POST /api/docs/{id}/unlock", s.handleDocUnlock)
	mux.HandleFunc("GET /docs/{id}", s.handleDocPage)
	mux.HandleFunc("GET /assets/docs_snippets.js", s.handleDocsSnippetsJS)
	mux.HandleFunc("GET /assets/docs_markdown.js", s.handleDocsMarkdownJS)
	mux.HandleFunc("GET /{$}", s.handleIndex)
	mux.HandleFunc("GET /logo.png", s.handleLogo)
}

func (s *apiServer) handleIndex(w http.ResponseWriter, r *http.Request) {
	if strings.Contains(r.Header.Get("Accept"), "text/html") {
		s.serveIndexPage(w)
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{
		"name": "postbaby-server", "docs": "/docs/{id}", "api": "/api/*",
	})
}

func (s *apiServer) handleLogin(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Username string `json:"username"`
		Password string `json:"password"`
	}
	if err := readJSON(r, &body, 1<<16); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid json body")
		return
	}
	if body.Username == "" || body.Password == "" {
		writeErr(w, http.StatusBadRequest, "username and password required")
		return
	}
	ctx := r.Context()
	u, err := s.st.userByName(ctx, body.Username)
	if err != nil || !checkPassword(body.Password, u.PasswordHash) {
		slog.Info("skip, 登录被拒绝", "username", body.Username, "userExists", err == nil)
		writeErr(w, http.StatusUnauthorized, "wrong username or password")
		return
	}
	if passwordNeedsUpgrade(u.PasswordHash) {
		if err := s.st.setPassword(ctx, u.ID, hashPassword(body.Password)); err != nil {
			slog.Error("fail, 旧密码哈希升级失败", "username", u.Username, "err", err)
		} else {
			slog.Info("hit, 旧密码哈希已升级为bcrypt", "username", u.Username)
		}
	}
	sess := session{
		Token:    newID() + newID(),
		UserID:   u.ID,
		ExpireAt: nowMs() + int64(s.cfg.TokenTTLDays)*86400000,
	}
	if err := s.st.createSession(ctx, sess); err != nil {
		slog.Error("fail, 会话创建失败", "err", err)
		writeErr(w, http.StatusInternalServerError, "session create failed")
		return
	}
	if removed, err := s.st.purgeExpiredSessions(ctx); err != nil {
		slog.Error("fail, 过期会话清理失败", "err", err)
	} else if removed > 0 {
		slog.Info("done, 过期会话已清理", "removed", removed)
	}
	slog.Info("done, 登录成功", "username", u.Username, "isAdmin", u.IsAdmin)
	writeJSON(w, http.StatusOK, map[string]any{
		"token": sess.Token, "expireAt": sess.ExpireAt,
		"username": u.Username, "isAdmin": u.IsAdmin,
	})
}

func (s *apiServer) handleLogout(w http.ResponseWriter, r *http.Request) {
	token := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
	if err := s.st.deleteSession(r.Context(), token); err != nil {
		writeErr(w, http.StatusInternalServerError, "logout failed")
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (s *apiServer) handleMe(w http.ResponseWriter, r *http.Request) {
	u := s.currentUser(r)
	writeJSON(w, http.StatusOK, map[string]any{
		"id": u.ID, "username": u.Username, "isAdmin": u.IsAdmin,
	})
}

func (s *apiServer) handleListUsers(w http.ResponseWriter, r *http.Request) {
	offset, _ := strconv.ParseInt(r.URL.Query().Get("offset"), 10, 64)
	users, err := s.st.listUsers(r.Context(), offset, 200)
	if err != nil {
		slog.Error("fail, 用户列表读取失败", "err", err)
		writeErr(w, http.StatusInternalServerError, "list users failed")
		return
	}
	out := make([]map[string]any, 0, len(users))
	for _, u := range users {
		out = append(out, map[string]any{
			"id": u.ID, "username": u.Username,
			"isAdmin": u.IsAdmin, "createAt": u.CreateAt,
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"users": out, "count": len(out), "isLastPage": len(out) < 200,
		"nextOffset": offset + int64(len(out)),
	})
}

func (s *apiServer) handleCreateUser(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Username string `json:"username"`
		Password string `json:"password"`
		IsAdmin  bool   `json:"isAdmin"`
	}
	if err := readJSON(r, &body, 1<<16); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid json body")
		return
	}
	if len(body.Username) < 2 || len(body.Password) < 6 {
		writeErr(w, http.StatusBadRequest, "username >= 2 chars, password >= 6 chars required")
		return
	}
	ctx := r.Context()
	if _, err := s.st.userByName(ctx, body.Username); err == nil {
		writeErr(w, http.StatusConflict, "username already exists")
		return
	}
	u := user{
		ID: newID(), Username: body.Username,
		PasswordHash: hashPassword(body.Password),
		IsAdmin:      body.IsAdmin, CreateAt: nowMs(),
	}
	if err := s.st.createUser(ctx, u); err != nil {
		slog.Error("fail, 创建账号失败", "username", body.Username, "err", err)
		writeErr(w, http.StatusInternalServerError, "create user failed")
		return
	}
	slog.Info("done, 账号已创建", "username", u.Username, "isAdmin", u.IsAdmin)
	writeJSON(w, http.StatusOK, map[string]any{"id": u.ID, "username": u.Username})
}

func (s *apiServer) handleDeleteUser(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	target := s.currentUser(r)
	if id == target.ID {
		writeErr(w, http.StatusBadRequest, "cannot delete yourself")
		return
	}
	if _, err := s.st.userByID(r.Context(), id); err != nil {
		writeErr(w, http.StatusNotFound, "user not found")
		return
	}
	if err := s.st.deleteUser(r.Context(), id); err != nil {
		slog.Error("fail, 删除账号失败", "id", id, "err", err)
		writeErr(w, http.StatusInternalServerError, "delete user failed")
		return
	}
	slog.Info("done, 账号已删除", "id", id)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (s *apiServer) handleResetPassword(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	var body struct {
		Password string `json:"password"`
	}
	if err := readJSON(r, &body, 1<<16); err != nil || len(body.Password) < 6 {
		writeErr(w, http.StatusBadRequest, "password >= 6 chars required")
		return
	}
	if _, err := s.st.userByID(r.Context(), id); err != nil {
		writeErr(w, http.StatusNotFound, "user not found")
		return
	}
	if err := s.st.setPassword(r.Context(), id, hashPassword(body.Password)); err != nil {
		writeErr(w, http.StatusInternalServerError, "reset password failed")
		return
	}
	slog.Info("done, 密码已重置", "id", id)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func validSyncPath(path string) bool {
	if path == "" || len(path) > 400 || strings.Contains(path, "..") || strings.HasPrefix(path, "/") {
		return false
	}
	if path == "manifest.json" {
		return true
	}
	if strings.HasPrefix(path, "requests/") && strings.HasSuffix(path, ".json") {
		return true
	}
	parts := strings.Split(path, "/")
	if len(parts) != 3 || parts[0] != "devices" || !validDeviceID(parts[1]) {
		return false
	}
	name := parts[2]
	if name == "head.json" {
		return true
	}
	if strings.HasPrefix(name, "seg-") && strings.HasSuffix(name, ".jsonl") {
		return validSeqName(strings.TrimSuffix(strings.TrimPrefix(name, "seg-"), ".jsonl"))
	}
	if strings.HasPrefix(name, "baseline-") && strings.HasSuffix(name, ".json") {
		return validSeqName(strings.TrimSuffix(strings.TrimPrefix(name, "baseline-"), ".json"))
	}
	return false
}

func validDeviceID(id string) bool {
	if id == "" || len(id) > 64 {
		return false
	}
	for _, c := range id {
		if !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '-' || c == '_') {
			return false
		}
	}
	return true
}

func validSeqName(seq string) bool {
	if seq == "" || len(seq) > 20 {
		return false
	}
	for _, c := range seq {
		if c < '0' || c > '9' {
			return false
		}
	}
	return true
}

func validSyncPrefix(prefix string) bool {
	if prefix == "" || prefix == "devices/" || prefix == "requests/" {
		return true
	}
	if !strings.HasPrefix(prefix, "devices/") || !strings.HasSuffix(prefix, "/") {
		return false
	}
	return validDeviceID(strings.TrimSuffix(strings.TrimPrefix(prefix, "devices/"), "/"))
}

func validSyncBody(path string, content []byte) bool {
	if !strings.HasSuffix(path, ".jsonl") {
		return json.Valid(content)
	}
	for _, line := range strings.Split(string(content), "\n") {
		if strings.TrimSpace(line) == "" {
			continue
		}
		if !json.Valid([]byte(line)) {
			return false
		}
	}
	return true
}

func (s *apiServer) handleSyncManifestGet(w http.ResponseWriter, r *http.Request) {
	s.serveSyncFile(w, r, "manifest.json")
}

func (s *apiServer) handleSyncFileGet(w http.ResponseWriter, r *http.Request) {
	path := r.URL.Query().Get("path")
	if !validSyncPath(path) || path == "manifest.json" {
		writeErr(w, http.StatusBadRequest, "invalid path")
		return
	}
	s.serveSyncFile(w, r, path)
}

func (s *apiServer) serveSyncFile(w http.ResponseWriter, r *http.Request, path string) {
	f, err := s.st.getFile(r.Context(), s.currentUser(r).ID, path)
	if errors.Is(err, errNotFound) {
		writeErr(w, http.StatusNotFound, "not found")
		return
	}
	if err != nil {
		slog.Error("fail, 同步文件读取失败", "path", path, "err", err)
		writeErr(w, http.StatusInternalServerError, "read failed")
		return
	}
	if match := r.Header.Get("If-None-Match"); match != "" && match == f.Etag {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	w.Header().Set("ETag", f.Etag)
	if strings.HasSuffix(path, ".jsonl") {
		w.Header().Set("Content-Type", "application/x-ndjson; charset=utf-8")
	} else {
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
	}
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(f.Content)
}

func (s *apiServer) handleSyncManifestPut(w http.ResponseWriter, r *http.Request) {
	s.storeSyncFile(w, r, "manifest.json")
}

func (s *apiServer) handleSyncFilePut(w http.ResponseWriter, r *http.Request) {
	path := r.URL.Query().Get("path")
	if !validSyncPath(path) || path == "manifest.json" {
		writeErr(w, http.StatusBadRequest, "invalid path")
		return
	}
	s.storeSyncFile(w, r, path)
}

func (s *apiServer) storeSyncFile(w http.ResponseWriter, r *http.Request, path string) {
	content, err := io.ReadAll(io.LimitReader(r.Body, int64(s.cfg.MaxBodyMB)<<20))
	if err != nil {
		writeErr(w, http.StatusBadRequest, "read body failed")
		return
	}
	if !validSyncBody(path, content) {
		writeErr(w, http.StatusBadRequest, "body must be valid json")
		return
	}
	etag := etagOf(content)
	f := syncFile{
		UserID: s.currentUser(r).ID, Path: path,
		Content: content, Etag: etag, UpdateAt: nowMs(),
	}
	if err := s.st.putFile(r.Context(), f); err != nil {
		slog.Error("fail, 同步文件写入失败", "path", path, "err", err)
		writeErr(w, http.StatusInternalServerError, "write failed")
		return
	}
	w.Header().Set("ETag", etag)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (s *apiServer) handleSyncFileDelete(w http.ResponseWriter, r *http.Request) {
	path := r.URL.Query().Get("path")
	if !validSyncPath(path) || path == "manifest.json" {
		writeErr(w, http.StatusBadRequest, "invalid path")
		return
	}
	if err := s.st.deleteFile(r.Context(), s.currentUser(r).ID, path); err != nil {
		writeErr(w, http.StatusInternalServerError, "delete failed")
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (s *apiServer) handleSyncList(w http.ResponseWriter, r *http.Request) {
	prefix := r.URL.Query().Get("prefix")
	if !validSyncPrefix(prefix) {
		writeErr(w, http.StatusBadRequest, "invalid prefix")
		return
	}
	keys, err := s.st.listFilePaths(r.Context(), s.currentUser(r).ID, prefix)
	if err != nil {
		slog.Error("fail, 同步文件列举失败", "prefix", prefix, "err", err)
		writeErr(w, http.StatusInternalServerError, "list failed")
		return
	}
	writeJSON(w, http.StatusOK, map[string][]string{"keys": keys})
}
