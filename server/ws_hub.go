package main

import (
	"encoding/json"
	"sync"
	"time"

	"github.com/gorilla/websocket"
)

const (
	wsWriteWait  = 10 * time.Second
	wsPongWait   = 60 * time.Second
	wsPingPeriod = 30 * time.Second
)

type SyncEvent struct {
	Type     string `json:"type"`
	BoardID  string `json:"boardId"`
	Rev      int64  `json:"rev"`
	Cursor   int64  `json:"cursor"`
	DeviceID string `json:"deviceId"`
}

type wsClient struct {
	hub      *WSHub
	conn     *websocket.Conn
	spaceID  string
	deviceID string
	send     chan []byte
}

type WSHub struct {
	mu     sync.RWMutex
	spaces map[string]map[*wsClient]struct{}
}

func NewWSHub() *WSHub {
	return &WSHub{
		spaces: make(map[string]map[*wsClient]struct{}),
	}
}

func (h *WSHub) Register(conn *websocket.Conn, spaceID, deviceID string) *wsClient {
	c := &wsClient{
		hub:      h,
		conn:     conn,
		spaceID:  spaceID,
		deviceID: deviceID,
		send:     make(chan []byte, 32),
	}
	h.mu.Lock()
	if h.spaces[spaceID] == nil {
		h.spaces[spaceID] = make(map[*wsClient]struct{})
	}
	h.spaces[spaceID][c] = struct{}{}
	h.mu.Unlock()

	go c.writeLoop()
	go c.readLoop()
	return c
}

func (h *WSHub) unregister(c *wsClient) {
	h.mu.Lock()
	clients := h.spaces[c.spaceID]
	if _, ok := clients[c]; ok {
		delete(clients, c)
		close(c.send)
		if len(clients) == 0 {
			delete(h.spaces, c.spaceID)
		}
	}
	h.mu.Unlock()
	_ = c.conn.Close()
}

func (h *WSHub) Broadcast(spaceID string, event SyncEvent) {
	payload, err := json.Marshal(event)
	if err != nil {
		return
	}
	h.mu.RLock()
	clients := h.spaces[spaceID]
	var targets []*wsClient
	for c := range clients {
		if event.DeviceID != "" && c.deviceID == event.DeviceID {
			continue
		}
		targets = append(targets, c)
	}
	h.mu.RUnlock()

	for _, c := range targets {
		select {
		case c.send <- payload:
		default:
			go h.unregister(c)
		}
	}
}

func (c *wsClient) readLoop() {
	defer c.hub.unregister(c)
	c.conn.SetReadLimit(64 * 1024)
	_ = c.conn.SetReadDeadline(time.Now().Add(wsPongWait))
	c.conn.SetPongHandler(func(string) error {
		return c.conn.SetReadDeadline(time.Now().Add(wsPongWait))
	})
	for {
		if _, _, err := c.conn.ReadMessage(); err != nil {
			return
		}
	}
}

func (c *wsClient) writeLoop() {
	ticker := time.NewTicker(wsPingPeriod)
	defer func() {
		ticker.Stop()
		_ = c.conn.Close()
	}()
	for {
		select {
		case msg, ok := <-c.send:
			_ = c.conn.SetWriteDeadline(time.Now().Add(wsWriteWait))
			if !ok {
				_ = c.conn.WriteMessage(websocket.CloseMessage, []byte{})
				return
			}
			if err := c.conn.WriteMessage(websocket.TextMessage, msg); err != nil {
				return
			}
		case <-ticker.C:
			_ = c.conn.SetWriteDeadline(time.Now().Add(wsWriteWait))
			if err := c.conn.WriteMessage(websocket.PingMessage, nil); err != nil {
				return
			}
		}
	}
}
