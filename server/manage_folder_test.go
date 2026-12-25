package main

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

type manageTestEnv struct {
	mux *http.ServeMux
	st  *sqlStore
}

func newManageTestEnv(t *testing.T) *manageTestEnv {
	t.Helper()
	st := openTestSQLStore(t)
	ctx := context.Background()
	if err := st.createUser(ctx, user{ID: "u1", Username: "alice", PasswordHash: "x", CreateAt: 1}); err != nil {
		t.Fatal(err)
	}
	if err := st.createSession(ctx, session{Token: "tok", UserID: "u1", ExpireAt: nowMs() + 86400000}); err != nil {
		t.Fatal(err)
	}
	s := &apiServer{cfg: config{MaxBodyMB: 10, TokenTTLDays: 30}, st: st}
	mux := http.NewServeMux()
	s.routes(mux)
	return &manageTestEnv{mux: mux, st: st}
}

func (e *manageTestEnv) do(t *testing.T, method, path string, body any) *httptest.ResponseRecorder {
	t.Helper()
	var raw []byte
	if body != nil {
		var err error
		raw, err = json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
	}
	r := httptest.NewRequest(method, path, bytes.NewReader(raw))
	r.Header.Set("Authorization", "Bearer tok")
	w := httptest.NewRecorder()
	e.mux.ServeHTTP(w, r)
	return w
}

func (e *manageTestEnv) manifest(t *testing.T) mManifest {
	t.Helper()
	w := e.do(t, http.MethodGet, "/api/manage/tree", nil)
	if w.Code != http.StatusOK {
		t.Fatalf("tree status = %d body=%s", w.Code, w.Body.String())
	}
	var m mManifest
	if err := json.Unmarshal(w.Body.Bytes(), &m); err != nil {
		t.Fatal(err)
	}
	return m
}

func (e *manageTestEnv) headBytes(t *testing.T) []byte {
	t.Helper()
	f, err := e.st.getFile(context.Background(), "u1", segHeadKey(manageDeviceID))
	if err != nil {
		t.Fatal(err)
	}
	return f.Content
}

func TestManageRequestFolderPathLifecycle(t *testing.T) {
	e := newManageTestEnv(t)
	req := map[string]any{
		"collectionId": "c1",
		"name":         "Get",
		"method":       "POST",
		"url":          "{{host}}:{{port}}/assetV1.BeanSvc/Get",
		"folderPath":   []string{"asset-v1", "beanSvc"},
		"bodyMode":     "json",
		"body":         `{"uid":"1"}`,
	}
	w := e.do(t, http.MethodPut, "/api/manage/requests", req)
	if w.Code != http.StatusOK {
		t.Fatalf("create status = %d body=%s", w.Code, w.Body.String())
	}
	var created struct {
		ID      string `json:"id"`
		Created bool   `json:"created"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &created); err != nil {
		t.Fatal(err)
	}
	if !created.Created || created.ID == "" {
		t.Fatalf("create response wrong: %+v", created)
	}
	m := e.manifest(t)
	if len(m.Requests) != 1 || m.Requests[0].FolderPath != `["asset-v1","beanSvc"]` {
		t.Fatalf("stored folderPath wrong: %+v", m.Requests)
	}

	headBefore := e.headBytes(t)
	w = e.do(t, http.MethodPut, "/api/manage/requests", req)
	var again struct {
		ID        string `json:"id"`
		Created   bool   `json:"created"`
		Unchanged bool   `json:"unchanged"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &again); err != nil {
		t.Fatal(err)
	}
	if w.Code != http.StatusOK || again.Created || !again.Unchanged || again.ID != created.ID {
		t.Fatalf("idempotent put wrong: status=%d resp=%+v", w.Code, again)
	}
	if !bytes.Equal(headBefore, e.headBytes(t)) {
		t.Fatal("unchanged put advanced manage head")
	}

	req2 := map[string]any{
		"collectionId": "c1",
		"name":         "Get",
		"method":       "POST",
		"url":          req["url"],
		"folderPath":   []string{"asset-v1", "cms"},
		"bodyMode":     "json",
		"body":         req["body"],
	}
	w = e.do(t, http.MethodPut, "/api/manage/requests", req2)
	var second struct {
		ID      string `json:"id"`
		Created bool   `json:"created"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &second); err != nil {
		t.Fatal(err)
	}
	if !second.Created || second.ID == created.ID {
		t.Fatalf("same name in other folder collided: %+v", second)
	}
	if m = e.manifest(t); len(m.Requests) != 2 {
		t.Fatalf("requests = %d, want 2", len(m.Requests))
	}

	move := map[string]any{
		"id":           created.ID,
		"collectionId": "c1",
		"name":         "Get",
		"method":       "POST",
		"url":          req["url"],
		"folderPath":   []string{},
		"bodyMode":     "json",
		"body":         req["body"],
	}
	w = e.do(t, http.MethodPut, "/api/manage/requests", move)
	if w.Code != http.StatusOK {
		t.Fatalf("move status = %d body=%s", w.Code, w.Body.String())
	}
	m = e.manifest(t)
	for _, r := range m.Requests {
		if r.ID == created.ID && r.FolderPath != "" {
			t.Fatalf("root folderPath = %q, want empty", r.FolderPath)
		}
	}
	rawManifest, _ := json.Marshal(m)
	if bytes.Contains(rawManifest, []byte(`"folderPath":""`)) {
		t.Fatal("empty folderPath should be omitted from manifest")
	}

	w = e.do(t, http.MethodGet, "/api/manage/requests/"+created.ID, nil)
	if w.Code != http.StatusOK {
		t.Fatalf("payload get status = %d", w.Code)
	}
	var p requestPayload
	if err := json.Unmarshal(w.Body.Bytes(), &p); err != nil {
		t.Fatal(err)
	}
	if p.BodyMode != "json" || p.Body != `{"uid":"1"}` {
		t.Fatalf("payload get wrong: %+v", p)
	}
	if w = e.do(t, http.MethodGet, "/api/manage/requests/missing", nil); w.Code != http.StatusNotFound {
		t.Fatalf("missing payload status = %d, want 404", w.Code)
	}
}

func TestManageCollectionFolderDocsLifecycle(t *testing.T) {
	e := newManageTestEnv(t)
	body := map[string]any{
		"workspaceName": "guoguo",
		"name":          "asset",
		"description":   "集合说明",
		"folderDocs":    `{"asset-v1":"资产服务"}`,
	}
	w := e.do(t, http.MethodPut, "/api/manage/collections", body)
	if w.Code != http.StatusOK {
		t.Fatalf("create status = %d body=%s", w.Code, w.Body.String())
	}
	m := e.manifest(t)
	if len(m.Collections) != 1 || m.Collections[0].FolderDocs != `{"asset-v1":"资产服务"}` {
		t.Fatalf("stored folderDocs wrong: %+v", m.Collections)
	}
	raw, err := json.Marshal(m)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Contains(raw, []byte(`"folderDocs":"{\"asset-v1\":\"资产服务\"}"`)) {
		t.Fatalf("manifest missing folderDocs: %s", raw)
	}

	body["folderDocs"] = `{"asset-v1":"改后"}`
	if w = e.do(t, http.MethodPut, "/api/manage/collections", body); w.Code != http.StatusOK {
		t.Fatalf("update status = %d", w.Code)
	}
	m = e.manifest(t)
	if len(m.Collections) != 1 || m.Collections[0].FolderDocs != `{"asset-v1":"改后"}` {
		t.Fatalf("updated folderDocs wrong: %+v", m.Collections)
	}

	delete(body, "folderDocs")
	if w = e.do(t, http.MethodPut, "/api/manage/collections", body); w.Code != http.StatusOK {
		t.Fatalf("clear status = %d", w.Code)
	}
	m = e.manifest(t)
	if m.Collections[0].FolderDocs != "" {
		t.Fatalf("omitted folderDocs should clear, got %q", m.Collections[0].FolderDocs)
	}
	if raw, err = json.Marshal(m); err != nil {
		t.Fatal(err)
	}
	if bytes.Contains(raw, []byte(`"folderDocs"`)) {
		t.Fatalf("empty folderDocs should be omitted: %s", raw)
	}
}

func TestManageRequestFolderPathValidation(t *testing.T) {
	e := newManageTestEnv(t)
	cases := []struct {
		folderPath any
		want       string
	}{
		{"asset-v1", "folderPath must be a list"},
		{[]any{"a", ""}, "folderPath segments must be non-empty strings"},
		{[]any{1}, "folderPath segments must be non-empty strings"},
	}
	for _, c := range cases {
		body := map[string]any{"collectionId": "c1", "name": "Get", "folderPath": c.folderPath}
		w := e.do(t, http.MethodPut, "/api/manage/requests", body)
		if w.Code != http.StatusBadRequest || !bytes.Contains(w.Body.Bytes(), []byte(c.want)) {
			t.Fatalf("folderPath %v: status = %d body=%s, want 400 %s", c.folderPath, w.Code, w.Body.String(), c.want)
		}
	}
}

func TestManageUnchangedNormalizesStoredPayload(t *testing.T) {
	e := newManageTestEnv(t)
	req := map[string]any{
		"collectionId": "c1",
		"name":         "Get",
		"method":       "POST",
		"url":          "u",
		"folderPath":   []string{"a"},
		"bodyMode":     "json",
		"body":         "{}",
		"headers":      []map[string]any{{"key": "Content-Type", "value": "application/json"}},
	}
	w := e.do(t, http.MethodPut, "/api/manage/requests", req)
	var created struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &created); err != nil {
		t.Fatal(err)
	}

	ctx := context.Background()
	loose := map[string]json.RawMessage{
		"id":           json.RawMessage(`"` + created.ID + `"`),
		"collectionId": json.RawMessage(`"c1"`),
		"name":         json.RawMessage(`"Get"`),
		"method":       json.RawMessage(`"POST"`),
		"url":          json.RawMessage(`"u"`),
		"folderPath":   json.RawMessage(`"[ \"a\" ]"`),
		"createAt":     json.RawMessage(`1`),
		"updateAt":     json.RawMessage(`1`),
		"deviceId":     json.RawMessage(`"server"`),
		"deviceName":   json.RawMessage(`"manage-api"`),
		"headers":      json.RawMessage(`"[ { \"key\": \"Content-Type\", \"value\": \"application/json\", \"enabled\": true } ]"`),
		"params":       json.RawMessage(`"[]"`),
		"bodyMode":     json.RawMessage(`"json"`),
		"body":         json.RawMessage(`"{}"`),
		"description":  json.RawMessage(`""`),
		"examples":     json.RawMessage(`"[]"`),
	}
	rec := segRecord{
		Table: "request", ID: created.ID, UpdatedAt: 1, DeviceID: "server", Payload: loose,
	}
	raw, err := json.Marshal(map[string]any{"v": 2, "at": 1, "records": []segRecord{rec}})
	if err != nil {
		t.Fatal(err)
	}
	if err := e.st.putFile(ctx, syncFile{UserID: "u1", Path: segBaselineKey(manageDeviceID, 1), Content: raw, Etag: etagOf(raw), UpdateAt: nowMs()}); err != nil {
		t.Fatal(err)
	}
	head, err := json.Marshal(segHead{V: 2, LatestSeq: 1, BaselineSeq: 1})
	if err != nil {
		t.Fatal(err)
	}
	if err := e.st.putFile(ctx, syncFile{UserID: "u1", Path: segHeadKey(manageDeviceID), Content: head, Etag: etagOf(head), UpdateAt: nowMs()}); err != nil {
		t.Fatal(err)
	}

	req["headers"] = []map[string]any{{"key": "Content-Type", "value": "application/json", "enabled": true}}
	w = e.do(t, http.MethodPut, "/api/manage/requests", req)
	var again struct {
		ID        string `json:"id"`
		Unchanged bool   `json:"unchanged"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &again); err != nil {
		t.Fatal(err)
	}
	if w.Code != http.StatusOK || !again.Unchanged || again.ID != created.ID {
		t.Fatalf("normalized compare failed: status=%d resp=%+v", w.Code, again)
	}
}
