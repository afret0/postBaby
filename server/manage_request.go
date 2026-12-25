package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"strings"
)

func normalizeKV(items []kvItem) []kvItem {
	if items == nil {
		return []kvItem{}
	}
	out := make([]kvItem, 0, len(items))
	for _, item := range items {
		enabled := true
		if item.Enabled != nil {
			enabled = *item.Enabled
		}
		out = append(out, kvItem{
			Key: item.Key, Value: item.Value,
			Enabled: &enabled, Description: item.Description,
		})
	}
	return out
}

func (s *apiServer) handleManageRequest(w http.ResponseWriter, r *http.Request) {
	var body struct {
		ID             string          `json:"id"`
		CollectionID   string          `json:"collectionId"`
		CollectionName string          `json:"collectionName"`
		WorkspaceID    string          `json:"workspaceId"`
		WorkspaceName  string          `json:"workspaceName"`
		Name           string          `json:"name"`
		Method         string          `json:"method"`
		URL            string          `json:"url"`
		FolderPath     json.RawMessage `json:"folderPath"`
		Headers        []kvItem        `json:"headers"`
		Params         []kvItem        `json:"params"`
		BodyMode       string          `json:"bodyMode"`
		Body           string          `json:"body"`
		Description    string          `json:"description"`
		Examples       []exampleItem   `json:"examples"`
	}
	if err := readJSON(r, &body, int64(s.cfg.MaxBodyMB)<<20); err != nil || body.Name == "" {
		writeErr(w, http.StatusBadRequest, "name required")
		return
	}
	unlock := s.lockManage(s.currentUser(r).ID)
	defer unlock()
	m, err := s.loadManifest(r)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "load manifest failed")
		return
	}
	collectionID := body.CollectionID
	if collectionID == "" && body.CollectionName != "" {
		workspaceID := body.WorkspaceID
		if workspaceID == "" && body.WorkspaceName != "" {
			for _, ws := range m.Workspaces {
				if ws.Name == body.WorkspaceName {
					workspaceID = ws.ID
					break
				}
			}
			if workspaceID == "" {
				workspaceID = newID()
				m.Workspaces = append(m.Workspaces, mWorkspace{
					ID: workspaceID, Name: body.WorkspaceName,
					CreateAt: nowMs(), UpdateAt: nowMs(),
					DeviceID: "server", DeviceName: "manage-api",
				})
				m.dropTombstone(workspaceID)
			}
		}
		if workspaceID == "" {
			writeErr(w, http.StatusBadRequest, "collectionId or (collectionName + workspaceId/workspaceName) required")
			return
		}
		for _, c := range m.Collections {
			if c.WorkspaceID == workspaceID && c.Name == body.CollectionName {
				collectionID = c.ID
				break
			}
		}
		if collectionID == "" {
			collectionID = newID()
			m.Collections = append(m.Collections, mCollection{
				ID: collectionID, WorkspaceID: workspaceID, Name: body.CollectionName,
				CreateAt: nowMs(), UpdateAt: nowMs(),
				DeviceID: "server", DeviceName: "manage-api",
			})
			m.dropTombstone(collectionID)
			slog.Info("hit, 按名称自动创建集合", "name", body.CollectionName, "id", collectionID)
		}
	}
	if collectionID == "" {
		writeErr(w, http.StatusBadRequest, "collectionId or collectionName required")
		return
	}
	folderPath, err := parseFolderPath(body.FolderPath)
	if err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	now := nowMs()
	id := body.ID
	if id == "" {
		for _, req := range m.Requests {
			if req.CollectionID == collectionID && req.Name == body.Name && canonicalFolderPath(req.FolderPath) == folderPath {
				id = req.ID
				break
			}
		}
	}
	method := strings.ToUpper(strings.TrimSpace(body.Method))
	if method == "" {
		method = "GET"
	}
	bodyMode := body.BodyMode
	if bodyMode == "" {
		bodyMode = "none"
	}
	switch bodyMode {
	case "none", "json", "raw", "urlencoded", "formdata", "grpc":
	default:
		writeErr(w, http.StatusBadRequest, "bodyMode must be none|json|raw|urlencoded|formdata|grpc")
		return
	}
	if len(body.Examples) > exampleMaxPerRequest {
		slog.Info("skip, 示例超过上限拒绝写入", "name", body.Name, "count", len(body.Examples), "max", exampleMaxPerRequest)
		writeErr(w, http.StatusBadRequest, "at most 20 examples per request")
		return
	}
	var existing *mRequest
	for i := range m.Requests {
		if m.Requests[i].ID == id {
			existing = &m.Requests[i]
			break
		}
	}
	payload := requestPayload{
		Headers:     normalizeKV(body.Headers),
		Params:      normalizeKV(body.Params),
		BodyMode:    bodyMode,
		Body:        body.Body,
		Description: body.Description,
		Examples:    normalizeExamples(body.Examples, body.Name, now),
	}
	payloadRaw, err := json.Marshal(payload)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "encode payload failed")
		return
	}
	if existing != nil && existing.CollectionID == collectionID && existing.Name == body.Name &&
		existing.Method == method && existing.URL == body.URL && canonicalFolderPath(existing.FolderPath) == folderPath {
		if stored, ok := m.Payloads[id]; ok && samePayloadJSON(stored, payloadRaw) {
			slog.Info("skip, manage API 内容未变化不写入", "id", id, "name", body.Name)
			writeJSON(w, http.StatusOK, map[string]any{"id": id, "collectionId": collectionID, "created": false, "unchanged": true})
			return
		}
	}
	created := existing == nil
	if existing != nil {
		existing.CollectionID = collectionID
		existing.Name = body.Name
		existing.Method = method
		existing.URL = body.URL
		existing.FolderPath = folderPath
		existing.UpdateAt = now
		existing.DeviceID = "server"
		existing.DeviceName = "manage-api"
	} else {
		if id == "" {
			id = newID()
		}
		m.Requests = append(m.Requests, mRequest{
			ID: id, CollectionID: collectionID, Name: body.Name,
			Method: method, URL: body.URL, FolderPath: folderPath, CreateAt: now, UpdateAt: now,
			DeviceID: "server", DeviceName: "manage-api",
		})
	}
	m.dropTombstone(id)
	if m.Payloads == nil {
		m.Payloads = map[string]json.RawMessage{}
	}
	m.Payloads[id] = payloadRaw
	if err := s.saveManifest(r, m); err != nil {
		slog.Error("fail, 请求元数据保存失败", "id", id, "err", err)
		writeErr(w, http.StatusInternalServerError, "save failed")
		return
	}
	slog.Info("done, 管理接口写入请求", "id", id, "name", body.Name, "method", method, "created", created, "examples", len(payload.Examples))
	writeJSON(w, http.StatusOK, map[string]any{"id": id, "collectionId": collectionID, "created": created})
}

func parseFolderPath(raw json.RawMessage) (string, error) {
	if len(raw) == 0 || string(raw) == "null" {
		return "", nil
	}
	var items []any
	if err := json.Unmarshal(raw, &items); err != nil {
		return "", errors.New("folderPath must be a list")
	}
	segments := make([]string, 0, len(items))
	for _, item := range items {
		segment, ok := item.(string)
		if !ok || segment == "" {
			return "", errors.New("folderPath segments must be non-empty strings")
		}
		segments = append(segments, segment)
	}
	if len(segments) == 0 {
		return "", nil
	}
	out, err := json.Marshal(segments)
	if err != nil {
		return "", errors.New("folderPath must be a list")
	}
	return string(out), nil
}

func canonicalFolderPath(stored string) string {
	if stored == "" {
		return ""
	}
	var segments []string
	if err := json.Unmarshal([]byte(stored), &segments); err != nil || len(segments) == 0 {
		return ""
	}
	out, err := json.Marshal(segments)
	if err != nil {
		return ""
	}
	return string(out)
}

func samePayloadJSON(stored, desired []byte) bool {
	var p requestPayload
	if err := json.Unmarshal(stored, &p); err != nil {
		return false
	}
	normalized, err := json.Marshal(p)
	if err != nil {
		return false
	}
	return bytes.Equal(normalized, desired)
}

func (s *apiServer) handleManageRequestGet(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if id == "" || !validDeviceID(id) {
		writeErr(w, http.StatusBadRequest, "invalid id")
		return
	}
	m, err := s.loadManifest(r)
	if err != nil {
		slog.Error("fail, 请求 payload 读取失败", "id", id, "err", err)
		writeErr(w, http.StatusInternalServerError, "read failed")
		return
	}
	payload, ok := m.Payloads[id]
	if !ok {
		writeErr(w, http.StatusNotFound, "not found")
		return
	}
	etag := etagOf(payload)
	if match := r.Header.Get("If-None-Match"); match != "" && match == etag {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	w.Header().Set("ETag", etag)
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(payload)
}

func (s *apiServer) handleManageDelete(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Kind string `json:"kind"`
		ID   string `json:"id"`
	}
	if err := readJSON(r, &body, 1<<16); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid json body")
		return
	}
	switch body.Kind {
	case "workspace", "collection", "request", "environment", "globals":
	default:
		writeErr(w, http.StatusBadRequest, "kind must be workspace|collection|request|environment|globals")
		return
	}
	if body.ID == "" {
		writeErr(w, http.StatusBadRequest, "id required")
		return
	}
	unlock := s.lockManage(s.currentUser(r).ID)
	defer unlock()
	m, err := s.loadManifest(r)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "load manifest failed")
		return
	}
	now := nowMs()
	removeIDs := map[string]bool{body.ID: true}
	kindByID := map[string]string{body.ID: body.Kind}
	switch body.Kind {
	case "workspace":
		var kept []mWorkspace
		for _, ws := range m.Workspaces {
			if ws.ID == body.ID {
				continue
			}
			kept = append(kept, ws)
		}
		m.Workspaces = kept
		var keptCols []mCollection
		for _, c := range m.Collections {
			if c.WorkspaceID == body.ID {
				removeIDs[c.ID] = true
				kindByID[c.ID] = "collection"
				continue
			}
			keptCols = append(keptCols, c)
		}
		m.Collections = keptCols
		var keptEnvs []json.RawMessage
		for _, raw := range m.Environments {
			var probe struct {
				ID          string `json:"id"`
				WorkspaceID string `json:"workspaceId"`
			}
			_ = json.Unmarshal(raw, &probe)
			if probe.WorkspaceID == body.ID {
				removeIDs[probe.ID] = true
				kindByID[probe.ID] = "environment"
				continue
			}
			keptEnvs = append(keptEnvs, raw)
		}
		m.Environments = keptEnvs
	case "collection":
		var kept []mCollection
		for _, c := range m.Collections {
			if c.ID != body.ID {
				kept = append(kept, c)
			}
		}
		m.Collections = kept
	}
	var keptReqs []mRequest
	for _, req := range m.Requests {
		if removeIDs[req.ID] || (body.Kind == "collection" && req.CollectionID == body.ID) {
			removeIDs[req.ID] = true
			kindByID[req.ID] = "request"
			delete(m.Payloads, req.ID)
			continue
		}
		keptReqs = append(keptReqs, req)
	}
	m.Requests = keptReqs
	if body.Kind == "environment" {
		var kept []json.RawMessage
		for _, raw := range m.Environments {
			var probe struct {
				ID string `json:"id"`
			}
			_ = json.Unmarshal(raw, &probe)
			if probe.ID != body.ID {
				kept = append(kept, raw)
			}
		}
		m.Environments = kept
	}
	if body.Kind == "globals" {
		var kept []json.RawMessage
		for _, raw := range m.Globals {
			var probe struct {
				ID string `json:"id"`
			}
			_ = json.Unmarshal(raw, &probe)
			if probe.ID != body.ID {
				kept = append(kept, raw)
			}
		}
		m.Globals = kept
	}
	for id := range removeIDs {
		kind := kindByID[id]
		replaced := false
		for i := range m.Tombstones {
			if m.Tombstones[i].ID == id {
				m.Tombstones[i].DeletedAt = now
				m.Tombstones[i].DeviceID = "server"
				replaced = true
				break
			}
		}
		if !replaced {
			m.Tombstones = append(m.Tombstones, mTombstone{ID: id, Kind: kind, DeletedAt: now, DeviceID: "server"})
		}
	}
	if err := s.saveManifest(r, m); err != nil {
		writeErr(w, http.StatusInternalServerError, "save failed")
		return
	}
	slog.Info("done, 管理接口删除记录", "kind", body.Kind, "id", body.ID, "removedCount", len(removeIDs))
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "removedCount": len(removeIDs)})
}
