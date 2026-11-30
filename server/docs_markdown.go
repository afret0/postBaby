package main

import (
	_ "embed"
	"net/http"
)

//go:embed web/docs_markdown.js
var docsMarkdownJS string

func (s *apiServer) handleDocsMarkdownJS(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/javascript; charset=utf-8")
	w.Header().Set("Cache-Control", "public, max-age=300")
	_, _ = w.Write([]byte(docsMarkdownJS))
}