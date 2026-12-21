package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gorilla/websocket"
)

func newTestServer(t *testing.T) (*httptest.Server, *Store) {
	t.Helper()
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("OpenStore: %v", err)
	}
	t.Cleanup(func() { _ = store.Close() })

	assets, err := NewAssetStore(dir, TOSConfig{})
	if err != nil {
		t.Fatalf("NewAssetStore: %v", err)
	}
	hub := NewWSHub()
	srv := NewServer(store, assets, hub)
	ts := httptest.NewServer(srv.Routes())
	t.Cleanup(ts.Close)
	return ts, store
}

func doJSON(t *testing.T, method, url, token string, body any) (*http.Response, map[string]any) {
	t.Helper()
	var reader io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			t.Fatalf("marshal: %v", err)
		}
		reader = bytes.NewReader(raw)
	}
	req, err := http.NewRequest(method, url, reader)
	if err != nil {
		t.Fatalf("new req: %v", err)
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("do %s %s: %v", method, url, err)
	}
	defer func() { _ = resp.Body.Close() }()
	raw, _ := io.ReadAll(resp.Body)
	var out map[string]any
	_ = json.Unmarshal(raw, &out)
	return resp, out
}

func TestPairSyncMergeDeleteAndWS(t *testing.T) {
	ts, _ := newTestServer(t)

	// Device A creates space.
	resp, createRes := doJSON(t, "POST", ts.URL+"/v1/pair/create", "", map[string]any{
		"deviceId":   "ipad-a",
		"deviceName": "iPad",
	})
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("pair/create status=%d body=%v", resp.StatusCode, createRes)
	}
	tokenA := createRes["token"].(string)
	code := createRes["code"].(string)
	if len(code) != 6 {
		t.Fatalf("expected 6-digit code, got %q", code)
	}

	// Device B joins with code.
	resp, joinRes := doJSON(t, "POST", ts.URL+"/v1/pair/join", "", map[string]any{
		"code":       code,
		"deviceId":   "iphone-b",
		"deviceName": "iPhone",
	})
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("pair/join status=%d body=%v", resp.StatusCode, joinRes)
	}
	tokenB := joinRes["token"].(string)

	// Unauthorized request rejected.
	resp, _ = doJSON(t, "GET", ts.URL+"/v1/boards?since=0", "bad-token", nil)
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected 401, got %d", resp.StatusCode)
	}

	// Connect Device B WebSocket.
	wsURL := "ws" + strings.TrimPrefix(ts.URL, "http") + "/v1/ws"
	hdr := http.Header{}
	hdr.Set("Authorization", "Bearer "+tokenB)
	connB, _, err := websocket.DefaultDialer.Dial(wsURL, hdr)
	if err != nil {
		t.Fatalf("ws dial: %v", err)
	}
	defer func() { _ = connB.Close() }()

	// Device A pushes board with stroke s1 and sticky note i1.
	now := time.Now().UnixMilli()
	boardA := map[string]any{
		"schemaVersion": 2,
		"id":            "board-1",
		"title":         "Design",
		"paperStyle":    "dotGrid",
		"darkCanvas":    false,
		"updatedAt":     now,
		"createdAt":     now - 1000,
		"rev":           1,
		"deviceId":      "ipad-a",
		"strokes": []any{
			map[string]any{"id": "s1", "zIndex": 1, "createdAt": now - 100, "updatedAt": now},
		},
		"items": []any{
			map[string]any{"id": "i1", "kind": "stickyNote", "text": "v1", "zIndex": 2, "rev": 1, "createdAt": now - 100, "updatedAt": now},
		},
		"scenes": []any{
			map[string]any{"id": "sc1", "title": "Intro", "createdAt": now - 100, "updatedAt": now},
		},
	}
	resp, putA := doJSON(t, "PUT", ts.URL+"/v1/boards/board-1", tokenA, map[string]any{
		"baseRev": 0,
		"board":   boardA,
	})
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT board-1 status=%d body=%v", resp.StatusCode, putA)
	}

	// Device B receives WebSocket push notification.
	_ = connB.SetReadDeadline(time.Now().Add(3 * time.Second))
	var ev SyncEvent
	if err := connB.ReadJSON(&ev); err != nil {
		t.Fatalf("ws read: %v", err)
	}
	if ev.Type != "board_updated" || ev.BoardID != "board-1" {
		t.Fatalf("unexpected ws event: %+v", ev)
	}

	// Concurrent edit from Device B: deletes s1, updates i1 to v2, adds s2 and sc2.
	later := now + 500
	boardB := map[string]any{
		"schemaVersion": 2,
		"id":            "board-1",
		"title":         "Design v2",
		"paperStyle":    "grid",
		"darkCanvas":    true,
		"updatedAt":     later,
		"createdAt":     now - 1000,
		"rev":           1,
		"deviceId":      "iphone-b",
		"deletedIds": map[string]any{
			"s1": later,
		},
		"strokes": []any{
			map[string]any{"id": "s2", "zIndex": 3, "createdAt": later, "updatedAt": later},
		},
		"items": []any{
			map[string]any{"id": "i1", "kind": "stickyNote", "text": "v2", "zIndex": 2, "rev": 2, "createdAt": now - 100, "updatedAt": later},
		},
		"scenes": []any{
			map[string]any{"id": "sc2", "title": "Details", "createdAt": later, "updatedAt": later},
		},
	}
	resp, putB := doJSON(t, "PUT", ts.URL+"/v1/boards/board-1", tokenB, map[string]any{
		"baseRev": 1,
		"board":   boardB,
	})
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT boardB status=%d body=%v", resp.StatusCode, putB)
	}
	merged := putB["board"].(map[string]any)
	strokes := merged["strokes"].([]any)
	if len(strokes) != 1 || strokes[0].(map[string]any)["id"] != "s2" {
		t.Fatalf("expected only s2 after tombstone merge, got %v", strokes)
	}
	items := merged["items"].([]any)
	if len(items) != 1 || items[0].(map[string]any)["text"] != "v2" {
		t.Fatalf("expected i1=v2 after LWW merge, got %v", items)
	}
	scenes := merged["scenes"].([]any)
	if len(scenes) != 2 {
		t.Fatalf("expected 2 merged scenes, got %v", scenes)
	}

	// Revive s1 with newer timestamp.
	revive := later + 500
	boardRevive := map[string]any{
		"schemaVersion": 2,
		"id":            "board-1",
		"title":         "Design v2",
		"updatedAt":     revive,
		"rev":           3,
		"deviceId":      "ipad-a",
		"strokes": []any{
			map[string]any{"id": "s1", "zIndex": 1, "createdAt": now - 100, "updatedAt": revive},
		},
	}
	resp, putR := doJSON(t, "PUT", ts.URL+"/v1/boards/board-1", tokenA, map[string]any{
		"baseRev": 2,
		"board":   boardRevive,
	})
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT revive failed: %d", resp.StatusCode)
	}
	rStrokes := putR["board"].(map[string]any)["strokes"].([]any)
	if len(rStrokes) != 2 {
		t.Fatalf("expected s1 revived + s2 kept (2 strokes), got %v", rStrokes)
	}

	// Delete board and verify incremental pull reports deletedBoardIds.
	cursorBeforeDel := int64(putR["cursor"].(float64))
	resp, delRes := doJSON(t, "DELETE", ts.URL+"/v1/boards/board-1", tokenA, nil)
	if resp.StatusCode != http.StatusOK || delRes["deleted"] != true {
		t.Fatalf("DELETE failed: %d %v", resp.StatusCode, delRes)
	}
	resp, pullRes := doJSON(t, "GET", ts.URL+"/v1/boards?since="+itoa(cursorBeforeDel), tokenB, nil)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET boards failed: %d", resp.StatusCode)
	}
	dels := pullRes["deletedBoardIds"].([]any)
	if len(dels) != 1 || dels[0] != "board-1" {
		t.Fatalf("expected deletedBoardIds=[board-1], got %v", dels)
	}
}

func TestAssetCASDedupAndDownload(t *testing.T) {
	ts, _ := newTestServer(t)
	_, createRes := doJSON(t, "POST", ts.URL+"/v1/pair/create", "", map[string]any{"deviceId": "d1"})
	token := createRes["token"].(string)

	payload := []byte("fake-png-bytes-123456")
	sum := sha256.Sum256(payload)
	hash := hex.EncodeToString(sum[:])

	// First presign reports exists=false.
	resp, p1 := doJSON(t, "POST", ts.URL+"/v1/assets/presign", token, map[string]any{
		"assetHash": hash,
		"ext":       "png",
		"size":      len(payload),
	})
	if resp.StatusCode != http.StatusOK || p1["exists"] != false {
		t.Fatalf("expected exists=false, got %d %v", resp.StatusCode, p1)
	}
	uploadURL := ts.URL + "/" + strings.TrimPrefix(p1["uploadUrl"].(string), "/")
	req, _ := http.NewRequest("PUT", uploadURL, bytes.NewReader(payload))
	req.Header.Set("Authorization", "Bearer "+token)
	upResp, err := http.DefaultClient.Do(req)
	if err != nil || upResp.StatusCode != http.StatusOK {
		t.Fatalf("blob upload failed: err=%v status=%v", err, upResp)
	}
	_ = upResp.Body.Close()

	// Second presign reports exists=true (CAS dedup).
	resp, p2 := doJSON(t, "POST", ts.URL+"/v1/assets/presign", token, map[string]any{
		"assetHash": hash,
		"ext":       "png",
		"size":      len(payload),
	})
	if resp.StatusCode != http.StatusOK || p2["exists"] != true {
		t.Fatalf("expected exists=true dedup, got %d %v", resp.StatusCode, p2)
	}

	// Download matches original bytes.
	resp, dl := doJSON(t, "GET", ts.URL+"/v1/assets/"+hash+"?ext=png", token, nil)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("asset download presign failed: %d %v", resp.StatusCode, dl)
	}
	dlURL := ts.URL + "/" + strings.TrimPrefix(dl["downloadUrl"].(string), "/")
	dReq, _ := http.NewRequest("GET", dlURL, nil)
	dReq.Header.Set("Authorization", "Bearer "+token)
	dResp, err := http.DefaultClient.Do(dReq)
	if err != nil || dResp.StatusCode != http.StatusOK {
		t.Fatalf("blob download failed: err=%v", err)
	}
	defer func() { _ = dResp.Body.Close() }()
	got, _ := io.ReadAll(dResp.Body)
	if !bytes.Equal(got, payload) {
		t.Fatalf("blob mismatch: got %q want %q", got, payload)
	}
}

func TestRateLimiterBlocksBurst(t *testing.T) {
	l := newIPRateLimiter(2, time.Minute, 2)
	if !l.Allow("1.2.3.4") || !l.Allow("1.2.3.4") {
		t.Fatalf("first two requests should pass")
	}
	if l.Allow("1.2.3.4") {
		t.Fatalf("third burst request should be rate-limited")
	}
}

func itoa(v int64) string {
	raw, _ := json.Marshal(v)
	return string(raw)
}
