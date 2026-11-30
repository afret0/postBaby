package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestDocsMarkdownAssetServed(t *testing.T) {
	_, mux := newDocsTestServer(t)
	r := httptest.NewRequest(http.MethodGet, "/assets/docs_markdown.js", nil)
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, r)
	if w.Code != http.StatusOK {
		t.Fatalf("status = %d", w.Code)
	}
	if ct := w.Header().Get("Content-Type"); !strings.Contains(ct, "javascript") {
		t.Fatalf("content-type = %s", ct)
	}
	if !strings.Contains(w.Body.String(), "marked v") {
		t.Fatal("embedded markdown renderer missing")
	}
}