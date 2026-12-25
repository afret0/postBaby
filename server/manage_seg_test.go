package main

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"testing"
)

func (e *manageTestEnv) manageHead(t *testing.T) segHead {
	t.Helper()
	f, err := e.st.getFile(context.Background(), "u1", segHeadKey(manageDeviceID))
	if err != nil {
		t.Fatal(err)
	}
	var head segHead
	if err := json.Unmarshal(f.Content, &head); err != nil {
		t.Fatal(err)
	}
	return head
}

func (e *manageTestEnv) segRecords(t *testing.T, seq int64) []segRecord {
	t.Helper()
	f, err := e.st.getFile(context.Background(), "u1", segFileKey(manageDeviceID, seq))
	if err != nil {
		t.Fatal(err)
	}
	out := []segRecord{}
	for _, line := range strings.Split(strings.TrimSpace(string(f.Content)), "\n") {
		var rec segRecord
		if err := json.Unmarshal([]byte(line), &rec); err != nil {
			t.Fatal(err)
		}
		out = append(out, rec)
	}
	return out
}

func TestManageWritesSegDevice(t *testing.T) {
	e := newManageTestEnv(t)
	ws := e.do(t, http.MethodPut, "/api/manage/workspaces", map[string]any{"name": "guoguo"})
	if ws.Code != http.StatusOK {
		t.Fatalf("workspace status = %d body=%s", ws.Code, ws.Body.String())
	}
	head := e.manageHead(t)
	if head.LatestSeq != 1 || head.BaselineSeq != 1 {
		t.Fatalf("first write head = %+v", head)
	}
	if _, err := e.st.getFile(context.Background(), "u1", "manifest.json"); err == nil {
		t.Fatal("manage write still produced legacy manifest")
	}

	w := e.do(t, http.MethodPut, "/api/manage/requests", map[string]any{
		"workspaceName":  "guoguo",
		"collectionName": "asset",
		"name":           "Get",
		"method":         "POST",
		"url":            "u",
		"bodyMode":       "json",
		"body":           `{"uid":"1"}`,
		"headers":        []map[string]any{{"key": "Content-Type", "value": "application/json"}},
	})
	if w.Code != http.StatusOK {
		t.Fatalf("request status = %d body=%s", w.Code, w.Body.String())
	}
	var created struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &created); err != nil {
		t.Fatal(err)
	}
	head = e.manageHead(t)
	if head.LatestSeq != 2 || head.BaselineSeq != 1 {
		t.Fatalf("append head = %+v", head)
	}
	records := e.segRecords(t, 2)
	var reqRecord *segRecord
	for i := range records {
		if records[i].Table == "request" {
			reqRecord = &records[i]
		}
	}
	if reqRecord == nil {
		t.Fatalf("seg missing request record: %+v", records)
	}
	var headers string
	if err := json.Unmarshal(reqRecord.Payload["headers"], &headers); err != nil {
		t.Fatalf("headers must be inline json string: %s", reqRecord.Payload["headers"])
	}
	if _, err := e.st.getFile(context.Background(), "u1", "requests/"+created.ID+".json"); err == nil {
		t.Fatal("manage write still produced legacy request payload file")
	}

	before := e.headBytes(t)
	w = e.do(t, http.MethodPut, "/api/manage/requests", map[string]any{
		"id":             created.ID,
		"workspaceName":  "guoguo",
		"collectionName": "asset",
		"name":           "Get",
		"method":         "POST",
		"url":            "u",
		"bodyMode":       "json",
		"body":           `{"uid":"1"}`,
		"headers":        []map[string]any{{"key": "Content-Type", "value": "application/json"}},
	})
	if w.Code != http.StatusOK {
		t.Fatalf("unchanged status = %d", w.Code)
	}
	if string(before) != string(e.headBytes(t)) {
		t.Fatal("unchanged put advanced head")
	}

	w = e.do(t, http.MethodDelete, "/api/manage/records", map[string]any{"kind": "request", "id": created.ID})
	if w.Code != http.StatusOK {
		t.Fatalf("delete status = %d body=%s", w.Code, w.Body.String())
	}
	head = e.manageHead(t)
	deleted := false
	for _, rec := range e.segRecords(t, head.LatestSeq) {
		if rec.Table == "request" && rec.ID == created.ID && rec.Deleted {
			deleted = true
		}
	}
	if !deleted {
		t.Fatal("delete did not append tombstone record")
	}
	if w = e.do(t, http.MethodGet, "/api/manage/requests/"+created.ID, nil); w.Code != http.StatusNotFound {
		t.Fatalf("deleted payload status = %d, want 404", w.Code)
	}
}

func TestManageCompactsAfterInterval(t *testing.T) {
	e := newManageTestEnv(t)
	e.do(t, http.MethodPut, "/api/manage/workspaces", map[string]any{"name": "w1"})
	e.do(t, http.MethodPut, "/api/manage/requests", map[string]any{
		"workspaceName": "w1", "collectionName": "c1", "name": "r1", "url": "u",
	})
	head := e.manageHead(t)
	if head.LatestSeq <= head.BaselineSeq {
		t.Fatalf("expected appended seg before compaction: %+v", head)
	}
	ctx := context.Background()
	stale := segHead{V: 2, LatestSeq: head.LatestSeq, BaselineSeq: head.BaselineSeq, CompactAt: nowMs() - manageCompactIntervalMs - 1}
	raw, err := json.Marshal(stale)
	if err != nil {
		t.Fatal(err)
	}
	if err := e.st.putFile(ctx, syncFile{UserID: "u1", Path: segHeadKey(manageDeviceID), Content: raw, Etag: etagOf(raw), UpdateAt: nowMs()}); err != nil {
		t.Fatal(err)
	}
	e.do(t, http.MethodPut, "/api/manage/workspaces", map[string]any{"name": "w2"})
	after := e.manageHead(t)
	if after.BaselineSeq != after.LatestSeq || after.LatestSeq != head.LatestSeq+1 {
		t.Fatalf("compacted head = %+v", after)
	}
	for seq := head.BaselineSeq + 1; seq <= head.LatestSeq; seq++ {
		if _, err := e.st.getFile(ctx, "u1", segFileKey(manageDeviceID, seq)); err == nil {
			t.Fatalf("seg %d survived compaction", seq)
		}
	}
	if _, err := e.st.getFile(ctx, "u1", segBaselineKey(manageDeviceID, head.BaselineSeq)); err == nil {
		t.Fatal("old baseline survived compaction")
	}
	m := e.manifest(t)
	if len(m.Workspaces) != 2 || len(m.Requests) != 1 {
		t.Fatalf("state after compaction wrong: %+v", m)
	}
}

func TestManageMergesClientDeviceRecords(t *testing.T) {
	e := newManageTestEnv(t)
	ctx := context.Background()
	clientRec := segRecord{
		Table: "workspace", ID: "ws-client", UpdatedAt: 10, DeviceID: "mac-a",
		Payload: payloadMap(json.RawMessage(`{"id":"ws-client","name":"guoguo","createAt":10,"updateAt":10,"deviceId":"mac-a","deviceName":"mac"}`)),
	}
	raw, err := json.Marshal(map[string]any{"v": 2, "at": 10, "records": []segRecord{clientRec}})
	if err != nil {
		t.Fatal(err)
	}
	if err := e.st.putFile(ctx, syncFile{UserID: "u1", Path: segBaselineKey("mac-a", 1), Content: raw, Etag: etagOf(raw), UpdateAt: nowMs()}); err != nil {
		t.Fatal(err)
	}
	head, err := json.Marshal(segHead{V: 2, LatestSeq: 1, BaselineSeq: 1})
	if err != nil {
		t.Fatal(err)
	}
	if err := e.st.putFile(ctx, syncFile{UserID: "u1", Path: segHeadKey("mac-a"), Content: head, Etag: etagOf(head), UpdateAt: nowMs()}); err != nil {
		t.Fatal(err)
	}

	w := e.do(t, http.MethodPut, "/api/manage/requests", map[string]any{
		"workspaceName": "guoguo", "collectionName": "asset", "name": "Get", "url": "u",
	})
	if w.Code != http.StatusOK {
		t.Fatalf("request status = %d body=%s", w.Code, w.Body.String())
	}
	m := e.manifest(t)
	if len(m.Workspaces) != 1 || m.Workspaces[0].ID != "ws-client" {
		t.Fatalf("client workspace not reused: %+v", m.Workspaces)
	}
	f, err := e.st.getFile(ctx, "u1", segBaselineKey(manageDeviceID, 1))
	if err != nil {
		t.Fatal(err)
	}
	var body struct {
		Records []segRecord `json:"records"`
	}
	if err := json.Unmarshal(f.Content, &body); err != nil {
		t.Fatal(err)
	}
	for _, rec := range body.Records {
		if rec.DeviceID != "server" {
			t.Fatalf("manage baseline holds foreign record: %+v", rec)
		}
	}
}
