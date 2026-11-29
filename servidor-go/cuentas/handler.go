package cuentas

import (
	"errors"
	"io"
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/carmain/servidor-go/shared"
	"github.com/gin-gonic/gin"
)

const (
	ctxCuentaKey = "carmain_cuenta"
	ctxTokenKey  = "carmain_auth_token"
)

// Handler expone los endpoints de autenticación, cuentas y cupos.
type Handler struct {
	Store           *Store
	OnCerrarSesiones func(codigos []string)

	// Backups almacena los backups en la nube por cuenta (M-2 Plus).
	// nil = función deshabilitada (503).
	Backups *BackupStore
}

func NewHandler(store *Store) *Handler {
	return &Handler{Store: store}
}

func extraerBearer(c *gin.Context) string {
	auth := strings.TrimSpace(c.GetHeader("Authorization"))
	if len(auth) > 7 && strings.EqualFold(auth[:7], "Bearer ") {
		return strings.TrimSpace(auth[7:])
	}
	if tok := strings.TrimSpace(c.GetHeader("X-Account-Token")); tok != "" {
		return tok
	}
	return ""
}

// MiddlewareOpcional adjunta la cuenta autenticada al contexto si llega un token válido.
func (h *Handler) MiddlewareOpcional() gin.HandlerFunc {
	return func(c *gin.Context) {
		if h == nil || h.Store == nil {
			c.Next()
			return
		}
		tok := extraerBearer(c)
		if tok != "" {
			if cuenta, ok := h.Store.ValidarToken(tok); ok {
				c.Set(ctxCuentaKey, cuenta)
				c.Set(ctxTokenKey, tok)
			}
		}
		c.Next()
	}
}

// MiddlewareRequerido exige una sesión de cuenta válida (Authorization: Bearer <token>).
func (h *Handler) MiddlewareRequerido() gin.HandlerFunc {
	return func(c *gin.Context) {
		if h == nil || h.Store == nil {
			c.AbortWithStatusJSON(http.StatusInternalServerError, gin.H{"error": "almacén de cuentas no disponible"})
			return
		}
		tok := extraerBearer(c)
		cuenta, ok := h.Store.ValidarToken(tok)
		if !ok {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{
				"error": "sesión de cuenta requerida o expirada",
				"code":  "AUTH_REQUIRED",
			})
			return
		}
		c.Set(ctxCuentaKey, cuenta)
		c.Set(ctxTokenKey, tok)
		c.Next()
	}
}

// DesdeContext recupera la cuenta autenticada del contexto si existe.
func DesdeContext(c *gin.Context) (CuentaPublica, bool) {
	v, existe := c.Get(ctxCuentaKey)
	if !existe {
		return CuentaPublica{}, false
	}
	cuenta, ok := v.(CuentaPublica)
	return cuenta, ok
}

type authRequest struct {
	Email    string `json:"email" binding:"required"`
	Password string `json:"password" binding:"required"`
	Nombre   string `json:"nombre"`
}

func (h *Handler) RegistroHandler(c *gin.Context) {
	var req authRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "correo y contraseña requeridos"})
		return
	}

	cuenta, token, err := h.Store.Registrar(req.Email, req.Password, req.Nombre)
	if err != nil {
		switch {
		case errors.Is(err, ErrEmailYaRegistrado):
			c.JSON(http.StatusConflict, gin.H{"error": err.Error(), "code": "EMAIL_EXISTS"})
		case errors.Is(err, ErrEmailInvalido),
			errors.Is(err, ErrPasswordCorta),
			errors.Is(err, ErrPasswordMuyLarga):
			c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		default:
			log.Printf("[cuentas] error en registro: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo crear la cuenta"})
		}
		return
	}

	c.JSON(http.StatusCreated, gin.H{
		"token":  token,
		"cuenta": cuenta,
	})
}

func (h *Handler) LoginHandler(c *gin.Context) {
	var req authRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "correo y contraseña requeridos"})
		return
	}

	cuenta, token, err := h.Store.Login(req.Email, req.Password)
	if err != nil {
		if errors.Is(err, ErrCuentaBloqueada) {
			log.Printf("[audit] login bloqueado temporalmente ip=%s", c.ClientIP())
			c.JSON(http.StatusTooManyRequests, gin.H{
				"error": err.Error(),
				"code":  "ACCOUNT_LOCKED",
			})
			return
		}
		if errors.Is(err, ErrCredencialesInvalidas) {
			log.Printf("[audit] login fallido ip=%s", c.ClientIP())
			c.JSON(http.StatusUnauthorized, gin.H{
				"error": err.Error(),
				"code":  "INVALID_CREDENTIALS",
			})
			return
		}
		log.Printf("[cuentas] error en login: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo iniciar sesión"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"token":  token,
		"cuenta": cuenta,
	})
}

func (h *Handler) LogoutHandler(c *gin.Context) {
	if tok, ok := c.Get(ctxTokenKey); ok {
		if s, ok := tok.(string); ok {
			_ = h.Store.Logout(s)
		}
	}
	c.JSON(http.StatusOK, gin.H{"ok": true})
}

// CerrarTodasSesionesHandler revoca todos los tokens Bearer y todas las sesiones de taller de la cuenta (S-29).
func (h *Handler) CerrarTodasSesionesHandler(c *gin.Context) {
	cuenta, ok := DesdeContext(c)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión inválida"})
		return
	}
	n, err := h.Store.RevocarTodasSesiones(cuenta.ID)
	if err != nil {
		log.Printf("[cuentas] error revocando todas las sesiones: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudieron revocar las sesiones"})
		return
	}
	revocadasTaller := shared.Sesiones.RevocarTodasPorCuenta(cuenta.ID)
	if len(revocadasTaller) > 0 && h.OnCerrarSesiones != nil {
		h.OnCerrarSesiones(revocadasTaller)
	}
	log.Printf("[audit] revocacion_global cuenta=%s tokens=%d sesiones_taller=%d", cuenta.ID, n, len(revocadasTaller))
	c.JSON(http.StatusOK, gin.H{
		"ok":             true,
		"tokensRevocados": n,
		"sesionesTallerRevocadas": len(revocadasTaller),
	})
}

func (h *Handler) ObtenerCuentaHandler(c *gin.Context) {
	cuenta, ok := DesdeContext(c)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión inválida"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"cuenta": cuenta})
}

type registrarVehiculoRequest struct {
	VehiculoID string `json:"vehiculoId" binding:"required"`
}

func (h *Handler) RegistrarVehiculoHandler(c *gin.Context) {
	cuenta, ok := DesdeContext(c)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión inválida"})
		return
	}

	var req registrarVehiculoRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "vehiculoId requerido"})
		return
	}

	actualizada, err := h.Store.RegistrarVehiculo(cuenta.ID, req.VehiculoID)
	if err != nil {
		switch {
		case errors.Is(err, ErrCupoVehiculosExcedido):
			c.JSON(http.StatusForbidden, gin.H{
				"error":        err.Error(),
				"code":         "QUOTA_EXCEEDED",
				"plan":         actualizada.Plan,
				"maxVehiculos": actualizada.Entitlements.MaxVehiculos,
				"cuenta":       actualizada,
			})
		case errors.Is(err, ErrVehiculoIDInvalido):
			c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		default:
			log.Printf("[cuentas] error registrando vehículo: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"error": "error registrando vehículo"})
		}
		return
	}

	c.JSON(http.StatusOK, gin.H{"cuenta": actualizada})
}

func (h *Handler) LiberarVehiculoHandler(c *gin.Context) {
	cuenta, ok := DesdeContext(c)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión inválida"})
		return
	}

	vehiculoID := c.Param("id")
	actualizada, err := h.Store.LiberarVehiculo(cuenta.ID, vehiculoID)
	if err != nil {
		switch {
		case errors.Is(err, ErrVehiculoIDInvalido):
			c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		default:
			log.Printf("[cuentas] error liberando vehículo: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"error": "error liberando vehículo"})
		}
		return
	}

	// Revocar sesiones activas asociadas para evitar rotación fraudulenta de cupo.
	revocados := shared.Sesiones.RevocarPorVehiculo(cuenta.ID, vehiculoID)
	if len(revocados) > 0 && h.OnCerrarSesiones != nil {
		h.OnCerrarSesiones(revocados)
	}

	c.JSON(http.StatusOK, gin.H{"cuenta": actualizada})
}

type interesRequest struct {
	Email string `json:"email"`
	Plan  string `json:"plan" binding:"required"`
	Ciclo string `json:"ciclo"`
}

func (h *Handler) RegistrarInteresHandler(c *gin.Context) {
	var req interesRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "plan requerido"})
		return
	}

	cuentaID := ""
	email := req.Email
	if cuenta, ok := DesdeContext(c); ok {
		cuentaID = cuenta.ID
		if strings.TrimSpace(email) == "" {
			email = cuenta.Email
		}
	}

	if err := h.Store.RegistrarInteres(cuentaID, email, req.Plan, req.Ciclo); err != nil {
		switch {
		case errors.Is(err, ErrEmailInvalido),
			errors.Is(err, ErrPlanInvalido),
			errors.Is(err, ErrCicloInvalido):
			c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		default:
			log.Printf("[cuentas] error registrando interés: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo registrar la solicitud"})
		}
		return
	}

	c.JSON(http.StatusCreated, gin.H{"ok": true})
}

// ─────────────────── Backup en la nube (M-2 fase Plus) ───────────────────

// backupNubeRequerido valida que la cuenta tenga el entitlement y que el
// almacén esté configurado. Responde la petición si algo falla.
func (h *Handler) backupNubeRequerido(c *gin.Context) (bool, bool) {
	cuenta, ok := DesdeContext(c)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión inválida"})
		return false, false
	}
	if !cuenta.Entitlements.BackupNube {
		c.JSON(http.StatusForbidden, gin.H{
			"error": "El backup en la nube es parte de CarMain Plus.",
			"code":  "BACKUP_REQUIRES_PLUS",
		})
		return false, false
	}
	if h.Backups == nil {
		c.JSON(http.StatusServiceUnavailable, gin.H{
			"error": "Backup en la nube no configurado en este servidor",
		})
		return false, false
	}
	return true, true
}

// GuardarBackupHandler maneja POST /api/cuenta/backup: guarda el JSON de
// respaldo del garaje del usuario (máx 2 MB).
func (h *Handler) GuardarBackupHandler(c *gin.Context) {
	if _, ok := h.backupNubeRequerido(c); !ok {
		return
	}
	cuenta, _ := DesdeContext(c)

	c.Request.Body = http.MaxBytesReader(c.Writer, c.Request.Body, TamMaxBackupNube)
	data, err := io.ReadAll(c.Request.Body)
	if err != nil || len(data) == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "backup vacío o demasiado grande (máx 2 MB)"})
		return
	}

	if err := h.Backups.Guardar(cuenta.ID, data); err != nil {
		log.Printf("[cuentas] error guardando backup de %s: %v", cuenta.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo guardar el backup"})
		return
	}

	c.JSON(http.StatusCreated, gin.H{
		"ok":         true,
		"tamanoBytes": len(data),
		"guardadoEn": time.Now().UTC(),
	})
}

// ObtenerBackupHandler maneja GET /api/cuenta/backup: retorna el último
// backup guardado del usuario (404 si nunca ha guardado).
func (h *Handler) ObtenerBackupHandler(c *gin.Context) {
	if _, ok := h.backupNubeRequerido(c); !ok {
		return
	}
	cuenta, _ := DesdeContext(c)

	data, err := h.Backups.Leer(cuenta.ID)
	if err != nil {
		log.Printf("[cuentas] error leyendo backup de %s: %v", cuenta.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo leer el backup"})
		return
	}
	if data == nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "no hay backup guardado para tu cuenta"})
		return
	}

	c.Data(http.StatusOK, "application/json", data)
}

// EliminarBackupHandler maneja DELETE /api/cuenta/backup.
func (h *Handler) EliminarBackupHandler(c *gin.Context) {
	if _, ok := h.backupNubeRequerido(c); !ok {
		return
	}
	cuenta, _ := DesdeContext(c)

	if err := h.Backups.Eliminar(cuenta.ID); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo eliminar el backup"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"ok": true})
}
