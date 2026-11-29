package relay

import (
	"encoding/json"
	"log"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/carmain/servidor-go/cuentas"
	"github.com/carmain/servidor-go/seguridad"
	"github.com/carmain/servidor-go/shared"
	"github.com/gin-gonic/gin"
	"github.com/gorilla/websocket"
)

const (
	wsReadLimit   = 64 * 1024 // 64 KB máximo por mensaje WebSocket
	wsPongWait    = 60 * time.Second
	wsPingPeriod  = 45 * time.Second
	wsWriteWait   = 10 * time.Second
)

// upgrader configura el upgrade de HTTP a WebSocket validando Origin.
var upgrader = websocket.Upgrader{
	CheckOrigin: func(r *http.Request) bool {
		origin := strings.TrimSpace(r.Header.Get("Origin"))
		if origin == "" {
			// Clientes móviles/nativos no envían Origin en el handshake WS.
			return true
		}
		u, err := url.Parse(origin)
		if err != nil {
			return false
		}
		// Solo aceptar mismo host (previene Cross-Site WebSocket Hijacking desde navegadores).
		return strings.EqualFold(u.Host, r.Host)
	},
}

type conexion struct {
	ws       *websocket.Conn
	deviceID string
	mu       sync.Mutex
}

func (c *conexion) escribir(msgType int, data []byte) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	_ = c.ws.SetWriteDeadline(time.Now().Add(wsWriteWait))
	return c.ws.WriteMessage(msgType, data)
}

type sesionConexiones struct {
	conexiones map[string]*conexion
	mu         sync.RWMutex
}

// Hub es el hub global del relay que rutea mensajes entre dispositivos de la misma sesión.
type Hub struct {
	sesiones map[string]*sesionConexiones // código canónico de sesión -> conexiones
	mu       sync.RWMutex
}

var hubGlobal = &Hub{
	sesiones: make(map[string]*sesionConexiones),
}

func (h *Hub) obtenerOcrearSesion(codigo string) *sesionConexiones {
	h.mu.RLock()
	s, ok := h.sesiones[codigo]
	h.mu.RUnlock()
	if ok {
		return s
	}

	h.mu.Lock()
	defer h.mu.Unlock()
	if s, ok := h.sesiones[codigo]; ok {
		return s
	}
	s = &sesionConexiones{
		conexiones: make(map[string]*conexion),
	}
	h.sesiones[codigo] = s
	return s
}

// registrar añade una conexión si el deviceID no está ocupado por otra conexión activa.
func (h *Hub) registrar(codigo, deviceID string, conn *conexion) bool {
	s := h.obtenerOcrearSesion(codigo)
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ocupada := s.conexiones[deviceID]; ocupada {
		return false
	}
	s.conexiones[deviceID] = conn
	return true
}

// desregistrar elimina solo si la conexión coincide con la registrada (evita borrar reemplazos).
func (h *Hub) desregistrar(codigo, deviceID string, conn *conexion) {
	h.mu.RLock()
	s, ok := h.sesiones[codigo]
	h.mu.RUnlock()
	if !ok {
		return
	}

	s.mu.Lock()
	if actual, ok := s.conexiones[deviceID]; ok && actual == conn {
		delete(s.conexiones, deviceID)
	}
	s.mu.Unlock()

	h.mu.Lock()
	s, ok = h.sesiones[codigo]
	if ok {
		s.mu.RLock()
		empty := len(s.conexiones) == 0
		s.mu.RUnlock()
		if empty {
			delete(h.sesiones, codigo)
		}
	}
	h.mu.Unlock()
}

// CerrarSesion cierra todas las conexiones activas de una sesión revocada.
func CerrarSesion(codigo string) {
	hubGlobal.mu.Lock()
	s, ok := hubGlobal.sesiones[codigo]
	if ok {
		delete(hubGlobal.sesiones, codigo)
	}
	hubGlobal.mu.Unlock()
	if !ok {
		return
	}

	s.mu.Lock()
	conns := make([]*conexion, 0, len(s.conexiones))
	for k, c := range s.conexiones {
		conns = append(conns, c)
		delete(s.conexiones, k)
	}
	s.mu.Unlock()

	for _, c := range conns {
		c.mu.Lock()
		_ = c.ws.Close()
		c.mu.Unlock()
	}
}

func (h *Hub) rutear(codigo, deviceID string, msg []byte) bool {
	h.mu.RLock()
	s, ok := h.sesiones[codigo]
	h.mu.RUnlock()
	if !ok {
		return false
	}

	s.mu.RLock()
	conn, ok := s.conexiones[deviceID]
	s.mu.RUnlock()
	if !ok {
		return false
	}

	return conn.escribir(websocket.TextMessage, msg) == nil
}

// Handler maneja el upgrade WebSocket para el relay con autenticación de cuenta/sesión,
// límites de frame/deadlines y protección contra suplantación de deviceID.
func Handler(c *gin.Context) {
	codigoParam := c.Query("sesion")
	if codigoParam == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "parámetro 'sesion' requerido"})
		return
	}

	sesion, ok := shared.Sesiones.Validar(codigoParam)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión inválida o expirada"})
		return
	}

	// Si la sesión pertenece a una cuenta, validar que el dueño del socket sea esa cuenta.
	if sesion.CuentaID != "" {
		cuentaAuth, hayCuenta := cuentas.DesdeContext(c)
		if !hayCuenta || cuentaAuth.ID != sesion.CuentaID {
			c.JSON(http.StatusForbidden, gin.H{"error": "no autorizado para esta sesión"})
			return
		}
	}

	codigoCanonico := sesion.Codigo

	ws, err := upgrader.Upgrade(c.Writer, c.Request, nil)
	if err != nil {
		log.Printf("[relay] error upgrade websocket: %v", err)
		return
	}
	defer ws.Close()

	ws.SetReadLimit(wsReadLimit)
	_ = ws.SetReadDeadline(time.Now().Add(wsPongWait))
	ws.SetPongHandler(func(string) error {
		return ws.SetReadDeadline(time.Now().Add(wsPongWait))
	})

	_, msg, err := ws.ReadMessage()
	if err != nil {
		return
	}

	var ident shared.MensajeRelay
	if err := json.Unmarshal(msg, &ident); err != nil {
		_ = ws.SetWriteDeadline(time.Now().Add(wsWriteWait))
		_ = ws.WriteJSON(gin.H{"error": "mensaje de identificación inválido"})
		return
	}

	deviceID := strings.TrimSpace(ident.De)
	if deviceID == "" || len(deviceID) > 64 {
		_ = ws.SetWriteDeadline(time.Now().Add(wsWriteWait))
		_ = ws.WriteJSON(gin.H{"error": "deviceID inválido en campo 'de'"})
		return
	}
	if sesion.DuenoDeviceID != "" && deviceID != sesion.DuenoDeviceID && deviceID != sesion.MecanicoDevice {
		_ = ws.SetWriteDeadline(time.Now().Add(wsWriteWait))
		_ = ws.WriteJSON(gin.H{"error": "dispositivo no autorizado en esta sesión"})
		return
	}

	conn := &conexion{ws: ws, deviceID: deviceID}
	if !hubGlobal.registrar(codigoCanonico, deviceID, conn) {
		_ = ws.SetWriteDeadline(time.Now().Add(wsWriteWait))
		_ = ws.WriteJSON(gin.H{"error": "deviceID ya conectado"})
		return
	}
	log.Printf("[relay] dispositivo %s conectado a sesión %s",
		seguridad.SanitizeLog(deviceID), seguridad.SanitizeLog(codigoCanonico))

	donePing := make(chan struct{})
	defer close(donePing)
	go func() {
		ticker := time.NewTicker(wsPingPeriod)
		defer ticker.Stop()
		for {
			select {
			case <-ticker.C:
				if err := conn.escribir(websocket.PingMessage, nil); err != nil {
					return
				}
			case <-donePing:
				return
			}
		}
	}()

	defer func() {
		hubGlobal.desregistrar(codigoCanonico, deviceID, conn)
		log.Printf("[relay] dispositivo %s desconectado de sesión %s",
			seguridad.SanitizeLog(deviceID), seguridad.SanitizeLog(codigoCanonico))
	}()

	for {
		_, msg, err := ws.ReadMessage()
		if err != nil {
			break
		}

		// Verificar que la sesión siga vigente en cada mensaje recibido
		if _, activa := shared.Sesiones.Validar(codigoCanonico); !activa {
			break
		}

		var m shared.MensajeRelay
		if err := json.Unmarshal(msg, &m); err != nil {
			continue
		}

		// El servidor impone identidad y sesión reales (previene spoofing).
		m.De = deviceID
		m.SesionID = codigoCanonico
		m.Timestamp = time.Now().UnixMilli()

		msgBytes, err := json.Marshal(m)
		if err != nil {
			continue
		}

		if m.Para != "" {
			if !hubGlobal.rutear(codigoCanonico, m.Para, msgBytes) {
				ack := shared.MensajeRelay{
					Tipo:      "ack",
					De:        "relay",
					Para:      deviceID,
					SesionID:  codigoCanonico,
					Timestamp: time.Now().UnixMilli(),
				}
				if ackBytes, err := json.Marshal(ack); err == nil {
					_ = conn.escribir(websocket.TextMessage, ackBytes)
				}
			}
		}
	}
}

// NotificarDueno envía un mensaje directo al dueño si se encuentra conectado al relay WebSocket.
func NotificarDueno(codigo, tipo string, payload map[string]interface{}) bool {
	sesion, ok := shared.Sesiones.Validar(codigo)
	if !ok || sesion.DuenoDeviceID == "" {
		return false
	}

	payloadBytes, err := json.Marshal(payload)
	if err != nil {
		return false
	}

	msg := shared.MensajeRelay{
		Tipo:      tipo,
		De:        "buzon_mecanico",
		Para:      sesion.DuenoDeviceID,
		SesionID:  sesion.Codigo,
		Payload:   payloadBytes,
		Timestamp: time.Now().UnixMilli(),
	}

	msgBytes, err := json.Marshal(msg)
	if err != nil {
		return false
	}

	return hubGlobal.rutear(sesion.Codigo, sesion.DuenoDeviceID, msgBytes)
}
