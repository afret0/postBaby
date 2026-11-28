package main

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestNormalizeExamplesFillsDefaults(t *testing.T) {
	now := int64(1700000000000)
	out := normalizeExamples([]exampleItem{
		{Body: `{"code":1}`, Status: 200},
	}, "GetQuest", now)
	if len(out) != 1 {
		t.Fatalf("len = %d, want 1", len(out))
	}
	got := out[0]
	if got.ID == "" {
		t.Fatal("id not filled")
	}
	if got.Name != "GetQuest" {
		t.Fatalf("name = %q, want fallback GetQuest", got.Name)
	}
	if got.CreateAt != now || got.UpdateAt != now {
		t.Fatalf("timestamps = %d/%d, want %d", got.CreateAt, got.UpdateAt, now)
	}
	if got.Headers == nil {
		t.Fatal("headers nil, want empty slice")
	}
	raw, err := json.Marshal(got)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), `"headers":[]`) {
		t.Fatalf("headers marshals as %s, want []", raw)
	}
	if strings.Contains(string(raw), `"statusText"`) {
		t.Fatalf("empty statusText should be omitted: %s", raw)
	}
}

func TestNormalizeExamplesKeepsProvidedValues(t *testing.T) {
	now := int64(1700000000000)
	in := exampleItem{
		ID: "e1", Name: "模拟成功", Status: 200, StatusText: "OK",
		Headers:  []exampleHeader{{Key: "Content-Type", Value: "application/json"}},
		Body:     `{"code":1}`,
		CreateAt: 1, UpdateAt: 2,
	}
	out := normalizeExamples([]exampleItem{in}, "fallback", now)
	got := out[0]
	if got.ID != "e1" || got.Name != "模拟成功" || got.CreateAt != 1 || got.UpdateAt != 2 {
		t.Fatalf("provided values mutated: %+v", got)
	}
	if got.StatusText != "OK" || len(got.Headers) != 1 || got.Headers[0].Key != "Content-Type" {
		t.Fatalf("content mutated: %+v", got)
	}
}

func TestNormalizeExamplesNilBecomesEmptyList(t *testing.T) {
	out := normalizeExamples(nil, "x", 1)
	if out == nil || len(out) != 0 {
		t.Fatalf("out = %+v, want non-nil empty", out)
	}
	raw, err := json.Marshal(requestPayload{Examples: out})
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), `"examples":[]`) {
		t.Fatalf("payload examples = %s, want []", raw)
	}
}

func TestRequestPayloadExamplesRoundtrip(t *testing.T) {
	raw := `{"headers":[],"params":[],"bodyMode":"json","body":"{}","description":"","examples":[{"id":"e1","name":"n","status":200,"statusText":"OK","headers":[{"key":"X","value":"1"}],"body":"{\"ok\":true}","createAt":1,"updateAt":2}]}`
	var p requestPayload
	if err := json.Unmarshal([]byte(raw), &p); err != nil {
		t.Fatal(err)
	}
	if len(p.Examples) != 1 || p.Examples[0].Status != 200 || p.Examples[0].Body != `{"ok":true}` {
		t.Fatalf("decoded examples wrong: %+v", p.Examples)
	}
	var legacy requestPayload
	if err := json.Unmarshal([]byte(`{"headers":[],"params":[],"bodyMode":"none","body":"","description":""}`), &legacy); err != nil {
		t.Fatal(err)
	}
	if legacy.Examples != nil {
		t.Fatalf("legacy payload examples = %+v, want nil", legacy.Examples)
	}
}
