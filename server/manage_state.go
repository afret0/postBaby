package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"sort"
	"strings"
)

const manageDeviceID = "server-manage"
const manageSegRetentionMs = int64(90 * 24 * 60 * 60 * 1000)
const manageCompactIntervalMs = int64(24 * 60 * 60 * 1000)

type segRecord struct {
	Table     string                     `json:"table"`
	ID        string                     `json:"id"`
	Deleted   bool                       `json:"deleted"`
	UpdatedAt int64                      `json:"updatedAt"`
	DeviceID  string                     `json:"deviceId"`
	Payload   map[string]json.RawMessage `json:"payload"`
}

func (r segRecord) key() string { return r.Table + "/" + r.ID }

func (r segRecord) winsOver(other segRecord) bool {
	if r.UpdatedAt != other.UpdatedAt {
		return r.UpdatedAt > other.UpdatedAt
	}
	return r.DeviceID > other.DeviceID
}

type segHead struct {
	V           int   `json:"v"`
	LatestSeq   int64 `json:"latestSeq"`
	BaselineSeq int64 `json:"baselineSeq"`
	CompactAt   int64 `json:"compactAt"`
	HeadVer     int64 `json:"headVer"`
}

func segHeadKey(device string) string { return "devices/" + device + "/head.json" }

func segFileKey(device string, seq int64) string {
	return fmt.Sprintf("devices/%s/seg-%012d.jsonl", device, seq)
}

func segBaselineKey(device string, seq int64) string {
	return fmt.Sprintf("devices/%s/baseline-%012d.json", device, seq)
}

func (s *apiServer) putSync(ctx context.Context, userID, path string, raw []byte) error {
	return s.st.putFile(ctx, syncFile{
		UserID: userID, Path: path, Content: raw, Etag: etagOf(raw), UpdateAt: nowMs(),
	})
}

func (s *apiServer) readSegHead(ctx context.Context, userID, device string) (segHead, bool, error) {
	f, err := s.st.getFile(ctx, userID, segHeadKey(device))
	if errors.Is(err, errNotFound) {
		return segHead{}, false, nil
	}
	if err != nil {
		return segHead{}, false, err
	}
	var head segHead
	if err := json.Unmarshal(f.Content, &head); err != nil {
		return segHead{}, false, err
	}
	return head, true, nil
}

func (s *apiServer) deviceIDs(ctx context.Context, userID string) ([]string, error) {
	paths, err := s.st.listFilePaths(ctx, userID, "devices/")
	if err != nil {
		return nil, err
	}
	seen := map[string]bool{}
	out := []string{}
	for _, path := range paths {
		parts := strings.Split(path, "/")
		if len(parts) != 3 || parts[2] != "head.json" {
			continue
		}
		if !seen[parts[1]] {
			seen[parts[1]] = true
			out = append(out, parts[1])
		}
	}
	sort.Strings(out)
	return out, nil
}

func (s *apiServer) readDeviceRecords(ctx context.Context, userID, device string, head segHead) ([]segRecord, error) {
	out := []segRecord{}
	if head.BaselineSeq > 0 {
		f, err := s.st.getFile(ctx, userID, segBaselineKey(device, head.BaselineSeq))
		if err != nil {
			return nil, err
		}
		var body struct {
			Records []segRecord `json:"records"`
		}
		if err := json.Unmarshal(f.Content, &body); err != nil {
			return nil, err
		}
		out = append(out, body.Records...)
	}
	for seq := head.BaselineSeq + 1; seq <= head.LatestSeq; seq++ {
		f, err := s.st.getFile(ctx, userID, segFileKey(device, seq))
		if err != nil {
			return nil, err
		}
		for _, line := range strings.Split(string(f.Content), "\n") {
			if strings.TrimSpace(line) == "" {
				continue
			}
			var rec segRecord
			if err := json.Unmarshal([]byte(line), &rec); err != nil {
				return nil, err
			}
			out = append(out, rec)
		}
	}
	return out, nil
}

func payloadRaw(payload map[string]json.RawMessage) json.RawMessage {
	raw, err := json.Marshal(payload)
	if err != nil {
		return json.RawMessage("{}")
	}
	return raw
}

func payloadMap(raw json.RawMessage) map[string]json.RawMessage {
	out := map[string]json.RawMessage{}
	if len(raw) == 0 {
		return out
	}
	if err := json.Unmarshal(raw, &out); err != nil {
		return map[string]json.RawMessage{}
	}
	return out
}

func payloadString(payload map[string]json.RawMessage, key, fallback string) string {
	raw, ok := payload[key]
	if !ok {
		return fallback
	}
	var text string
	if err := json.Unmarshal(raw, &text); err == nil {
		return text
	}
	return string(raw)
}

func decodeKV(raw string) []kvItem {
	out := []kvItem{}
	if strings.TrimSpace(raw) == "" {
		return out
	}
	if err := json.Unmarshal([]byte(raw), &out); err != nil {
		return []kvItem{}
	}
	return out
}

func decodeExamples(raw string) []exampleItem {
	out := []exampleItem{}
	if strings.TrimSpace(raw) == "" {
		return out
	}
	if err := json.Unmarshal([]byte(raw), &out); err != nil {
		return []exampleItem{}
	}
	return out
}

func requestPayloadOf(payload map[string]json.RawMessage) requestPayload {
	return requestPayload{
		Headers:     normalizeKV(decodeKV(payloadString(payload, "headers", "[]"))),
		Params:      normalizeKV(decodeKV(payloadString(payload, "params", "[]"))),
		BodyMode:    payloadString(payload, "bodyMode", "none"),
		Body:        payloadString(payload, "body", ""),
		Description: payloadString(payload, "description", ""),
		Examples:    decodeExamples(payloadString(payload, "examples", "[]")),
	}
}

func (s *apiServer) loadManifest(r *http.Request) (*mManifest, error) {
	ctx := r.Context()
	userID := s.currentUser(r).ID
	ids, err := s.deviceIDs(ctx, userID)
	if err != nil {
		return nil, err
	}
	if len(ids) == 0 {
		return s.loadLegacyManifest(ctx, userID)
	}
	winners := map[string]segRecord{}
	for _, id := range ids {
		head, ok, err := s.readSegHead(ctx, userID, id)
		if err != nil {
			return nil, err
		}
		if !ok {
			continue
		}
		records, err := s.readDeviceRecords(ctx, userID, id, head)
		if err != nil {
			return nil, err
		}
		for _, rec := range records {
			prev, exists := winners[rec.key()]
			if !exists || prev.DeviceID == rec.DeviceID || rec.winsOver(prev) {
				winners[rec.key()] = rec
			}
		}
	}
	return manifestFromRecords(winners)
}

func (s *apiServer) loadLegacyManifest(ctx context.Context, userID string) (*mManifest, error) {
	m := &mManifest{Version: 1, Payloads: map[string]json.RawMessage{}}
	f, err := s.st.getFile(ctx, userID, "manifest.json")
	if errors.Is(err, errNotFound) {
		return m, nil
	}
	if err != nil {
		return nil, err
	}
	if err := json.Unmarshal(f.Content, m); err != nil {
		return nil, err
	}
	if m.Version == 0 {
		m.Version = 1
	}
	if m.Payloads == nil {
		m.Payloads = map[string]json.RawMessage{}
	}
	for _, req := range m.Requests {
		pf, err := s.st.getFile(ctx, userID, "requests/"+req.ID+".json")
		if err != nil {
			continue
		}
		m.Payloads[req.ID] = pf.Content
	}
	return m, nil
}

func manifestFromRecords(winners map[string]segRecord) (*mManifest, error) {
	keys := make([]string, 0, len(winners))
	for key := range winners {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	m := &mManifest{Version: 1, Payloads: map[string]json.RawMessage{}}
	for _, key := range keys {
		rec := winners[key]
		if rec.Deleted {
			m.Tombstones = append(m.Tombstones, mTombstone{
				ID: rec.ID, Kind: rec.Table, DeletedAt: rec.UpdatedAt, DeviceID: rec.DeviceID,
			})
			continue
		}
		raw := payloadRaw(rec.Payload)
		switch rec.Table {
		case "workspace":
			var ws mWorkspace
			if err := json.Unmarshal(raw, &ws); err != nil {
				return nil, err
			}
			m.Workspaces = append(m.Workspaces, ws)
		case "collection":
			var c mCollection
			if err := json.Unmarshal(raw, &c); err != nil {
				return nil, err
			}
			m.Collections = append(m.Collections, c)
		case "request":
			var req mRequest
			if err := json.Unmarshal(raw, &req); err != nil {
				return nil, err
			}
			m.Requests = append(m.Requests, req)
			payload, err := json.Marshal(requestPayloadOf(rec.Payload))
			if err != nil {
				return nil, err
			}
			m.Payloads[rec.ID] = payload
		case "environment":
			m.Environments = append(m.Environments, raw)
		case "globals":
			m.Globals = append(m.Globals, raw)
		}
	}
	return m, nil
}

type segRequestPayload struct {
	mRequest
	Headers     string `json:"headers"`
	Params      string `json:"params"`
	BodyMode    string `json:"bodyMode"`
	Body        string `json:"body"`
	Description string `json:"description"`
	Examples    string `json:"examples"`
}

func encodeStringField(raw json.RawMessage, fallback string) string {
	if len(raw) == 0 {
		return fallback
	}
	var text string
	if err := json.Unmarshal(raw, &text); err == nil {
		return text
	}
	return string(raw)
}

func ownRecords(m *mManifest, now int64) ([]segRecord, error) {
	out := []segRecord{}
	for _, ws := range m.Workspaces {
		if ws.DeviceID != "server" {
			continue
		}
		raw, err := json.Marshal(ws)
		if err != nil {
			return nil, err
		}
		out = append(out, segRecord{
			Table: "workspace", ID: ws.ID, UpdatedAt: ws.UpdateAt,
			DeviceID: ws.DeviceID, Payload: payloadMap(raw),
		})
	}
	for _, c := range m.Collections {
		if c.DeviceID != "server" {
			continue
		}
		raw, err := json.Marshal(c)
		if err != nil {
			return nil, err
		}
		out = append(out, segRecord{
			Table: "collection", ID: c.ID, UpdatedAt: c.UpdateAt,
			DeviceID: c.DeviceID, Payload: payloadMap(raw),
		})
	}
	for _, req := range m.Requests {
		if req.DeviceID != "server" {
			continue
		}
		var payload requestPayload
		if raw, ok := m.Payloads[req.ID]; ok {
			if err := json.Unmarshal(raw, &payload); err != nil {
				return nil, err
			}
		}
		payload.Headers = normalizeKV(payload.Headers)
		payload.Params = normalizeKV(payload.Params)
		if payload.BodyMode == "" {
			payload.BodyMode = "none"
		}
		if payload.Examples == nil {
			payload.Examples = []exampleItem{}
		}
		headers, err := json.Marshal(payload.Headers)
		if err != nil {
			return nil, err
		}
		params, err := json.Marshal(payload.Params)
		if err != nil {
			return nil, err
		}
		examples, err := json.Marshal(payload.Examples)
		if err != nil {
			return nil, err
		}
		raw, err := json.Marshal(segRequestPayload{
			mRequest: req,
			Headers:  string(headers), Params: string(params),
			BodyMode: payload.BodyMode, Body: payload.Body,
			Description: payload.Description, Examples: string(examples),
		})
		if err != nil {
			return nil, err
		}
		out = append(out, segRecord{
			Table: "request", ID: req.ID, UpdatedAt: req.UpdateAt,
			DeviceID: req.DeviceID, Payload: payloadMap(raw),
		})
	}
	for _, raw := range m.Environments {
		rec, err := ownVarsRecord(raw, "environment")
		if err != nil {
			return nil, err
		}
		if rec != nil {
			out = append(out, *rec)
		}
	}
	for _, raw := range m.Globals {
		rec, err := ownVarsRecord(raw, "globals")
		if err != nil {
			return nil, err
		}
		if rec != nil {
			out = append(out, *rec)
		}
	}
	for _, t := range m.Tombstones {
		if t.DeviceID != "server" || now-t.DeletedAt > manageSegRetentionMs {
			continue
		}
		out = append(out, segRecord{
			Table: t.Kind, ID: t.ID, Deleted: true, UpdatedAt: t.DeletedAt,
			DeviceID: t.DeviceID, Payload: map[string]json.RawMessage{},
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].key() < out[j].key() })
	return out, nil
}

func ownVarsRecord(raw json.RawMessage, table string) (*segRecord, error) {
	var probe struct {
		ID       string `json:"id"`
		UpdateAt int64  `json:"updateAt"`
		DeviceID string `json:"deviceId"`
	}
	if err := json.Unmarshal(raw, &probe); err != nil {
		return nil, err
	}
	if probe.DeviceID != "server" {
		return nil, nil
	}
	return &segRecord{
		Table: table, ID: probe.ID, UpdatedAt: probe.UpdateAt,
		DeviceID: probe.DeviceID, Payload: payloadMap(raw),
	}, nil
}

func changedRecords(prev, next []segRecord) []segRecord {
	byKey := map[string]segRecord{}
	for _, rec := range prev {
		byKey[rec.key()] = rec
	}
	out := []segRecord{}
	for _, rec := range next {
		old, ok := byKey[rec.key()]
		if ok && old.UpdatedAt == rec.UpdatedAt && old.Deleted == rec.Deleted &&
			bytes.Equal(payloadRaw(old.Payload), payloadRaw(rec.Payload)) {
			continue
		}
		out = append(out, rec)
	}
	return out
}

func (s *apiServer) saveManifest(r *http.Request, m *mManifest) error {
	ctx := r.Context()
	userID := s.currentUser(r).ID
	now := nowMs()
	m.UpdatedAt = now
	records, err := ownRecords(m, now)
	if err != nil {
		return err
	}
	head, ok, err := s.readSegHead(ctx, userID, manageDeviceID)
	if err != nil {
		return err
	}
	if !ok || head.BaselineSeq == 0 {
		if err := s.writeSegBaseline(ctx, userID, 1, records, now); err != nil {
			return err
		}
		return s.writeSegHead(ctx, userID, segHead{V: 2, LatestSeq: 1, BaselineSeq: 1, CompactAt: now})
	}
	prev, err := s.readDeviceRecords(ctx, userID, manageDeviceID, head)
	if err != nil {
		return err
	}
	if head.LatestSeq > head.BaselineSeq && now-head.CompactAt >= manageCompactIntervalMs {
		seq := head.LatestSeq + 1
		if err := s.writeSegBaseline(ctx, userID, seq, records, now); err != nil {
			return err
		}
		if err := s.writeSegHead(ctx, userID, segHead{
			V: 2, LatestSeq: seq, BaselineSeq: seq, CompactAt: now, HeadVer: head.HeadVer + 1,
		}); err != nil {
			return err
		}
		s.dropSegFiles(ctx, userID, head.BaselineSeq, head.LatestSeq)
		slog.Info("done, manage 段日志已压实", "seq", seq, "records", len(records))
		return nil
	}
	changed := changedRecords(prev, records)
	if len(changed) == 0 {
		return nil
	}
	seq := head.LatestSeq + 1
	if err := s.writeSegSegment(ctx, userID, seq, changed); err != nil {
		return err
	}
	return s.writeSegHead(ctx, userID, segHead{
		V: 2, LatestSeq: seq, BaselineSeq: head.BaselineSeq,
		CompactAt: head.CompactAt, HeadVer: head.HeadVer + 1,
	})
}

func (s *apiServer) writeSegHead(ctx context.Context, userID string, head segHead) error {
	raw, err := json.Marshal(head)
	if err != nil {
		return err
	}
	return s.putSync(ctx, userID, segHeadKey(manageDeviceID), raw)
}

func (s *apiServer) writeSegSegment(ctx context.Context, userID string, seq int64, records []segRecord) error {
	var buf bytes.Buffer
	for _, rec := range records {
		raw, err := json.Marshal(rec)
		if err != nil {
			return err
		}
		buf.Write(raw)
		buf.WriteByte('\n')
	}
	return s.putSync(ctx, userID, segFileKey(manageDeviceID, seq), buf.Bytes())
}

func (s *apiServer) writeSegBaseline(ctx context.Context, userID string, seq int64, records []segRecord, at int64) error {
	raw, err := json.Marshal(map[string]any{"v": 2, "at": at, "records": records})
	if err != nil {
		return err
	}
	return s.putSync(ctx, userID, segBaselineKey(manageDeviceID, seq), raw)
}

func (s *apiServer) dropSegFiles(ctx context.Context, userID string, baselineSeq, latestSeq int64) {
	if baselineSeq > 0 {
		if err := s.st.deleteFile(ctx, userID, segBaselineKey(manageDeviceID, baselineSeq)); err != nil {
			slog.Error("fail, 旧基线删除失败", "seq", baselineSeq, "err", err)
		}
	}
	for seq := baselineSeq + 1; seq <= latestSeq; seq++ {
		if err := s.st.deleteFile(ctx, userID, segFileKey(manageDeviceID, seq)); err != nil {
			slog.Error("fail, 旧段删除失败", "seq", seq, "err", err)
		}
	}
}
