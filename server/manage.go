package main

import (
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
)

type kvItem struct {
	Key         string `json:"key"`
	Value       string `json:"value"`
	Enabled     *bool  `json:"enabled,omitempty"`
	Description string `json:"description,omitempty"`
}

type mWorkspace struct {
	ID         string `json:"id"`
	Name       string `json:"name"`
	SortKey    *int64 `json:"sortKey,omitempty"`
	CreateAt   int64  `json:"createAt"`
	UpdateAt   int64  `json:"updateAt"`
	DeviceID   string `json:"deviceId"`
	DeviceName string `json:"deviceName"`
}

type mCollection struct {
	ID          string `json:"id"`
	WorkspaceID string `json:"workspaceId"`
	Name        string `json:"name"`
	Description string `json:"description,omitempty"`
	FolderDocs  string `json:"folderDocs,omitempty"`
	SortKey     *int64 `json:"sortKey,omitempty"`
	CreateAt    int64  `json:"createAt"`
	UpdateAt    int64  `json:"updateAt"`
	DeviceID    string `json:"deviceId"`
	DeviceName  string `json:"deviceName"`
}

type mRequest struct {
	ID           string `json:"id"`
	CollectionID string `json:"collectionId"`
	Name         string `json:"name"`
	Method       string `json:"method"`
	URL          string `json:"url"`
	FolderPath   string `json:"folderPath,omitempty"`
	SortKey      *int64 `json:"sortKey,omitempty"`
	CreateAt     int64  `json:"createAt"`
	UpdateAt     int64  `json:"updateAt"`
	DeviceID     string `json:"deviceId"`
	DeviceName   string `json:"deviceName"`
}

type mTombstone struct {
	ID        string `json:"id"`
	Kind      string `json:"kind"`
	DeletedAt int64  `json:"deletedAt"`
}

type mManifest struct {
	Version      int                        `json:"version"`
	UpdatedAt    int64                      `json:"updatedAt"`
	Workspaces   []mWorkspace               `json:"workspaces"`
	Collections  []mCollection              `json:"collections"`
	Requests     []mRequest                 `json:"requests"`
	Environments []json.RawMessage          `json:"environments"`
	Globals      []json.RawMessage          `json:"globals"`
	Tombstones   []mTombstone               `json:"tombstones"`
	Extra        map[string]json.RawMessage `json:"-"`
}

type requestPayload struct {
	Headers     []kvItem      `json:"headers"`
	Params      []kvItem      `json:"params"`
	BodyMode    string        `json:"bodyMode"`
	Body        string        `json:"body"`
	Description string        `json:"description"`
	Examples    []exampleItem `json:"examples"`
}

const exampleMaxPerRequest = 20

type exampleHeader struct {
	Key   string `json:"key"`
	Value string `json:"value"`
}

type exampleItem struct {
	ID         string          `json:"id"`
	Name       string          `json:"name"`
	Status     int             `json:"status"`
	StatusText string          `json:"statusText,omitempty"`
	Headers    []exampleHeader `json:"headers"`
	Body       string          `json:"body"`
	CreateAt   int64           `json:"createAt"`
	UpdateAt   int64           `json:"updateAt"`
}

func normalizeExamples(items []exampleItem, fallbackName string, now int64) []exampleItem {
	out := make([]exampleItem, 0, len(items))
	for _, item := range items {
		if item.ID == "" {
			item.ID = newID()
		}
		if item.Name == "" {
			item.Name = fallbackName
		}
		if item.Headers == nil {
			item.Headers = []exampleHeader{}
		}
		if item.CreateAt == 0 {
			item.CreateAt = now
		}
		if item.UpdateAt == 0 {
			item.UpdateAt = now
		}
		out = append(out, item)
	}
	return out
}

func (s *apiServer) loadManifest(r *http.Request) (*mManifest, error) {
	f, err := s.st.getFile(r.Context(), s.currentUser(r).ID, "manifest.json")
	if errors.Is(err, errNotFound) {
		return &mManifest{Version: 1}, nil
	}
	if err != nil {
		return nil, err
	}
	var m mManifest
	if err := json.Unmarshal(f.Content, &m); err != nil {
		return nil, err
	}
	if m.Version == 0 {
		m.Version = 1
	}
	return &m, nil
}

func (s *apiServer) saveManifest(r *http.Request, m *mManifest) error {
	m.UpdatedAt = nowMs()
	raw, err := json.Marshal(m)
	if err != nil {
		return err
	}
	return s.st.putFile(r.Context(), syncFile{
		UserID: s.currentUser(r).ID, Path: "manifest.json",
		Content: raw, Etag: etagOf(raw), UpdateAt: nowMs(),
	})
}

func (m *mManifest) dropTombstone(id string) {
	out := m.Tombstones[:0]
	for _, t := range m.Tombstones {
		if t.ID != id {
			out = append(out, t)
		}
	}
	m.Tombstones = out
}

func (s *apiServer) handleManageTree(w http.ResponseWriter, r *http.Request) {
	m, err := s.loadManifest(r)
	if err != nil {
		slog.Error("fail, 管理树读取失败", "err", err)
		writeErr(w, http.StatusInternalServerError, "load manifest failed")
		return
	}
	writeJSON(w, http.StatusOK, m)
}

func (s *apiServer) handleManageWorkspace(w http.ResponseWriter, r *http.Request) {
	var body struct {
		ID   string `json:"id"`
		Name string `json:"name"`
	}
	if err := readJSON(r, &body, 1<<16); err != nil || body.Name == "" {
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
	now := nowMs()
	id := body.ID
	if id == "" {
		for _, ws := range m.Workspaces {
			if ws.Name == body.Name {
				id = ws.ID
				break
			}
		}
	}
	if id == "" {
		id = newID()
	}
	found := false
	for i := range m.Workspaces {
		if m.Workspaces[i].ID == id {
			m.Workspaces[i].Name = body.Name
			m.Workspaces[i].UpdateAt = now
			m.Workspaces[i].DeviceID = "server"
			m.Workspaces[i].DeviceName = "manage-api"
			found = true
			break
		}
	}
	if !found {
		m.Workspaces = append(m.Workspaces, mWorkspace{
			ID: id, Name: body.Name, CreateAt: now, UpdateAt: now,
			DeviceID: "server", DeviceName: "manage-api",
		})
	}
	m.dropTombstone(id)
	if err := s.saveManifest(r, m); err != nil {
		slog.Error("fail, 工作空间保存失败", "id", id, "err", err)
		writeErr(w, http.StatusInternalServerError, "save failed")
		return
	}
	slog.Info("done, 管理接口写入工作空间", "id", id, "name", body.Name, "created", !found)
	writeJSON(w, http.StatusOK, map[string]any{"id": id, "created": !found})
}

func (s *apiServer) handleManageCollection(w http.ResponseWriter, r *http.Request) {
	var body struct {
		ID            string `json:"id"`
		WorkspaceID   string `json:"workspaceId"`
		WorkspaceName string `json:"workspaceName"`
		Name          string `json:"name"`
		Description   string `json:"description"`
		FolderDocs    string `json:"folderDocs"`
	}
	if err := readJSON(r, &body, 1<<16); err != nil || body.Name == "" {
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
			slog.Info("hit, 按名称自动创建工作空间", "name", body.WorkspaceName, "id", workspaceID)
		}
	}
	if workspaceID == "" {
		writeErr(w, http.StatusBadRequest, "workspaceId or workspaceName required")
		return
	}
	now := nowMs()
	id := body.ID
	if id == "" {
		for _, c := range m.Collections {
			if c.WorkspaceID == workspaceID && c.Name == body.Name {
				id = c.ID
				break
			}
		}
	}
	if id == "" {
		id = newID()
	}
	found := false
	for i := range m.Collections {
		if m.Collections[i].ID == id {
			m.Collections[i].WorkspaceID = workspaceID
			m.Collections[i].Name = body.Name
			m.Collections[i].Description = body.Description
			m.Collections[i].FolderDocs = body.FolderDocs
			m.Collections[i].UpdateAt = now
			m.Collections[i].DeviceID = "server"
			m.Collections[i].DeviceName = "manage-api"
			found = true
			break
		}
	}
	if !found {
		m.Collections = append(m.Collections, mCollection{
			ID: id, WorkspaceID: workspaceID, Name: body.Name,
			Description: body.Description, FolderDocs: body.FolderDocs,
			CreateAt: now, UpdateAt: now,
			DeviceID: "server", DeviceName: "manage-api",
		})
	}
	m.dropTombstone(id)
	if err := s.saveManifest(r, m); err != nil {
		slog.Error("fail, 集合保存失败", "id", id, "err", err)
		writeErr(w, http.StatusInternalServerError, "save failed")
		return
	}
	slog.Info("done, 管理接口写入集合", "id", id, "name", body.Name, "created", !found)
	writeJSON(w, http.StatusOK, map[string]any{"id": id, "workspaceId": workspaceID, "created": !found})
}
