package main

import (
	_ "embed"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"strings"
)

//go:embed web/docs.html
var docsHTML string

//go:embed web/docs_snippets.js
var docsSnippetsJS string

func (s *apiServer) handleListDocs(w http.ResponseWriter, r *http.Request) {
	docs, err := s.st.listDocs(r.Context(), s.currentUser(r).ID)
	if err != nil {
		slog.Error("fail, 文档列表读取失败", "err", err)
		writeErr(w, http.StatusInternalServerError, "list docs failed")
		return
	}
	out := make([]map[string]any, 0, len(docs))
	for _, d := range docs {
		out = append(out, map[string]any{
			"id": d.ID, "name": d.Name, "updateAt": d.UpdateAt,
			"hasPassword": d.Password != "",
			"url":         "/docs/" + d.ID,
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{"docs": out, "count": len(out)})
}

var docRefreshChoices = []int{0, 1, 3, 6, 12, 24}

const defaultDocRefreshHours = 3

func normalizeRefreshHours(h int) int {
	for _, c := range docRefreshChoices {
		if h == c {
			return h
		}
	}
	return defaultDocRefreshHours
}

func storedRefreshHours(h int) int {
	if h == 0 {
		return defaultDocRefreshHours
	}
	return h
}

func (s *apiServer) handlePublishDoc(w http.ResponseWriter, r *http.Request) {
	var body struct {
		ID           string          `json:"id"`
		Name         string          `json:"name"`
		Password     string          `json:"password"`
		Collection   json.RawMessage `json:"collection"`
		RefreshHours *int            `json:"refreshHours"`
	}
	if err := readJSON(r, &body, int64(s.cfg.MaxBodyMB)<<20); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid json body")
		return
	}
	if body.Name == "" || len(body.Collection) == 0 {
		writeErr(w, http.StatusBadRequest, "name and collection required")
		return
	}
	refreshHours := defaultDocRefreshHours
	if body.RefreshHours != nil {
		refreshHours = *body.RefreshHours
		valid := false
		for _, c := range docRefreshChoices {
			if refreshHours == c {
				valid = true
				break
			}
		}
		if !valid {
			writeErr(w, http.StatusBadRequest, "refreshHours must be one of 0,1,3,6,12,24")
			return
		}
	}
	var probe struct {
		Info map[string]any `json:"info"`
		Item []any          `json:"item"`
	}
	if err := json.Unmarshal(body.Collection, &probe); err != nil || probe.Info == nil || probe.Item == nil {
		writeErr(w, http.StatusBadRequest, "collection must be a postman v2.1 json")
		return
	}
	id := body.ID
	if id == "" {
		id = newID()
	}
	ctx := r.Context()
	if existing, err := s.st.getDoc(ctx, id); err == nil && existing.UserID != s.currentUser(r).ID {
		writeErr(w, http.StatusForbidden, "doc belongs to another account")
		return
	}
	passwordHash := ""
	if body.Password != "" {
		passwordHash = hashPassword(body.Password)
	}
	d := publishDoc{
		ID: id, UserID: s.currentUser(r).ID, Name: body.Name,
		Password: passwordHash, Collection: body.Collection, UpdateAt: nowMs(),
		RefreshHours: refreshHours,
	}
	if err := s.st.upsertDoc(ctx, d); err != nil {
		slog.Error("fail, 文档发布失败", "id", id, "err", err)
		writeErr(w, http.StatusInternalServerError, "publish failed")
		return
	}
	slog.Info("done, 文档已发布", "id", id, "name", body.Name, "hasPassword", passwordHash != "", "refreshHours", refreshHours)
	writeJSON(w, http.StatusOK, map[string]any{"id": id, "url": "/docs/" + id})
}

func (s *apiServer) handleDeleteDoc(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if _, err := s.st.getDoc(r.Context(), id); err != nil {
		writeErr(w, http.StatusNotFound, "doc not found")
		return
	}
	if err := s.st.deleteDoc(r.Context(), s.currentUser(r).ID, id); err != nil {
		writeErr(w, http.StatusInternalServerError, "delete failed")
		return
	}
	slog.Info("done, 文档已删除", "id", id)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (s *apiServer) handleDocPage(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if _, err := s.st.getDoc(r.Context(), id); err != nil {
		http.Error(w, "doc not found", http.StatusNotFound)
		return
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	_, _ = w.Write([]byte(strings.ReplaceAll(docsHTML, "__DOC_ID__", id)))
}

func (s *apiServer) handleDocsSnippetsJS(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/javascript; charset=utf-8")
	w.Header().Set("Cache-Control", "public, max-age=300")
	_, _ = w.Write([]byte(docsSnippetsJS))
}

func (s *apiServer) handleDocView(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	d, err := s.st.getDoc(r.Context(), id)
	if err != nil {
		writeErr(w, http.StatusNotFound, "doc not found")
		return
	}
	if d.Password != "" {
		writeJSON(w, http.StatusOK, map[string]any{
			"id": d.ID, "name": d.Name, "updateAt": d.UpdateAt, "locked": true,
			"refreshHours": d.RefreshHours,
		})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"id": d.ID, "name": d.Name, "updateAt": d.UpdateAt, "locked": false,
		"refreshHours": d.RefreshHours,
		"collection":   json.RawMessage(d.Collection),
	})
}

func (s *apiServer) handleDocUnlock(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	var body struct {
		Password string `json:"password"`
	}
	if err := readJSON(r, &body, 1<<16); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid json body")
		return
	}
	d, err := s.st.getDoc(r.Context(), id)
	if errors.Is(err, errNotFound) {
		writeErr(w, http.StatusNotFound, "doc not found")
		return
	}
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "read failed")
		return
	}
	if d.Password != "" && !checkPassword(body.Password, d.Password) {
		slog.Info("skip, 文档密码错误拒绝访问", "id", id)
		writeErr(w, http.StatusUnauthorized, "wrong password")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"id": d.ID, "name": d.Name, "updateAt": d.UpdateAt, "locked": false,
		"refreshHours": d.RefreshHours,
		"collection":   json.RawMessage(d.Collection),
	})
}
