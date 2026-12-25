package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

func (e *manageTestEnv) raw(t *testing.T, method, path string, body []byte) *httptest.ResponseRecorder {
	t.Helper()
	r := httptest.NewRequest(method, path, bytes.NewReader(body))
	r.Header.Set("Authorization", "Bearer tok")
	w := httptest.NewRecorder()
	e.mux.ServeHTTP(w, r)
	return w
}

func (e *manageTestEnv) keys(t *testing.T, prefix string) []string {
	t.Helper()
	w := e.raw(t, http.MethodGet, "/api/sync/list?prefix="+url.QueryEscape(prefix), nil)
	if w.Code != http.StatusOK {
		t.Fatalf("list %s: %d %s", prefix, w.Code, w.Body.String())
	}
	var out struct {
		Keys []string `json:"keys"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	return out.Keys
}

func TestSyncSegFileLifecycle(t *testing.T) {
	e := newManageTestEnv(t)
	head := []byte(`{"deviceId":"d1","latestSeq":2,"baselineSeq":1}`)
	seg := []byte("{\"id\":\"r1\",\"kind\":\"request\"}\n{\"id\":\"r2\",\"kind\":\"request\"}\n")
	baseline := []byte(`{"seq":1,"records":[]}`)
	for path, body := range map[string][]byte{
		"devices/d1/head.json":       head,
		"devices/d1/seg-2.jsonl":     seg,
		"devices/d1/baseline-1.json": baseline,
		"devices/d2/head.json":       head,
	} {
		w := e.raw(t, http.MethodPut, "/api/sync/file?path="+url.QueryEscape(path), body)
		if w.Code != http.StatusOK {
			t.Fatalf("put %s: %d %s", path, w.Code, w.Body.String())
		}
	}

	w := e.raw(t, http.MethodGet, "/api/sync/file?path="+url.QueryEscape("devices/d1/seg-2.jsonl"), nil)
	if w.Code != http.StatusOK {
		t.Fatalf("get seg: %d", w.Code)
	}
	if ct := w.Header().Get("Content-Type"); !strings.Contains(ct, "application/x-ndjson") {
		t.Fatalf("seg content type: %s", ct)
	}
	if !bytes.Equal(w.Body.Bytes(), seg) {
		t.Fatalf("seg body: %s", w.Body.String())
	}
	etag := w.Header().Get("ETag")
	r := httptest.NewRequest(http.MethodGet, "/api/sync/file?path="+url.QueryEscape("devices/d1/seg-2.jsonl"), nil)
	r.Header.Set("Authorization", "Bearer tok")
	r.Header.Set("If-None-Match", etag)
	rec := httptest.NewRecorder()
	e.mux.ServeHTTP(rec, r)
	if rec.Code != http.StatusNotModified {
		t.Fatalf("if-none-match: %d", rec.Code)
	}

	w = e.raw(t, http.MethodGet, "/api/sync/file?path="+url.QueryEscape("devices/d1/head.json"), nil)
	if ct := w.Header().Get("Content-Type"); !strings.Contains(ct, "application/json") {
		t.Fatalf("head content type: %s", ct)
	}

	all := e.keys(t, "devices/")
	if len(all) != 4 {
		t.Fatalf("devices/ keys: %v", all)
	}
	one := e.keys(t, "devices/d1/")
	if len(one) != 3 {
		t.Fatalf("devices/d1/ keys: %v", one)
	}
	for _, k := range one {
		if !strings.HasPrefix(k, "devices/d1/") {
			t.Fatalf("prefix leak: %s", k)
		}
	}

	w = e.raw(t, http.MethodDelete, "/api/sync/file?path="+url.QueryEscape("devices/d1/seg-2.jsonl"), nil)
	if w.Code != http.StatusOK {
		t.Fatalf("delete seg: %d", w.Code)
	}
	if got := len(e.keys(t, "devices/d1/")); got != 2 {
		t.Fatalf("after delete: %d", got)
	}
	w = e.raw(t, http.MethodGet, "/api/sync/file?path="+url.QueryEscape("devices/d1/seg-2.jsonl"), nil)
	if w.Code != http.StatusNotFound {
		t.Fatalf("get deleted: %d", w.Code)
	}
}

func TestSyncSegRejectsBadPathBodyPrefix(t *testing.T) {
	e := newManageTestEnv(t)
	for _, path := range []string{
		"devices/d1/../../etc/passwd",
		"/devices/d1/head.json",
		"devices/d1/head.txt",
		"devices/d1/seg-x.jsonl",
		"devices/d1/seg-1.json",
		"devices/d1/baseline-x.json",
		"devices/d1/nested/head.json",
		"devices/bad id/head.json",
		"devices//head.json",
		"other/d1/head.json",
	} {
		w := e.raw(t, http.MethodPut, "/api/sync/file?path="+url.QueryEscape(path), []byte(`{}`))
		if w.Code != http.StatusBadRequest {
			t.Fatalf("path %s accepted: %d", path, w.Code)
		}
	}
	for _, body := range []string{
		"{\"id\":\"r1\"}\nnot json\n",
		"{\"id\":}\n",
	} {
		w := e.raw(t, http.MethodPut, "/api/sync/file?path="+url.QueryEscape("devices/d1/seg-1.jsonl"), []byte(body))
		if w.Code != http.StatusBadRequest {
			t.Fatalf("bad jsonl accepted: %d %s", w.Code, body)
		}
	}
	w := e.raw(t, http.MethodPut, "/api/sync/file?path="+url.QueryEscape("devices/d1/head.json"), []byte(`{`))
	if w.Code != http.StatusBadRequest {
		t.Fatalf("bad json accepted: %d", w.Code)
	}
	for _, prefix := range []string{"devices", "devices/d1", "foo/", "devices/../"} {
		w := e.raw(t, http.MethodGet, "/api/sync/list?prefix="+url.QueryEscape(prefix), nil)
		if w.Code != http.StatusBadRequest {
			t.Fatalf("prefix %s accepted: %d", prefix, w.Code)
		}
	}
}
