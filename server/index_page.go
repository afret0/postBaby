package main

import (
	_ "embed"
	"net/http"
)

//go:embed web/index.html
var indexHTML string

//go:embed web/logo.png
var logoPNG []byte

func (s *apiServer) serveIndexPage(w http.ResponseWriter) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	_, _ = w.Write([]byte(indexHTML))
}

func (s *apiServer) handleLogo(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "image/png")
	w.Header().Set("Cache-Control", "public, max-age=86400")
	_, _ = w.Write(logoPNG)
}
