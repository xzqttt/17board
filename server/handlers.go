package main

import (
	"encoding/json"
	"errors"
	"io"
	"log"
	"net"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/gorilla/websocket"
)

const maxBoardBodyBytes = 20 * 1024 * 1024 // 20 MiB

var (
	boardIDPattern = regexp.MustCompile(`^[a-zA-Z0-9_-]{1,128}$`)
	pairCodeRegex  = regexp.MustCompile(`^[0-9]{6}$`)
	wsUpgrader     = websocket.Upgrader{
		ReadBufferSize:  4096,
		WriteBufferSize: 4096,
		CheckOrigin:     func(*http.Request) bool { return true },
	}
)

type Server struct {
	store  *Store
	assets *AssetStore
	hub    *WSHub
	limit  *ipRateLimiter
}

func NewServer(store *Store, assets *AssetStore, hub *WSHub) *Server {
	return &Server{
		store:  store,
		assets: assets,
		hub:    hub,
		limit:  newIPRateLimiter(20, time.Minute, 10),
	}
}

func (s *Server) Routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", s.handleHealthz)
	mux.HandleFunc("POST /v1/pair/create", s.handlePairCreate)
	mux.HandleFunc("POST /v1/pair/join", s.handlePairJoin)
	mux.HandleFunc("POST /v1/pair/code", s.requireAuth(s.handlePairCode))
	mux.HandleFunc("GET /v1/boards", s.requireAuth(s.handleListBoards))
	mux.HandleFunc("PUT /v1/boards/{id}", s.requireAuth(s.handleUpsertBoard))
	mux.HandleFunc("DELETE /v1/boards/{id}", s.requireAuth(s.handleDeleteBoard))
	mux.HandleFunc("POST /v1/assets/presign", s.requireAuth(s.handleAssetPresign))
	mux.HandleFunc("GET /v1/assets/blob/{hash}", s.requireAuth(s.handleAssetBlobGet))
	mux.HandleFunc("PUT /v1/assets/blob/{hash}", s.requireAuth(s.handleAssetBlobPut))
	mux.HandleFunc("GET /v1/assets/{hash}", s.requireAuth(s.handleAssetDownload))
	mux.HandleFunc("GET /v1/ws", s.handleWS)
	return mux
}

type authedHandler func(http.ResponseWriter, *http.Request, *DeviceRecord)

func (s *Server) requireAuth(next authedHandler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		token := extractBearer(r)
		dev, err := s.store.AuthDevice(r.Context(), token)
		if err != nil {
			writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "unauthorized"})
			return
		}
		next(w, r, dev)
	}
}

func extractBearer(r *http.Request) string {
	auth := strings.TrimSpace(r.Header.Get("Authorization"))
	if strings.HasPrefix(strings.ToLower(auth), "bearer ") {
		return strings.TrimSpace(auth[7:])
	}
	return ""
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func readJSON(w http.ResponseWriter, r *http.Request, limit int64, dst any) error {
	r.Body = http.MaxBytesReader(w, r.Body, limit)
	dec := json.NewDecoder(r.Body)
	if err := dec.Decode(dst); err != nil {
		return err
	}
	return nil
}

func clientIP(r *http.Request) string {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		host = r.RemoteAddr
	}
	if ip := net.ParseIP(host); ip != nil && ip.IsLoopback() {
		if xff := strings.TrimSpace(r.Header.Get("X-Forwarded-For")); xff != "" {
			parts := strings.Split(xff, ",")
			return strings.TrimSpace(parts[0])
		}
		if xri := strings.TrimSpace(r.Header.Get("X-Real-IP")); xri != "" {
			return xri
		}
	}
	return host
}

func (s *Server) handleHealthz(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":         true,
		"tosEnabled": s.assets.TOSEnabled(),
	})
}

func (s *Server) handlePairCreate(w http.ResponseWriter, r *http.Request) {
	if !s.limit.Allow(clientIP(r)) {
		writeJSON(w, http.StatusTooManyRequests, map[string]any{"error": "rate limit exceeded"})
		return
	}
	var req struct {
		DeviceID   string `json:"deviceId"`
		DeviceName string `json:"deviceName"`
	}
	if err := readJSON(w, r, 16*1024, &req); err != nil && !errors.Is(err, io.EOF) {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid json"})
		return
	}
	spaceID, token, code, expiresAtMs, err := s.store.CreateSpaceWithDevice(
		r.Context(),
		strings.TrimSpace(req.DeviceID),
		strings.TrimSpace(req.DeviceName),
	)
	if err != nil {
		log.Printf("pair/create error: %v", err)
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "failed to create space"})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"spaceId":     spaceID,
		"token":       token,
		"code":        code,
		"expiresAtMs": expiresAtMs,
		"cursor":      0,
	})
}

func (s *Server) handlePairJoin(w http.ResponseWriter, r *http.Request) {
	if !s.limit.Allow(clientIP(r)) {
		writeJSON(w, http.StatusTooManyRequests, map[string]any{"error": "rate limit exceeded"})
		return
	}
	var req struct {
		Code       string `json:"code"`
		DeviceID   string `json:"deviceId"`
		DeviceName string `json:"deviceName"`
	}
	if err := readJSON(w, r, 16*1024, &req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid json"})
		return
	}
	code := strings.TrimSpace(req.Code)
	if !pairCodeRegex.MatchString(code) {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "pair code must be 6 digits"})
		return
	}
	spaceID, token, cursor, err := s.store.JoinSpaceWithCode(
		r.Context(),
		code,
		strings.TrimSpace(req.DeviceID),
		strings.TrimSpace(req.DeviceName),
	)
	if errors.Is(err, ErrInvalidPairCode) {
		writeJSON(w, http.StatusNotFound, map[string]any{"error": "invalid or expired pair code"})
		return
	}
	if err != nil {
		log.Printf("pair/join error: %v", err)
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "failed to join space"})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"spaceId": spaceID,
		"token":   token,
		"cursor":  cursor,
	})
}

func (s *Server) handlePairCode(w http.ResponseWriter, r *http.Request, dev *DeviceRecord) {
	code, expiresAtMs, err := s.store.CreatePairCode(r.Context(), dev.SpaceID)
	if err != nil {
		log.Printf("pair/code error: %v", err)
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "failed to generate code"})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"code":        code,
		"expiresAtMs": expiresAtMs,
	})
}

func (s *Server) handleListBoards(w http.ResponseWriter, r *http.Request, dev *DeviceRecord) {
	var since int64
	if raw := strings.TrimSpace(r.URL.Query().Get("since")); raw != "" {
		v, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || v < 0 {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid since cursor"})
			return
		}
		since = v
	}
	changes, err := s.store.ListChanges(r.Context(), dev.SpaceID, since)
	if err != nil {
		log.Printf("list boards error: %v", err)
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "failed to list boards"})
		return
	}
	writeJSON(w, http.StatusOK, changes)
}

func (s *Server) handleUpsertBoard(w http.ResponseWriter, r *http.Request, dev *DeviceRecord) {
	boardID := r.PathValue("id")
	if !boardIDPattern.MatchString(boardID) {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid board id"})
		return
	}
	var req struct {
		BaseRev int64          `json:"baseRev"`
		Board   map[string]any `json:"board"`
	}
	if err := readJSON(w, r, maxBoardBodyBytes, &req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid board payload"})
		return
	}
	if req.Board == nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "missing board object"})
		return
	}
	rev, cursor, merged, err := s.store.UpsertBoard(r.Context(), dev.SpaceID, boardID, dev.DeviceID, req.Board)
	if err != nil {
		log.Printf("upsert board error: %v", err)
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "failed to save board"})
		return
	}
	s.hub.Broadcast(dev.SpaceID, SyncEvent{
		Type:     "board_updated",
		BoardID:  boardID,
		Rev:      rev,
		Cursor:   cursor,
		DeviceID: dev.DeviceID,
	})
	writeJSON(w, http.StatusOK, map[string]any{
		"rev":    rev,
		"cursor": cursor,
		"board":  merged,
	})
}

func (s *Server) handleDeleteBoard(w http.ResponseWriter, r *http.Request, dev *DeviceRecord) {
	boardID := r.PathValue("id")
	if !boardIDPattern.MatchString(boardID) {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid board id"})
		return
	}
	cursor, err := s.store.DeleteBoard(r.Context(), dev.SpaceID, boardID, dev.DeviceID)
	if err != nil {
		log.Printf("delete board error: %v", err)
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "failed to delete board"})
		return
	}
	s.hub.Broadcast(dev.SpaceID, SyncEvent{
		Type:     "board_deleted",
		BoardID:  boardID,
		Cursor:   cursor,
		DeviceID: dev.DeviceID,
	})
	writeJSON(w, http.StatusOK, map[string]any{
		"cursor":  cursor,
		"deleted": true,
	})
}

func (s *Server) handleAssetPresign(w http.ResponseWriter, r *http.Request, dev *DeviceRecord) {
	var req struct {
		AssetHash string `json:"assetHash"`
		Ext       string `json:"ext"`
		Size      int64  `json:"size"`
	}
	if err := readJSON(w, r, 16*1024, &req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "invalid json"})
		return
	}
	res, err := s.assets.PresignUpload(r.Context(), dev.SpaceID, req.AssetHash, req.Ext, req.Size, r)
	if err != nil {
		if errors.Is(err, ErrInvalidAsset) {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
			return
		}
		log.Printf("asset presign error: %v", err)
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "failed to presign upload"})
		return
	}
	writeJSON(w, http.StatusOK, res)
}

func (s *Server) handleAssetDownload(w http.ResponseWriter, r *http.Request, dev *DeviceRecord) {
	hash := r.PathValue("hash")
	ext := r.URL.Query().Get("ext")
	downloadURL, err := s.assets.PresignDownload(r.Context(), dev.SpaceID, hash, ext, r)
	if err != nil {
		if errors.Is(err, ErrInvalidAsset) {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
			return
		}
		if errors.Is(err, ErrNotFound) {
			writeJSON(w, http.StatusNotFound, map[string]any{"error": "asset not found"})
			return
		}
		log.Printf("asset download presign error: %v", err)
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "failed to presign download"})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"downloadUrl": downloadURL})
}

func (s *Server) handleAssetBlobPut(w http.ResponseWriter, r *http.Request, dev *DeviceRecord) {
	if s.assets.TOSEnabled() {
		writeJSON(w, http.StatusNotFound, map[string]any{"error": "not found"})
		return
	}
	hash := r.PathValue("hash")
	ext := r.URL.Query().Get("ext")
	r.Body = http.MaxBytesReader(w, r.Body, maxAssetBytes)
	data, err := io.ReadAll(r.Body)
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "failed to read body"})
		return
	}
	if err := s.assets.PutLocalBlob(dev.SpaceID, hash, ext, data); err != nil {
		if errors.Is(err, ErrInvalidAsset) {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
			return
		}
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "failed to store blob"})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"stored": true, "bytes": len(data)})
}

func (s *Server) handleAssetBlobGet(w http.ResponseWriter, r *http.Request, dev *DeviceRecord) {
	if s.assets.TOSEnabled() {
		writeJSON(w, http.StatusNotFound, map[string]any{"error": "not found"})
		return
	}
	hash := r.PathValue("hash")
	ext := r.URL.Query().Get("ext")
	data, contentType, err := s.assets.GetLocalBlob(dev.SpaceID, hash, ext)
	if err != nil {
		if errors.Is(err, ErrInvalidAsset) {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
			return
		}
		if errors.Is(err, ErrNotFound) {
			writeJSON(w, http.StatusNotFound, map[string]any{"error": "asset not found"})
			return
		}
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": "failed to read blob"})
		return
	}
	w.Header().Set("Content-Type", contentType)
	w.Header().Set("Cache-Control", "private, max-age=86400")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(data)
}

func (s *Server) handleWS(w http.ResponseWriter, r *http.Request) {
	token := extractBearer(r)
	if token == "" {
		token = strings.TrimSpace(r.URL.Query().Get("token"))
	}
	dev, err := s.store.AuthDevice(r.Context(), token)
	if err != nil {
		writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "unauthorized"})
		return
	}
	conn, err := wsUpgrader.Upgrade(w, r, nil)
	if err != nil {
		return
	}
	s.hub.Register(conn, dev.SpaceID, dev.DeviceID)
}

type ipBucket struct {
	tokens float64
	last   time.Time
}

type ipRateLimiter struct {
	mu      sync.Mutex
	rate    float64 // tokens per second
	burst   float64
	buckets map[string]*ipBucket
}

func newIPRateLimiter(perWindow int, window time.Duration, burst int) *ipRateLimiter {
	return &ipRateLimiter{
		rate:    float64(perWindow) / window.Seconds(),
		burst:   float64(burst),
		buckets: make(map[string]*ipBucket),
	}
}

func (l *ipRateLimiter) Allow(ip string) bool {
	now := time.Now()
	l.mu.Lock()
	defer l.mu.Unlock()

	if len(l.buckets) > 4096 {
		cutoff := now.Add(-10 * time.Minute)
		for k, b := range l.buckets {
			if b.last.Before(cutoff) {
				delete(l.buckets, k)
			}
		}
	}

	b, ok := l.buckets[ip]
	if !ok {
		l.buckets[ip] = &ipBucket{tokens: l.burst - 1, last: now}
		return true
	}
	elapsed := now.Sub(b.last).Seconds()
	b.last = now
	b.tokens += elapsed * l.rate
	if b.tokens > l.burst {
		b.tokens = l.burst
	}
	if b.tokens < 1 {
		return false
	}
	b.tokens -= 1
	return true
}
