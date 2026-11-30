package main

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"go.mongodb.org/mongo-driver/bson"
)

func newDocsTestServer(t *testing.T) (*sqlStore, *http.ServeMux) {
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
	return st, mux
}

func publishDocForTest(t *testing.T, mux *http.ServeMux, extra map[string]any) string {
	t.Helper()
	body := map[string]any{"name": "Doc", "collection": json.RawMessage(`{"info":{"name":"Doc"},"item":[]}`)}
	for k, v := range extra {
		body[k] = v
	}
	payload, err := json.Marshal(body)
	if err != nil {
		t.Fatal(err)
	}
	r := httptest.NewRequest(http.MethodPost, "/api/docs", bytes.NewReader(payload))
	r.Header.Set("Authorization", "Bearer tok")
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, r)
	if w.Code != http.StatusOK {
		t.Fatalf("publish status = %d body=%s", w.Code, w.Body.String())
	}
	var out struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	return out.ID
}

func viewDocForTest(t *testing.T, mux *http.ServeMux, id string) map[string]any {
	t.Helper()
	r := httptest.NewRequest(http.MethodGet, "/api/docs/"+id+"/view", nil)
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, r)
	if w.Code != http.StatusOK {
		t.Fatalf("view status = %d body=%s", w.Code, w.Body.String())
	}
	var view map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &view); err != nil {
		t.Fatal(err)
	}
	return view
}

func TestPublishRefreshHoursDefaultAndChoices(t *testing.T) {
	st, mux := newDocsTestServer(t)
	ctx := context.Background()

	id := publishDocForTest(t, mux, nil)
	if view := viewDocForTest(t, mux, id); view["refreshHours"] != float64(3) {
		t.Fatalf("default refreshHours = %+v, want 3", view["refreshHours"])
	}
	d, err := st.getDoc(ctx, id)
	if err != nil {
		t.Fatal(err)
	}
	if d.RefreshHours != 3 {
		t.Fatalf("stored refreshHours = %d, want 3", d.RefreshHours)
	}

	id2 := publishDocForTest(t, mux, map[string]any{"refreshHours": 0})
	if view := viewDocForTest(t, mux, id2); view["refreshHours"] != float64(0) {
		t.Fatalf("explicit off refreshHours = %+v, want 0", view["refreshHours"])
	}

	id3 := publishDocForTest(t, mux, map[string]any{"refreshHours": 24})
	if view := viewDocForTest(t, mux, id3); view["refreshHours"] != float64(24) {
		t.Fatalf("refreshHours = %+v, want 24", view["refreshHours"])
	}

	payload, _ := json.Marshal(map[string]any{
		"name": "Doc", "collection": json.RawMessage(`{}`), "refreshHours": 5,
	})
	r := httptest.NewRequest(http.MethodPost, "/api/docs", bytes.NewReader(payload))
	r.Header.Set("Authorization", "Bearer tok")
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, r)
	if w.Code != http.StatusBadRequest {
		t.Fatalf("invalid refreshHours status = %d, want 400", w.Code)
	}
}

func TestPublishRefreshHoursUpdatePersists(t *testing.T) {
	st, mux := newDocsTestServer(t)
	id := publishDocForTest(t, mux, nil)
	publishDocForTest(t, mux, map[string]any{"id": id, "refreshHours": 12})
	d, err := st.getDoc(context.Background(), id)
	if err != nil {
		t.Fatal(err)
	}
	if d.RefreshHours != 12 {
		t.Fatalf("updated refreshHours = %d, want 12", d.RefreshHours)
	}
	if view := viewDocForTest(t, mux, id); view["refreshHours"] != float64(12) {
		t.Fatalf("view refreshHours = %+v, want 12", view["refreshHours"])
	}
}

func TestLockedViewAndUnlockCarryRefreshHours(t *testing.T) {
	_, mux := newDocsTestServer(t)
	id := publishDocForTest(t, mux, map[string]any{"password": "secret", "refreshHours": 6})

	view := viewDocForTest(t, mux, id)
	if view["locked"] != true {
		t.Fatalf("locked = %+v, want true", view["locked"])
	}
	if view["refreshHours"] != float64(6) {
		t.Fatalf("locked view refreshHours = %+v, want 6", view["refreshHours"])
	}

	r := httptest.NewRequest(http.MethodPost, "/api/docs/"+id+"/unlock", strings.NewReader(`{"password":"secret"}`))
	r.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, r)
	if w.Code != http.StatusOK {
		t.Fatalf("unlock status = %d body=%s", w.Code, w.Body.String())
	}
	var unlocked map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &unlocked); err != nil {
		t.Fatal(err)
	}
	if unlocked["refreshHours"] != float64(6) {
		t.Fatalf("unlock refreshHours = %+v, want 6", unlocked["refreshHours"])
	}
}

func TestMongoLegacyDocMissingRefreshHours(t *testing.T) {
	var d publishDoc
	if err := bson.Unmarshal([]byte{5, 0, 0, 0, 0}, &d); err != nil {
		t.Fatal(err)
	}
	if d.RefreshHours != 0 {
		t.Fatalf("missing field decodes to %d, want 0", d.RefreshHours)
	}
	if got := storedRefreshHours(d.RefreshHours); got != defaultDocRefreshHours {
		t.Fatalf("legacy normalize = %d, want %d", got, defaultDocRefreshHours)
	}
}

func TestNormalizeRefreshHours(t *testing.T) {
	for _, c := range docRefreshChoices {
		if got := normalizeRefreshHours(c); got != c {
			t.Fatalf("normalize(%d) = %d, want identity", c, got)
		}
	}
	for _, bad := range []int{-1, 2, 5, 100} {
		if got := normalizeRefreshHours(bad); got != defaultDocRefreshHours {
			t.Fatalf("normalize(%d) = %d, want %d", bad, got, defaultDocRefreshHours)
		}
	}
}
