package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
)

func TestManageConcurrentRequestsKeepAll(t *testing.T) {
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

	var wg sync.WaitGroup
	for i := 0; i < 12; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			payload, _ := json.Marshal(map[string]any{
				"collectionId": "c1",
				"name":         fmt.Sprintf("req-%d", i),
				"method":       "GET",
				"url":          "https://example.com",
			})
			r := httptest.NewRequest(http.MethodPut, "/api/manage/requests", bytes.NewReader(payload))
			r.Header.Set("Authorization", "Bearer tok")
			w := httptest.NewRecorder()
			mux.ServeHTTP(w, r)
			if w.Code != http.StatusOK {
				t.Errorf("req-%d status = %d body=%s", i, w.Code, w.Body.String())
			}
		}(i)
	}
	wg.Wait()

	r := httptest.NewRequest(http.MethodGet, "/api/manage/tree", nil)
	r.Header.Set("Authorization", "Bearer tok")
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, r)
	if rec.Code != http.StatusOK {
		t.Fatalf("tree status = %d body=%s", rec.Code, rec.Body.String())
	}
	var m mManifest
	if err := json.Unmarshal(rec.Body.Bytes(), &m); err != nil {
		t.Fatal(err)
	}
	if len(m.Requests) != 12 {
		t.Fatalf("requests = %d, want 12 (lost updates)", len(m.Requests))
	}
}
