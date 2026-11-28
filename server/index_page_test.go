package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestIndexAcceptNegotiation(t *testing.T) {
	s := &apiServer{}
	cases := []struct {
		name     string
		accept   string
		wantHTML bool
	}{
		{"browser", "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", true},
		{"curl_default", "*/*", false},
		{"empty", "", false},
		{"json_client", "application/json", false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			r := httptest.NewRequest(http.MethodGet, "/", nil)
			if tc.accept != "" {
				r.Header.Set("Accept", tc.accept)
			}
			w := httptest.NewRecorder()
			s.handleIndex(w, r)
			if w.Code != http.StatusOK {
				t.Fatalf("status = %d, want 200", w.Code)
			}
			ct := w.Header().Get("Content-Type")
			body := w.Body.String()
			if tc.wantHTML {
				if !strings.HasPrefix(ct, "text/html") || !strings.Contains(body, "postBaby") {
					t.Fatalf("want html page, got ct=%s body=%.60s", ct, body)
				}
				return
			}
			if !strings.HasPrefix(ct, "application/json") || !strings.Contains(body, `"name":"postbaby-server"`) {
				t.Fatalf("want legacy json, got ct=%s body=%.60s", ct, body)
			}
		})
	}
}

func TestLogoServed(t *testing.T) {
	s := &apiServer{}
	w := httptest.NewRecorder()
	s.handleLogo(w, httptest.NewRequest(http.MethodGet, "/logo.png", nil))
	if w.Code != http.StatusOK || w.Header().Get("Content-Type") != "image/png" {
		t.Fatalf("logo: status=%d ct=%s", w.Code, w.Header().Get("Content-Type"))
	}
	if w.Body.Len() != len(logoPNG) || w.Body.Len() == 0 {
		t.Fatalf("logo bytes = %d, embedded = %d", w.Body.Len(), len(logoPNG))
	}
}
