package handlers

import (
	"encoding/json"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/gorilla/websocket"
	"github.com/rs/zerolog/log"
	"github.com/somboro08/flex-api/internal/middleware"
	"github.com/somboro08/flex-api/pkg/jwt"
	"github.com/somboro08/flex-api/pkg/response"
)

const (
	wsWriteWait  = 10 * time.Second
	wsPongWait   = 60 * time.Second
	wsPingPeriod = 50 * time.Second
	wsMaxMessage = 8 << 10 // 8 KiB
)

type Client struct {
	UserID string
	Conn   *websocket.Conn
	Send   chan []byte
}

type WSHub struct {
	clients    map[string]*Client
	broadcast  chan WSMessage
	register   chan *Client
	unregister chan *Client
	mu         sync.RWMutex
}

type WSMessage struct {
	Type        string      `json:"type"`        // "chat", "notification", "booking_status", "ping"
	RecipientID string      `json:"recipientId"` // Target user ID
	SenderID    string      `json:"senderId"`
	Payload     interface{} `json:"payload"`
}

var Hub = NewWSHub()

func NewWSHub() *WSHub {
	h := &WSHub{
		clients:    make(map[string]*Client),
		broadcast:  make(chan WSMessage, 256),
		register:   make(chan *Client),
		unregister: make(chan *Client),
	}
	go h.run()
	return h
}

func (h *WSHub) run() {
	for {
		select {
		case client := <-h.register:
			h.mu.Lock()
			// A reconnecting client replaces its previous socket. Close the
			// old one so the user never accumulates stale connections.
			if old, ok := h.clients[client.UserID]; ok {
				close(old.Send)
				_ = old.Conn.Close()
			}
			h.clients[client.UserID] = client
			h.mu.Unlock()
			log.Info().Str("userId", client.UserID).Msg("Client WebSocket connecté")

		case client := <-h.unregister:
			h.mu.Lock()
			// Only remove the entry if it still points at this connection:
			// an old socket closing after a reconnect must not delete the new
			// one.
			if current, ok := h.clients[client.UserID]; ok && current == client {
				delete(h.clients, client.UserID)
				close(client.Send)
				log.Info().Str("userId", client.UserID).Msg("Client WebSocket déconnecté")
			}
			h.mu.Unlock()

		case msg := <-h.broadcast:
			payload := mustJSON(msg)
			h.mu.Lock()
			if recipient, ok := h.clients[msg.RecipientID]; ok {
				select {
				case recipient.Send <- []byte(payload):
				default:
					// Slow consumer: drop it instead of blocking the hub.
					close(recipient.Send)
					delete(h.clients, msg.RecipientID)
				}
			}
			h.mu.Unlock()
		}
	}
}

func (h *WSHub) BroadcastToUser(recipientID string, msg WSMessage) {
	msg.RecipientID = recipientID
	select {
	case h.broadcast <- msg:
	default:
		log.Warn().Str("userId", recipientID).Msg("WebSocket broadcast queue full; message dropped")
	}
}

func mustJSON(v interface{}) string {
	raw, err := json.Marshal(v)
	if err != nil {
		log.Warn().Err(err).Msg("failed to encode WebSocket message")
		return `{"type":"error"}`
	}
	return string(raw)
}

type WSHandler struct {
	jwt      *jwt.JWTManager
	upgrader websocket.Upgrader
}

func NewWSHandler(jwtManager *jwt.JWTManager, allowedOrigins []string) *WSHandler {
	origins := middleware.NormalizeOrigins(allowedOrigins)
	return &WSHandler{
		jwt: jwtManager,
		upgrader: websocket.Upgrader{
			ReadBufferSize:  1024,
			WriteBufferSize: 1024,
			CheckOrigin: func(r *http.Request) bool {
				origin := r.Header.Get("Origin")
				// Native mobile clients do not send an Origin header.
				if origin == "" {
					return true
				}
				return middleware.OriginAllowed(origin, origins)
			},
		},
	}
}

// HandleWS authenticates the handshake with an access token and derives the
// user ID from the verified claims. The old ?userId= parameter is ignored.
//
// Browsers cannot set an Authorization header on a WebSocket handshake, so a
// short-lived access token may also be supplied as ?token= for web clients.
func (h *WSHandler) HandleWS(c *gin.Context) {
	token := ""
	if header := strings.TrimSpace(c.GetHeader("Authorization")); strings.HasPrefix(header, "Bearer ") {
		token = strings.TrimSpace(strings.TrimPrefix(header, "Bearer "))
	}
	if token == "" {
		token = strings.TrimSpace(c.Query("token"))
	}
	if token == "" {
		response.Unauthorized(c, "Token d'accès requis")
		return
	}

	claims, err := h.jwt.ValidateAccessToken(token)
	if err != nil {
		log.Warn().Err(err).Msg("WebSocket authentication failed")
		response.Unauthorized(c, "Token invalide ou expiré")
		return
	}

	conn, err := h.upgrader.Upgrade(c.Writer, c.Request, nil)
	if err != nil {
		log.Error().Err(err).Msg("Erreur lors de l'upgrade WebSocket")
		return
	}

	client := &Client{
		UserID: claims.UserID.String(),
		Conn:   conn,
		Send:   make(chan []byte, 256),
	}

	Hub.register <- client

	go client.writePump()
	go client.readPump()
}

func (c *Client) readPump() {
	defer func() {
		Hub.unregister <- c
		_ = c.Conn.Close()
	}()

	c.Conn.SetReadLimit(wsMaxMessage)
	_ = c.Conn.SetReadDeadline(time.Now().Add(wsPongWait))
	c.Conn.SetPongHandler(func(string) error {
		return c.Conn.SetReadDeadline(time.Now().Add(wsPongWait))
	})

	for {
		_, message, err := c.Conn.ReadMessage()
		if err != nil {
			break
		}
		log.Debug().Str("userId", c.UserID).Int("bytes", len(message)).Msg("WS message reçu")
	}
}

func (c *Client) writePump() {
	ticker := time.NewTicker(wsPingPeriod)
	defer func() {
		ticker.Stop()
		_ = c.Conn.Close()
	}()

	for {
		select {
		case message, ok := <-c.Send:
			_ = c.Conn.SetWriteDeadline(time.Now().Add(wsWriteWait))
			if !ok {
				_ = c.Conn.WriteMessage(websocket.CloseMessage, []byte{})
				return
			}
			if err := c.Conn.WriteMessage(websocket.TextMessage, message); err != nil {
				return
			}
		case <-ticker.C:
			_ = c.Conn.SetWriteDeadline(time.Now().Add(wsWriteWait))
			if err := c.Conn.WriteMessage(websocket.PingMessage, nil); err != nil {
				return
			}
		}
	}
}
