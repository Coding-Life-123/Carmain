package cuentas

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/carmain/servidor-go/pagos"
	"github.com/carmain/servidor-go/seguridad"
	"github.com/carmain/servidor-go/shared"
	"github.com/gin-gonic/gin"
)

const (
	ctxCuentaKey = "carmain_cuenta"
	ctxTokenKey  = "carmain_auth_token"
)

// Handler expone los endpoints de autenticación, cuentas y cupos.
type Handler struct {
	Store            *Store
	OnCerrarSesiones func(codigos []string)

	// Mailer envía códigos OTP de recuperación/verificación (Resend o DevMailer).
	// Si es nil, los envíos autenticados responden 503 y recuperación mantiene anti-enumeración.
	Mailer Mailer

	// Backups almacena los backups en la nube por cuenta (M-2 Plus).
	// nil = función deshabilitada (503).
	Backups *BackupStore

	// Pagos es el cliente de Mercado Pago Suscripciones. nil = pagos
	// no configurados en este servidor (503 en los endpoints de suscripción).
	Pagos *pagos.ClienteMercadoPago

	// GooglePlay verifica suscripciones contra la Play Developer API.
	// nil = Google Play Billing no configurado (503).
	GooglePlay *pagos.ClienteGooglePlay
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

// ObtenerCatalogoPlanesHandler maneja GET /api/planes: devuelve precios y
// topes vigentes definidos en el servidor para evitar hardcodear límites en la app.
func (h *Handler) ObtenerCatalogoPlanesHandler(c *gin.Context) {
	c.JSON(http.StatusOK, gin.H{
		"planes": CatalogoPublicoPlanes(),
	})
}

// ─────────────────── Recuperación de contraseña y gestión de cuenta ───────────────────

type solicitarResetRequest struct {
	Email string `json:"email" binding:"required"`
}

// SolicitarResetPasswordHandler maneja POST /api/auth/recuperar/solicitar.
// Mantiene respuesta genérica 200 OK siempre (anti-enumeración de correos).
func (h *Handler) SolicitarResetPasswordHandler(c *gin.Context) {
	var req solicitarResetRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "correo electrónico requerido"})
		return
	}
	if h == nil || h.Store == nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "almacén de cuentas no disponible"})
		return
	}

	cuenta, codigo, existe, err := h.Store.SolicitarOTP(req.Email, PropositoResetPassword)
	if err != nil {
		switch {
		case errors.Is(err, ErrEmailInvalido):
			c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
			return
		case errors.Is(err, ErrCooldownOTP):
			// No revelar si el correo existe ni romper flujo: responder 200 genérico.
			c.JSON(http.StatusOK, gin.H{
				"ok":      true,
				"mensaje": "Si el correo está registrado, enviaremos un código de recuperación en unos instantes.",
			})
			return
		default:
			log.Printf("[cuentas] error generando OTP de recuperación: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo procesar la solicitud"})
			return
		}
	}

	if existe {
		if h.Mailer == nil {
			log.Printf("[cuentas] ADVERTENCIA: recuperación solicitada para cuenta=%s pero Mailer (RESEND_API_KEY) no está configurado", cuenta.ID)
		} else {
			mailer := h.Mailer
			go func(emailDestino, nombreDestino, otp string) {
				ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
				defer cancel()
				if errMail := mailer.EnviarCodigoRecuperacion(ctx, emailDestino, nombreDestino, otp, int(ttlCodigoOTP.Minutes())); errMail != nil {
					log.Printf("[cuentas] error enviando correo de recuperación (%s): %v", mailer.Nombre(), errMail)
				}
			}(cuenta.Email, cuenta.Nombre, codigo)
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"ok":      true,
		"mensaje": "Si el correo está registrado, enviaremos un código de recuperación en unos instantes.",
	})
}

type confirmarResetRequest struct {
	Email         string `json:"email" binding:"required"`
	Codigo        string `json:"codigo" binding:"required"`
	NuevaPassword string `json:"nuevaPassword" binding:"required"`
}

// ConfirmarResetPasswordHandler maneja POST /api/auth/recuperar/confirmar.
func (h *Handler) ConfirmarResetPasswordHandler(c *gin.Context) {
	var req confirmarResetRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "correo, código y nueva contraseña requeridos"})
		return
	}

	cuentaID, err := h.Store.ConfirmarResetPassword(req.Email, req.Codigo, req.NuevaPassword)
	if err != nil {
		switch {
		case errors.Is(err, ErrPasswordCorta), errors.Is(err, ErrPasswordMuyLarga):
			c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		case errors.Is(err, ErrCodigoOTPInvalido):
			c.JSON(http.StatusUnauthorized, gin.H{"error": err.Error(), "code": "INVALID_OTP"})
		default:
			log.Printf("[cuentas] error confirmando reset password: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo actualizar la contraseña"})
		}
		return
	}

	revocadasTaller := shared.Sesiones.RevocarTodasPorCuenta(cuentaID)
	if len(revocadasTaller) > 0 && h.OnCerrarSesiones != nil {
		h.OnCerrarSesiones(revocadasTaller)
	}
	log.Printf("[audit] reset_password cuenta=%s sesiones_taller_revocadas=%d", cuentaID, len(revocadasTaller))

	c.JSON(http.StatusOK, gin.H{
		"ok":      true,
		"mensaje": "Contraseña actualizada. Inicia sesión con tu nueva clave.",
	})
}

// EnviarVerificacionEmailHandler maneja POST /api/auth/verificacion/enviar.
func (h *Handler) EnviarVerificacionEmailHandler(c *gin.Context) {
	cuenta, ok := DesdeContext(c)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión inválida"})
		return
	}
	if cuenta.EmailVerificado {
		c.JSON(http.StatusOK, gin.H{"ok": true, "yaVerificado": true})
		return
	}
	if h.Mailer == nil {
		c.JSON(http.StatusServiceUnavailable, gin.H{
			"error": "El envío de correos no está configurado en este servidor.",
			"code":  "MAILER_NO_CONFIGURADO",
		})
		return
	}

	actual, codigo, existe, err := h.Store.SolicitarOTP(cuenta.Email, PropositoVerificarEmail)
	if err != nil {
		if errors.Is(err, ErrCooldownOTP) {
			c.JSON(http.StatusTooManyRequests, gin.H{"error": err.Error(), "code": "OTP_COOLDOWN"})
			return
		}
		log.Printf("[cuentas] error solicitando verificación email: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo generar el código"})
		return
	}
	if !existe {
		c.JSON(http.StatusNotFound, gin.H{"error": "cuenta no encontrada"})
		return
	}

	ctx, cancel := context.WithTimeout(c.Request.Context(), 10*time.Second)
	defer cancel()
	if err := h.Mailer.EnviarCodigoVerificacion(ctx, actual.Email, actual.Nombre, codigo, int(ttlCodigoOTP.Minutes())); err != nil {
		log.Printf("[cuentas] error enviando verificación (%s): %v", h.Mailer.Nombre(), err)
		c.JSON(http.StatusBadGateway, gin.H{"error": "no se pudo enviar el correo de verificación"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"ok": true})
}

type confirmarVerificacionRequest struct {
	Codigo string `json:"codigo" binding:"required"`
}

// ConfirmarVerificacionEmailHandler maneja POST /api/auth/verificacion/confirmar.
func (h *Handler) ConfirmarVerificacionEmailHandler(c *gin.Context) {
	cuenta, ok := DesdeContext(c)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión inválida"})
		return
	}
	var req confirmarVerificacionRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "código requerido"})
		return
	}

	actualizada, err := h.Store.ConfirmarVerificacionEmail(cuenta.ID, req.Codigo)
	if err != nil {
		if errors.Is(err, ErrCodigoOTPInvalido) {
			c.JSON(http.StatusBadRequest, gin.H{"error": err.Error(), "code": "INVALID_OTP"})
			return
		}
		log.Printf("[cuentas] error confirmando verificación email: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo verificar el correo"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"cuenta": actualizada})
}

type actualizarCuentaRequest struct {
	Nombre string `json:"nombre" binding:"required"`
}

// ActualizarCuentaHandler maneja PATCH /api/cuenta para actualizar perfil (nombre).
func (h *Handler) ActualizarCuentaHandler(c *gin.Context) {
	cuenta, ok := DesdeContext(c)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión inválida"})
		return
	}
	var req actualizarCuentaRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "nombre requerido"})
		return
	}

	actualizada, err := h.Store.ActualizarNombre(cuenta.ID, req.Nombre)
	if err != nil {
		if errors.Is(err, ErrNombreInvalido) {
			c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
			return
		}
		log.Printf("[cuentas] error actualizando perfil: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo actualizar el perfil"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"cuenta": actualizada})
}

type cambiarPasswordRequest struct {
	PasswordActual string `json:"passwordActual" binding:"required"`
	NuevaPassword  string `json:"nuevaPassword" binding:"required"`
}

// CambiarPasswordHandler maneja POST /api/cuenta/password.
func (h *Handler) CambiarPasswordHandler(c *gin.Context) {
	cuenta, ok := DesdeContext(c)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión inválida"})
		return
	}
	var req cambiarPasswordRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "contraseña actual y nueva requeridas"})
		return
	}

	tokenActual, _ := c.Get(ctxTokenKey)
	tokStr, _ := tokenActual.(string)
	revocadas, err := h.Store.CambiarPassword(cuenta.ID, req.PasswordActual, req.NuevaPassword, tokStr)
	if err != nil {
		switch {
		case errors.Is(err, ErrPasswordActualIncorrecta):
			c.JSON(http.StatusUnauthorized, gin.H{"error": err.Error(), "code": "INVALID_PASSWORD"})
		case errors.Is(err, ErrPasswordCorta), errors.Is(err, ErrPasswordMuyLarga):
			c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		default:
			log.Printf("[cuentas] error cambiando contraseña: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo cambiar la contraseña"})
		}
		return
	}

	log.Printf("[audit] cambio_password cuenta=%s otras_sesiones_revocadas=%d", cuenta.ID, revocadas)
	c.JSON(http.StatusOK, gin.H{
		"ok":                     true,
		"otrasSesionesRevocadas": revocadas,
	})
}

type eliminarCuentaRequest struct {
	Password string `json:"password" binding:"required"`
}

// EliminarCuentaHandler maneja DELETE /api/cuenta (baja definitiva con confirmación de contraseña).
func (h *Handler) EliminarCuentaHandler(c *gin.Context) {
	cuenta, ok := DesdeContext(c)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión inválida"})
		return
	}
	var req eliminarCuentaRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "contraseña requerida para confirmar"})
		return
	}

	if err := h.Store.EliminarCuenta(cuenta.ID, req.Password); err != nil {
		if errors.Is(err, ErrPasswordActualIncorrecta) {
			c.JSON(http.StatusUnauthorized, gin.H{"error": err.Error(), "code": "INVALID_PASSWORD"})
			return
		}
		log.Printf("[cuentas] error eliminando cuenta %s: %v", cuenta.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo eliminar la cuenta"})
		return
	}

	// Best-effort: cancelar suscripción Mercado Pago si existía, limpiar backup y sesiones taller.
	if cuenta.Suscripcion != nil &&
		cuenta.Suscripcion.Proveedor == ProveedorMercadoPago &&
		cuenta.Suscripcion.PreapprovalID != "" &&
		h.Pagos != nil && h.Pagos.Configurado() {
		if err := h.Pagos.CancelarSuscripcion(cuenta.Suscripcion.PreapprovalID); err != nil {
			log.Printf("[cuentas] advertencia cancelando MP al eliminar cuenta %s: %v", cuenta.ID, err)
		}
	}
	if h.Backups != nil {
		_ = h.Backups.Eliminar(cuenta.ID)
	}
	revocadasTaller := shared.Sesiones.RevocarTodasPorCuenta(cuenta.ID)
	if len(revocadasTaller) > 0 && h.OnCerrarSesiones != nil {
		h.OnCerrarSesiones(revocadasTaller)
	}

	log.Printf("[audit] cuenta_eliminada cuenta=%s", cuenta.ID)
	c.JSON(http.StatusOK, gin.H{"ok": true})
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

// ─────────────────── Suscripciones de pago (Mercado Pago) ───────────────────

// iniciarSuscripcionRequest es el body de POST /api/cuenta/suscripcion/iniciar.
type iniciarSuscripcionRequest struct {
	Plan  string `json:"plan" binding:"required"`
	Ciclo string `json:"ciclo" binding:"required"`
}

// pagosConfigurados valida que Mercado Pago esté disponible. Responde la
// petición si no lo está.
func (h *Handler) pagosConfigurados(c *gin.Context) bool {
	if h == nil || h.Pagos == nil || !h.Pagos.Configurado() {
		c.JSON(http.StatusServiceUnavailable, gin.H{
			"error": "Pagos no configurados en este servidor",
			"code":  "PAGOS_NO_CONFIGURADOS",
		})
		return false
	}
	return true
}

// IniciarSuscripcionHandler maneja POST /api/cuenta/suscripcion/iniciar:
// crea la suscripción en Mercado Pago (status pending) y responde con el
// init_point donde el usuario paga y vincula su tarjeta. El monto NUNCA
// viene del cliente: se resuelve del catálogo server-side.
func (h *Handler) IniciarSuscripcionHandler(c *gin.Context) {
	if !h.pagosConfigurados(c) {
		return
	}
	cuenta, ok := DesdeContext(c)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión inválida"})
		return
	}

	var req iniciarSuscripcionRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "plan y ciclo requeridos"})
		return
	}
	req.Plan = strings.TrimSpace(req.Plan)
	req.Ciclo = strings.TrimSpace(req.Ciclo)

	oferta, valida := CatalogoPlanes(req.Plan, req.Ciclo)
	if !valida {
		c.JSON(http.StatusBadRequest, gin.H{"error": "plan o ciclo inválido"})
		return
	}

	// Sin suscripción duplicada: si ya tiene una viva, no crear otra.
	if h.Store.SuscripcionActiva(cuenta.ID) {
		c.JSON(http.StatusConflict, gin.H{
			"error": "ya tienes una suscripción activa",
			"code":  "SUSCRIPCION_YA_ACTIVA",
		})
		return
	}

	backURL := strings.TrimSpace(os.Getenv("PUBLIC_BASE_URL"))
	sus, err := h.Pagos.CrearSuscripcion(pagos.CrearSuscripcionParams{
		Reason:            "CarMain " + req.Plan + " (" + req.Ciclo + ")",
		ExternalReference: cuenta.ID,
		PayerEmail:        cuenta.Email,
		Monto:             oferta.Monto,
		Frequency:         oferta.Frequency,
		BackURL:           backURL + "/pagos/resultado",
	})
	if err != nil {
		log.Printf("[pagos] error creando suscripción para %s: %v", seguridad.SanitizeLog(cuenta.ID), err)
		c.JSON(http.StatusBadGateway, gin.H{"error": "no se pudo crear la suscripción en Mercado Pago"})
		return
	}

	if err := h.Store.VincularSuscripcion(cuenta.ID, req.Plan, req.Ciclo, ProveedorMercadoPago, sus.ID); err != nil {
		log.Printf("[pagos] error vinculando suscripción %s: %v", seguridad.SanitizeLog(sus.ID), err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo registrar la suscripción"})
		return
	}

	log.Printf("[audit] suscripcion_creada cuenta=%s plan=%s ciclo=%s preapproval=%s",
		seguridad.SanitizeLog(cuenta.ID), req.Plan, req.Ciclo, seguridad.SanitizeLog(sus.ID))

	c.JSON(http.StatusCreated, gin.H{
		"url":           sus.InitPoint,
		"preapprovalId": sus.ID,
		"monto":         oferta.Monto,
		"moneda":        "COP",
	})
}

// VerificarSuscripcionHandler maneja GET /api/cuenta/suscripcion: consulta
// el estado en vivo en Mercado Pago ("Ya pagué"), sincroniza la cuenta y
// devuelve la cuenta actualizada. UX instantánea sin esperar el webhook.
func (h *Handler) VerificarSuscripcionHandler(c *gin.Context) {
	if !h.pagosConfigurados(c) {
		return
	}
	cuenta, ok := DesdeContext(c)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión inválida"})
		return
	}

	sincronizada, err := h.sincronizarCuenta(cuenta.ID)
	if err != nil {
		log.Printf("[pagos] error verificando suscripción de %s: %v",
			seguridad.SanitizeLog(cuenta.ID), err)
		// No es fatal para el usuario: devolver el estado local que tengamos.
		c.JSON(http.StatusOK, gin.H{"cuenta": cuenta, "sincronizada": false})
		return
	}
	c.JSON(http.StatusOK, gin.H{"cuenta": sincronizada, "sincronizada": true})
}

// CancelarSuscripcionHandler maneja DELETE /api/cuenta/suscripcion:
// cancela en Mercado Pago y marca cancelada (entitlements hasta el período
// ya pagado — enfoque honesto).
func (h *Handler) CancelarSuscripcionHandler(c *gin.Context) {
	if !h.pagosConfigurados(c) {
		return
	}
	cuenta, ok := DesdeContext(c)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión inválida"})
		return
	}

	preapprovalID, err := h.Store.PreapprovalDeCuenta(cuenta.ID)
	if err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "no tienes una suscripción para cancelar"})
		return
	}

	// Cancelar en MP primero: si falla, no dejar estados divergentes.
	if err := h.Pagos.CancelarSuscripcion(preapprovalID); err != nil {
		log.Printf("[pagos] error cancelando %s en MP: %v", seguridad.SanitizeLog(preapprovalID), err)
		c.JSON(http.StatusBadGateway, gin.H{"error": "no se pudo cancelar en Mercado Pago — intenta de nuevo"})
		return
	}
	if err := h.Store.CancelarSuscripcion(cuenta.ID); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo actualizar la suscripción"})
		return
	}

	log.Printf("[audit] suscripcion_cancelada cuenta=%s", seguridad.SanitizeLog(cuenta.ID))
	c.JSON(http.StatusOK, gin.H{"ok": true})
}

// WebhookMercadoPagoHandler maneja POST /api/webhooks/mercadopago.
// Público (MP no puede enviar nuestro X-Api-Key): protegido por la firma
// HMAC del header x-signature. Responde siempre 200 tras procesar — los
// reintentos de MP (cada 15 min) no deben duplicar la activación.
func (h *Handler) WebhookMercadoPagoHandler(c *gin.Context) {
	if h == nil || h.Pagos == nil {
		c.JSON(http.StatusServiceUnavailable, gin.H{"error": "pagos no configurados"})
		return
	}

	// El cuerpo crudo es parte del manifiesto de la firma: leerlo entero.
	raw, err := io.ReadAll(c.Request.Body)
	if err != nil || len(raw) == 0 || len(raw) > 16<<10 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "cuerpo inválido"})
		return
	}

	var notif pagos.NotificacionWebhook
	if err := json.Unmarshal(raw, &notif); err != nil || notif.Data.ID == "" {
		// Notificación sin data.id: nada que validar ni procesar.
		c.JSON(http.StatusOK, gin.H{"ok": true})
		return
	}

	if !h.Pagos.ValidarFirmaWebhook(
		c.GetHeader("x-signature"),
		c.GetHeader("x-request-id"),
		notif.Data.ID,
		raw,
	) {
		log.Printf("[pagos] webhook con firma inválida rechazado (data.id=%s)",
			seguridad.SanitizeLog(notif.Data.ID))
		c.JSON(http.StatusUnauthorized, gin.H{"error": "firma inválida"})
		return
	}

	switch notif.Type {
	case "subscription_preapproval":
		h.procesarEventoPreapproval(notif.Data.ID)
	case "subscription_authorized_payment":
		h.procesarEventoPagoAutorizado(notif.Data.ID)
	default:
		// Tópicos que no nos interesan (payment, plans, etc.): confirmar.
	}

	c.JSON(http.StatusOK, gin.H{"ok": true})
}

// procesarEventoPreapproval sincroniza el estado de la suscripción.
func (h *Handler) procesarEventoPreapproval(preapprovalID string) {
	sus, err := h.Pagos.ObtenerPreapproval(preapprovalID)
	if err != nil {
		log.Printf("[pagos] error consultando preapproval %s: %v",
			seguridad.SanitizeLog(preapprovalID), err)
		return
	}
	cuentaID := sus.ExternalReference
	if cuentaID == "" {
		cuentaID, _ = h.Store.BuscarPorPreapproval(preapprovalID)
	}
	if cuentaID == "" {
		log.Printf("[pagos] preapproval %s sin cuenta asociada",
			seguridad.SanitizeLog(preapprovalID))
		return
	}

	switch sus.Status {
	case "authorized":
		if _, err := h.Store.ActivarSuscripcion(cuentaID, "", pagos.ParsearFechaMP(sus.RawNextPayment)); err != nil {
			log.Printf("[pagos] error activando suscripción de %s: %v",
				seguridad.SanitizeLog(cuentaID), err)
		} else {
			log.Printf("[audit] suscripcion_activa cuenta=%s", seguridad.SanitizeLog(cuentaID))
		}
	case "cancelled":
		if err := h.Store.CancelarSuscripcion(cuentaID); err != nil {
			log.Printf("[pagos] error cancelando suscripción de %s: %v",
				seguridad.SanitizeLog(cuentaID), err)
		}
	}
}

// procesarEventoPagoAutorizado refleja cada cobro recurrente: aprobado →
// activa y extiende FechaFin; rechazado → past_due (MP reintenta solo).
// Idempotente por id de pago (los reintentos de webhook no duplican).
func (h *Handler) procesarEventoPagoAutorizado(pagoID string) {
	if h.Store.PagoYaProcesado(pagoID) {
		return
	}
	pago, err := h.Pagos.ObtenerPagoAutorizado(pagoID)
	if err != nil {
		log.Printf("[pagos] error consultando pago %s: %v", seguridad.SanitizeLog(pagoID), err)
		return
	}

	preapprovalID := pago.PreapprovalID
	cuentaID := ""
	if preapprovalID != "" {
		if sus, err := h.Pagos.ObtenerPreapproval(preapprovalID); err == nil {
			cuentaID = sus.ExternalReference
		}
	}
	if cuentaID == "" {
		cuentaID, _ = h.Store.BuscarPorPreapproval(preapprovalID)
	}
	if cuentaID == "" {
		log.Printf("[pagos] pago %s sin cuenta asociada", seguridad.SanitizeLog(pagoID))
		return
	}

	switch pago.Status {
	case "approved", "recurred":
		if _, err := h.Store.ActivarSuscripcion(cuentaID, pagoID, time.Time{}); err != nil {
			log.Printf("[pagos] error activando tras pago de %s: %v",
				seguridad.SanitizeLog(cuentaID), err)
		}
		h.Store.MarcarPagoProcesado(pagoID, time.Now().UTC())
	case "rejected":
		if err := h.Store.MarcarPastDue(cuentaID, pagoID); err != nil {
			log.Printf("[pagos] error marcando past_due a %s: %v",
				seguridad.SanitizeLog(cuentaID), err)
		}
		h.Store.MarcarPagoProcesado(pagoID, time.Now().UTC())
	}
}

// sincronizarCuenta consulta MP por la suscripción de la cuenta y refleja
// el estado. Retorna la cuenta pública actualizada.
func (h *Handler) sincronizarCuenta(cuentaID string) (CuentaPublica, error) {
	preapprovalID, err := h.Store.PreapprovalDeCuenta(cuentaID)
	if err != nil {
		// Sin suscripción: devolver la cuenta tal cual.
		return h.Store.CuentaPorID(cuentaID)
	}
	sus, err := h.Pagos.ObtenerPreapproval(preapprovalID)
	if err != nil {
		return CuentaPublica{}, err
	}

	switch sus.Status {
	case "authorized":
		if _, err := h.Store.ActivarSuscripcion(cuentaID, "", pagos.ParsearFechaMP(sus.RawNextPayment)); err != nil {
			return CuentaPublica{}, err
		}
	case "cancelled":
		if err := h.Store.CancelarSuscripcion(cuentaID); err != nil {
			return CuentaPublica{}, err
		}
	}
	return h.Store.CuentaPorID(cuentaID)
}

// PaginaResultadoPago es el back_url de Mercado Pago: página mínima que
// invita a volver a la app y verificar ("Ya pagué").
func PaginaResultadoPago(c *gin.Context) {
	c.Data(http.StatusOK, "text/html; charset=utf-8", []byte(`<!doctype html>
<html lang="es"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>CarMain · Pago</title>
<style>
body{font-family:-apple-system,system-ui,sans-serif;background:#f2f2f7;color:#1c1c1e;
display:flex;align-items:center;justify-content:center;min-height:100vh;margin:0}
.card{background:#fff;border-radius:16px;padding:32px 28px;max-width:340px;text-align:center;
box-shadow:0 4px 24px rgba(0,0,0,.08)}
h1{font-size:20px;margin:0 0 8px}
p{font-size:14px;color:#666;line-height:1.5;margin:0}
</style></head>
<body><div class="card">
<h1>Pago procesado</h1>
<p>Gracias por tu compra. Vuelve a CarMain y toca <b>"Ya pagué"</b> para
actualizar tu plan.</p>
<p style="margin-top:16px"><a href="/app/" style="display:inline-block;padding:10px 18px;border-radius:10px;background:#1c6e54;color:#fff;text-decoration:none;font-weight:600">Volver a CarMain Web</a></p>
</div></body></html>`))
}

// ─────────────────── Suscripciones de tienda (Google Play / App Store) ───────────────────

// aplicarEstadoGoogle refleja el subscriptionState de la Play Developer
// API en la suscripción de la cuenta.
func (h *Handler) aplicarEstadoGoogle(cuentaID string, sus *pagos.SuscripcionGoogle) error {
	switch sus.Estado {
	case pagos.GPlayActiva, pagos.GPlayCancelada:
		// CANCELED en Google = cancelada pero vigente hasta expiry:
		// los entitlements corren hasta el fin del período pagado.
		_, err := h.Store.ActivarSuscripcion(cuentaID, "", sus.Expira)
		return err
	case pagos.GPlayGracia, pagos.GPlayEnEspera:
		return h.Store.MarcarPastDue(cuentaID, "")
	case pagos.GPlayExpirada, pagos.GPlayPausada:
		return h.Store.EstablecerEstadoSuscripcion(cuentaID, EstadoSuscripcionExpirada)
	case pagos.GPlayPendiente:
		return nil // aún no paga: sin cambio
	default:
		return nil
	}
}

// VerificarSuscripcionGoogleHandler maneja POST /api/cuenta/suscripcion/google/verificar:
// la app Android envía el purchaseToken tras comprar con Play Billing; el
// servidor verifica contra la Play Developer API (nunca confía en el
// cliente) y activa la suscripción.
func (h *Handler) VerificarSuscripcionGoogleHandler(c *gin.Context) {
	if h == nil || h.GooglePlay == nil || !h.GooglePlay.Configurado() {
		c.JSON(http.StatusServiceUnavailable, gin.H{"error": "Google Play Billing no configurado en este servidor"})
		return
	}
	cuenta, ok := DesdeContext(c)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión inválida"})
		return
	}

	var req struct {
		PurchaseToken string `json:"purchaseToken" binding:"required"`
		ProductoID    string `json:"productoId" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "purchaseToken y productoId requeridos"})
		return
	}

	sus, err := h.GooglePlay.VerificarSuscripcion(req.PurchaseToken)
	if err != nil {
		log.Printf("[pagos] google: error verificando compra de %s: %v",
			seguridad.SanitizeLog(cuenta.ID), err)
		c.JSON(http.StatusBadGateway, gin.H{"error": "no se pudo verificar la compra con Google Play"})
		return
	}

	// La compra debe ser de ESTA cuenta (obfuscatedExternalAccountId =
	// cuentaID enviado en applicationUserName al comprar) y del producto
	// declarado — un token ajeno no activa nada.
	if sus.CuentaID != "" && sus.CuentaID != cuenta.ID {
		c.JSON(http.StatusForbidden, gin.H{"error": "la compra no pertenece a esta cuenta"})
		return
	}
	if sus.ProductoID != "" && sus.ProductoID != req.ProductoID {
		c.JSON(http.StatusBadRequest, gin.H{"error": "producto de la compra no coincide"})
		return
	}
	plan, ciclo, valido := PlanPorProductoTienda(req.ProductoID)
	if !valido {
		c.JSON(http.StatusBadRequest, gin.H{"error": "producto no reconocido"})
		return
	}

	// Vincular (si es la primera compra de tienda) y aplicar el estado.
	if !h.Store.SuscripcionActiva(cuenta.ID) {
		if err := h.Store.VincularSuscripcion(cuenta.ID, plan, ciclo, ProveedorGooglePlay, req.PurchaseToken); err != nil {
			// Puede ser pending previa del mismo proveedor: continuar.
			log.Printf("[pagos] google: vinculando %s: %v", seguridad.SanitizeLog(cuenta.ID), err)
		}
	}
	if err := h.aplicarEstadoGoogle(cuenta.ID, sus); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo actualizar la suscripción"})
		return
	}

	log.Printf("[audit] suscripcion_google cuenta=%s estado=%s", seguridad.SanitizeLog(cuenta.ID), sus.Estado)
	pub, _ := h.Store.CuentaPorID(cuenta.ID)
	c.JSON(http.StatusOK, gin.H{"cuenta": pub})
}

// WebhookGooglePlayHandler maneja POST /api/webhooks/googleplay: la
// Cloud Function que puentea el Pub/Sub de RTDN reenvía la notificación.
// Autenticación por token compartido (el puente es el único emisor
// legítimo). "El RTDN es pista, la API es verdad": re-verificar siempre.
func (h *Handler) WebhookGooglePlayHandler(c *gin.Context) {
	if h == nil || h.GooglePlay == nil || !h.GooglePlay.Configurado() {
		c.JSON(http.StatusServiceUnavailable, gin.H{"error": "Google Play Billing no configurado"})
		return
	}
	if !seguridad.TokenConstante(os.Getenv("GOOGLEPLAY_BRIDGE_TOKEN"), c.GetHeader("X-Bridge-Token")) {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "token del puente inválido"})
		return
	}

	var notif pagos.NotificacionRTDN
	if err := c.ShouldBindJSON(&notif); err != nil || notif.Subscription == nil ||
		notif.Subscription.PurchaseToken == "" {
		// Sobre sin subscriptionNotification (test/voided): confirmar.
		c.JSON(http.StatusOK, gin.H{"ok": true})
		return
	}

	// La API es la verdad: re-verificar el estado real.
	sus, err := h.GooglePlay.VerificarSuscripcion(notif.Subscription.PurchaseToken)
	if err != nil {
		log.Printf("[pagos] google RTDN: error verificando token: %v", err)
		c.JSON(http.StatusOK, gin.H{"ok": true}) // confirmar: reintenta MP... el puente
		return
	}
	cuentaID := sus.CuentaID
	if cuentaID == "" {
		cuentaID, _ = h.Store.BuscarPorPreapproval(notif.Subscription.PurchaseToken)
	}
	if cuentaID == "" {
		log.Printf("[pagos] google RTDN sin cuenta asociada (token=%s)",
			seguridad.SanitizeLog(notif.Subscription.PurchaseToken))
		c.JSON(http.StatusOK, gin.H{"ok": true})
		return
	}
	if err := h.aplicarEstadoGoogle(cuentaID, sus); err != nil {
		log.Printf("[pagos] google RTDN: error aplicando estado a %s: %v",
			seguridad.SanitizeLog(cuentaID), err)
	}
	c.JSON(http.StatusOK, gin.H{"ok": true})
}

// aplicarNotificacionApple refleja una App Store Server Notification V2.
func (h *Handler) aplicarNotificacionApple(cuentaID string, notif *pagos.NotificacionAppStore) {
	// El signedTransactionInfo embebido trae la transacción firmada.
	if notif.Data.SignedTransactionInfo == "" {
		return
	}
	tx, err := pagos.ValidarTransaccionApple(notif.Data.SignedTransactionInfo)
	if err != nil {
		log.Printf("[pagos] apple: transacción de notificación inválida: %v", err)
		return
	}
	if tx.AppAccountToken != "" && tx.AppAccountToken != cuentaID {
		log.Printf("[pagos] apple: notificación de otra cuenta, ignorada")
		return
	}

	switch notif.NotificationType {
	case "SUBSCRIBED", "DID_RENEW":
		if _, err := h.Store.ActivarSuscripcion(cuentaID, "", time.UnixMilli(tx.ExpiresDate)); err != nil {
			log.Printf("[pagos] apple: activando %s: %v", seguridad.SanitizeLog(cuentaID), err)
		}
	case "DID_FAIL_TO_RENEW":
		// Con subtype GRACE_PERIOD el plan sigue mientras Apple reintenta.
		if notif.Subtype == "GRACE_PERIOD" {
			_ = h.Store.MarcarPastDue(cuentaID, "")
		} else {
			_ = h.Store.MarcarPastDue(cuentaID, "")
		}
	case "EXPIRED", "GRACE_PERIOD_EXPIRED":
		_ = h.Store.EstablecerEstadoSuscripcion(cuentaID, EstadoSuscripcionExpirada)
	case "REFUND", "REVOKE":
		_ = h.Store.EstablecerEstadoSuscripcion(cuentaID, EstadoSuscripcionCancelada)
	}
}

// VerificarSuscripcionAppleHandler maneja POST /api/cuenta/suscripcion/apple/verificar:
// la app iOS envía el JWS firmado de la transacción de StoreKit 2; el
// servidor valida la cadena x5c contra la raíz de Apple y activa.
func (h *Handler) VerificarSuscripcionAppleHandler(c *gin.Context) {
	cuenta, ok := DesdeContext(c)
	if !ok {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión inválida"})
		return
	}

	var req struct {
		JWS        string `json:"jws" binding:"required"`
		ProductoID string `json:"productoId" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "jws y productoId requeridos"})
		return
	}

	tx, err := pagos.ValidarTransaccionApple(req.JWS)
	if err != nil {
		log.Printf("[pagos] apple: JWS inválido de %s: %v", seguridad.SanitizeLog(cuenta.ID), err)
		c.JSON(http.StatusBadRequest, gin.H{"error": "transacción de App Store inválida"})
		return
	}

	// appAccountToken = cuentaID enviado al comprar: la compra es de ESTA cuenta.
	if tx.AppAccountToken != "" && tx.AppAccountToken != cuenta.ID {
		c.JSON(http.StatusForbidden, gin.H{"error": "la compra no pertenece a esta cuenta"})
		return
	}
	if tx.ProductID != "" && tx.ProductID != req.ProductoID {
		c.JSON(http.StatusBadRequest, gin.H{"error": "producto de la compra no coincide"})
		return
	}
	plan, ciclo, valido := PlanPorProductoTienda(req.ProductoID)
	if !valido {
		c.JSON(http.StatusBadRequest, gin.H{"error": "producto no reconocido"})
		return
	}
	if !tx.Vigente(time.Now()) {
		c.JSON(http.StatusConflict, gin.H{"error": "la transacción no está vigente"})
		return
	}

	if !h.Store.SuscripcionActiva(cuenta.ID) {
		if err := h.Store.VincularSuscripcion(cuenta.ID, plan, ciclo, ProveedorAppStore, tx.OriginalTransactionID); err != nil {
			log.Printf("[pagos] apple: vinculando %s: %v", seguridad.SanitizeLog(cuenta.ID), err)
		}
	}
	if _, err := h.Store.ActivarSuscripcion(cuenta.ID, "", time.UnixMilli(tx.ExpiresDate)); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo activar la suscripción"})
		return
	}

	log.Printf("[audit] suscripcion_apple cuenta=%s", seguridad.SanitizeLog(cuenta.ID))
	pub, _ := h.Store.CuentaPorID(cuenta.ID)
	c.JSON(http.StatusOK, gin.H{"cuenta": pub})
}

// WebhookAppStoreHandler maneja POST /api/webhooks/appstore: App Store
// Server Notifications V2 (signedPayload JWS firmado por Apple — la firma
// ES256 contra la raíz embebida ES la autenticación).
func (h *Handler) WebhookAppStoreHandler(c *gin.Context) {
	var req struct {
		SignedPayload string `json:"signedPayload" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "signedPayload requerido"})
		return
	}

	notif, err := pagos.ValidarNotificacionAppStore(req.SignedPayload)
	if err != nil {
		log.Printf("[pagos] apple webhook: payload inválido: %v", err)
		c.JSON(http.StatusUnauthorized, gin.H{"error": "payload inválido"})
		return
	}

	// Resolver la cuenta desde la transacción embebida (appAccountToken).
	cuentaID := ""
	if notif.Data.SignedTransactionInfo != "" {
		if tx, err := pagos.ValidarTransaccionApple(notif.Data.SignedTransactionInfo); err == nil {
			cuentaID = tx.AppAccountToken
		}
	}
	if cuentaID == "" {
		log.Printf("[pagos] apple webhook %s sin cuenta asociada", notif.NotificationType)
		c.JSON(http.StatusOK, gin.H{"ok": true})
		return
	}

	h.aplicarNotificacionApple(cuentaID, notif)
	c.JSON(http.StatusOK, gin.H{"ok": true})
}
