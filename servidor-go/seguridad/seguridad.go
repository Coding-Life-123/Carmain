// Package seguridad contiene los middlewares que protegen la API:
// autenticación por shared secret, headers de seguridad, límite de cuerpo,
// rate limiting en memoria y caps de parámetros.
package seguridad

import (
	"crypto/sha256"
	"crypto/subtle"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
)

// APIKeyMiddleware exige el header X-Api-Key cuando apiKey está configurada.
// Compara hashes SHA-256 en tiempo constante para no filtrar la longitud de apiKey.
// apiKey vacía = middleware no-op (solo permitido en LAN dev cuando main.go lo autoriza).
func APIKeyMiddleware(apiKey string) gin.HandlerFunc {
	expectedHash := sha256.Sum256([]byte(apiKey))
	return func(c *gin.Context) {
		if apiKey == "" {
			c.Next()
			return
		}
		provista := c.GetHeader("X-Api-Key")
		if provista == "" {
			c.AbortWithStatusJSON(http.StatusUnauthorized,
				gin.H{"error": "API key inválida o ausente"})
			return
		}
		actualHash := sha256.Sum256([]byte(provista))
		if subtle.ConstantTimeCompare(actualHash[:], expectedHash[:]) != 1 {
			c.AbortWithStatusJSON(http.StatusUnauthorized,
				gin.H{"error": "API key inválida o ausente"})
			return
		}
		c.Next()
	}
}

// SecurityHeadersMiddleware añade cabeceras defensivas en todas las respuestas HTTP.
func SecurityHeadersMiddleware() gin.HandlerFunc {
	return func(c *gin.Context) {
		c.Header("X-Content-Type-Options", "nosniff")
		c.Header("X-Frame-Options", "DENY")
		c.Header("Referrer-Policy", "no-referrer")
		c.Header("X-XSS-Protection", "0")
		if strings.HasPrefix(c.Request.URL.Path, "/api/") {
			c.Header("Cache-Control", "no-store")
		}
		c.Next()
	}
}

// MaxBodyBytesMiddleware acota el tamaño máximo del cuerpo HTTP por ruta.
func MaxBodyBytesMiddleware(maxBytes int64) gin.HandlerFunc {
	return func(c *gin.Context) {
		if c.Request.Body != nil {
			c.Request.Body = http.MaxBytesReader(c.Writer, c.Request.Body, maxBytes)
		}
		c.Next()
	}
}

// SanitizeLog elimina saltos de línea y caracteres de control para evitar log injection.
func SanitizeLog(s string) string {
	var b strings.Builder
	b.Grow(len(s))
	for _, r := range s {
		if r == '\r' || r == '\n' || r == '\t' || r < 0x20 {
			b.WriteByte(' ')
		} else {
			b.WriteRune(r)
		}
	}
	return b.String()
}

// RateLimiter es un limitador fixed-window en memoria por clave (IP o cuenta).
type RateLimiter struct {
	mu          sync.Mutex
	limite      int
	ventana     time.Duration
	cubetas     map[string]*cubeta
	ultimaPurga time.Time
}

type cubeta struct {
	usos       int
	inicio     time.Time
	ultimoPaso time.Time
}

const maxCubetas = 4096

func NewRateLimiter(limite int, ventana time.Duration) *RateLimiter {
	return &RateLimiter{
		limite:  limite,
		ventana: ventana,
		cubetas: make(map[string]*cubeta),
	}
}

// Permitir registra un uso de la clave y reporta si pasa el límite.
func (rl *RateLimiter) Permitir(clave string) (ok bool, reintentoEn time.Duration) {
	rl.mu.Lock()
	defer rl.mu.Unlock()

	ahora := time.Now()
	cub, existe := rl.cubetas[clave]
	if !existe || ahora.Sub(cub.inicio) >= rl.ventana {
		rl.cubetas[clave] = &cubeta{usos: 1, inicio: ahora, ultimoPaso: ahora}
		if len(rl.cubetas) > maxCubetas {
			rl.purgar(ahora)
		}
		return true, 0
	}

	cub.usos++
	cub.ultimoPaso = ahora
	if cub.usos > rl.limite {
		return false, rl.ventana - ahora.Sub(cub.inicio)
	}
	return true, 0
}

// purgar elimina primero cubetas expiradas y, si aún supera maxCubetas,
// evicta la menos recientemente usada (LRU) en lugar de elegir al azar.
func (rl *RateLimiter) purgar(ahora time.Time) {
	if ahora.Sub(rl.ultimaPurga) >= rl.ventana {
		rl.ultimaPurga = ahora
		for clave, cub := range rl.cubetas {
			if ahora.Sub(cub.inicio) >= rl.ventana {
				delete(rl.cubetas, clave)
			}
		}
	}
	for len(rl.cubetas) > maxCubetas {
		var claveVieja string
		var minTiempo time.Time
		primera := true
		for clave, cub := range rl.cubetas {
			if primera || cub.ultimoPaso.Before(minTiempo) {
				claveVieja = clave
				minTiempo = cub.ultimoPaso
				primera = false
			}
		}
		if claveVieja != "" {
			delete(rl.cubetas, claveVieja)
		} else {
			break
		}
	}
}

// Middleware aplica el rate limit por petición usando c.ClientIP().
func (rl *RateLimiter) Middleware() gin.HandlerFunc {
	return func(c *gin.Context) {
		if ok, reintentoEn := rl.Permitir(c.ClientIP()); !ok {
			segundos := int(reintentoEn.Seconds()) + 1
			c.Header("Retry-After", strconv.Itoa(segundos))
			c.AbortWithStatusJSON(http.StatusTooManyRequests, gin.H{
				"error": "demasiadas peticiones — reintenta en " + strconv.Itoa(segundos) + "s",
			})
			return
		}
		c.Next()
	}
}

// CapsMiddleware rechaza con 400 cualquier query param listado que exceda maxChars.
func CapsMiddleware(maxChars int, params ...string) gin.HandlerFunc {
	return func(c *gin.Context) {
		for _, p := range params {
			if len(c.Query(p)) > maxChars {
				c.AbortWithStatusJSON(http.StatusBadRequest, gin.H{
					"error": "parámetro '" + p + "' excede " + strconv.Itoa(maxChars) + " caracteres",
				})
				return
			}
		}
		c.Next()
	}
}

// EnmascararRutaSensible oculta tokens o códigos embebidos en rutas no registradas
// (por ejemplo 404 en /api/sesion/<token> o /m/<token>) antes de escribir logs.
func EnmascararRutaSensible(path string) string {
	limpio := SanitizeLog(path)
	partes := strings.Split(limpio, "/")
	for i := 0; i < len(partes)-1; i++ {
		if (partes[i] == "sesion" || partes[i] == "m") && partes[i+1] != "" {
			partes[i+1] = "***"
		}
	}
	return strings.Join(partes, "/")
}

type entradaFallos struct {
	consecutivos  int
	ultimoFallo   time.Time
	bloqueadoHasta time.Time
}

// FailureBlocker bloquea temporalmente claves (por ejemplo IPs) que acumulan
// demasiados fallos consecutivos de códigos/tokens inválidos (anti-fuerza bruta S-21).
type FailureBlocker struct {
	mu          sync.Mutex
	maxFallos   int
	bloqueo     time.Duration
	entradas    map[string]*entradaFallos
}

func NewFailureBlocker(maxFallos int, bloqueo time.Duration) *FailureBlocker {
	return &FailureBlocker{
		maxFallos: maxFallos,
		bloqueo:   bloqueo,
		entradas:  make(map[string]*entradaFallos),
	}
}

// EstaBloqueada indica si la clave tiene un bloqueo temporal vigente y cuánto falta.
func (fb *FailureBlocker) EstaBloqueada(clave string) (bool, time.Duration) {
	ahora := time.Now()
	fb.mu.Lock()
	defer fb.mu.Unlock()

	ent, ok := fb.entradas[clave]
	if !ok {
		return false, 0
	}
	if ahora.Before(ent.bloqueadoHasta) {
		return true, ent.bloqueadoHasta.Sub(ahora)
	}
	return false, 0
}

// RegistrarFallo incrementa el contador consecutivo y activa el bloqueo al llegar al umbral.
func (fb *FailureBlocker) RegistrarFallo(clave string) (bloqueada bool, restante time.Duration) {
	ahora := time.Now()
	fb.mu.Lock()
	defer fb.mu.Unlock()

	ent, ok := fb.entradas[clave]
	if !ok {
		ent = &entradaFallos{}
		fb.entradas[clave] = ent
		if len(fb.entradas) > maxCubetas {
			fb.purgarLocked(ahora)
		}
	} else if ahora.Sub(ent.ultimoFallo) > fb.bloqueo && ahora.After(ent.bloqueadoHasta) {
		ent.consecutivos = 0
	}

	ent.consecutivos++
	ent.ultimoFallo = ahora
	if ent.consecutivos >= fb.maxFallos {
		ent.bloqueadoHasta = ahora.Add(fb.bloqueo)
		return true, fb.bloqueo
	}
	return false, 0
}

// RegistrarExito limpia el historial de fallos consecutivos para la clave.
func (fb *FailureBlocker) RegistrarExito(clave string) {
	fb.mu.Lock()
	delete(fb.entradas, clave)
	fb.mu.Unlock()
}

func (fb *FailureBlocker) purgarLocked(ahora time.Time) {
	for k, ent := range fb.entradas {
		if ahora.After(ent.bloqueadoHasta) && ahora.Sub(ent.ultimoFallo) > fb.bloqueo {
			delete(fb.entradas, k)
		}
	}
	for len(fb.entradas) > maxCubetas {
		var vieja string
		var minT time.Time
		primera := true
		for k, ent := range fb.entradas {
			if primera || ent.ultimoFallo.Before(minT) {
				vieja = k
				minT = ent.ultimoFallo
				primera = false
			}
		}
		if vieja == "" {
			break
		}
		delete(fb.entradas, vieja)
	}
}

// TokenConstante compara dos tokens en tiempo constante (para secretos
// compartidos de puentes de webhooks, p. ej. la Cloud Function de RTDN).
// Un token vacío configurado NUNCA valida (fail closed).
func TokenConstante(esperado, provisto string) bool {
	if esperado == "" || provisto == "" {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(esperado), []byte(provisto)) == 1
}
