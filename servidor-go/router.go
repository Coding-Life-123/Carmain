package main

import (
	"log"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/carmain/servidor-go/biblioteca"
	"github.com/carmain/servidor-go/cuentas"
	"github.com/carmain/servidor-go/pagos"
	"github.com/carmain/servidor-go/relay"
	"github.com/carmain/servidor-go/seguridad"
	"github.com/carmain/servidor-go/shared"
	"github.com/carmain/servidor-go/webapp"
	"github.com/carmain/servidor-go/webmecanico"
	"github.com/gin-gonic/gin"
)

// loggerSanitizado registra peticiones HTTP sin exponer query strings (?s=token)
// ni códigos/tokens embebidos en rutas de sesión.
func loggerSanitizado() gin.HandlerFunc {
	return func(c *gin.Context) {
		inicio := time.Now()
		ruta := c.FullPath()
		if ruta == "" {
			// Rutas no registradas (404): enmascarar cualquier token/código
			// que vaya embebido en el path antes de escribir el log.
			ruta = seguridad.EnmascararRutaSensible(c.Request.URL.Path)
		}
		c.Next()
		latencia := time.Since(inicio)
		log.Printf("[http] %s %s -> %d (%v)", c.Request.Method, ruta, c.Writer.Status(), latencia)
	}
}

func proxiesConfiables() []string {
	raw := strings.TrimSpace(os.Getenv("TRUSTED_PROXIES"))
	if raw == "" {
		return []string{"127.0.0.1", "::1"}
	}
	var res []string
	for _, p := range strings.Split(raw, ",") {
		p = strings.TrimSpace(p)
		if p != "" {
			res = append(res, p)
		}
	}
	if len(res) == 0 {
		return []string{"127.0.0.1", "::1"}
	}
	return res
}

func nuevoRouter(apiKey string, rl *seguridad.RateLimiter) *gin.Engine {
	store, _ := cuentas.NewStore("")
	return nuevoRouterConCuentas(apiKey, rl, store)
}

func nuevoRouterConCuentas(apiKey string, rl *seguridad.RateLimiter, store *cuentas.Store) *gin.Engine {
	r := gin.New()
	r.Use(gin.Recovery())
	r.Use(loggerSanitizado())
	r.Use(seguridad.SecurityHeadersMiddleware())

	if err := r.SetTrustedProxies(proxiesConfiables()); err != nil {
		log.Printf("[router] advertencia configurando TrustedProxies: %v", err)
	}

	r.GET("/api/health", func(c *gin.Context) {
		c.JSON(http.StatusOK, gin.H{"status": "ok"})
	})

	h := biblioteca.NewHandler()
	h.Cuentas = store
	ch := cuentas.NewHandler(store)
	ch.OnCerrarSesiones = func(codigos []string) {
		for _, cod := range codigos {
			relay.CerrarSesion(cod)
		}
	}

	// Backup en la nube por cuenta (M-2 Plus): un archivo JSON por cuenta
	// bajo CARMAIN_BACKUP_DIR (los tests lo aíslan con t.Setenv).
	backupDir := strings.TrimSpace(os.Getenv("CARMAIN_BACKUP_DIR"))
	if backupDir == "" {
		backupDir = "data/backups"
	}
	ch.Backups = cuentas.NewBackupStore(backupDir)

	// Suscripciones de pago (Mercado Pago): nil si MP_ACCESS_TOKEN no está
	// configurado — los endpoints responden 503 en ese caso.
	ch.Pagos = pagos.DesdeEnv()
	ch.GooglePlay = pagos.GooglePlayDesdeEnv()
	ch.Mailer = cuentas.MailerDesdeEnv()

	rlSesion := seguridad.NewRateLimiter(30, time.Minute)
	rlRegistro := seguridad.NewRateLimiter(10, time.Hour)
	rlRecuperacion := seguridad.NewRateLimiter(6, 15*time.Minute)
	rlGlobal := seguridad.NewRateLimiter(300, time.Minute)

	shared.Sesiones.IniciarLimpiadorPeriodico(5 * time.Minute)
	if store != nil {
		if admins := cuentas.AdminEmailsDesdeEnv(); len(admins) > 0 {
			store.SetAdminEmails(admins)
		}
		store.IniciarLimpiadorPeriodico(15 * time.Minute)
	}

	// Endpoints públicos de la sesión para la Web del Mecánico
	r.GET("/api/sesion/:codigo", rlSesion.Middleware(), h.ObtenerSesionPublicaHandler)
	r.GET("/api/sesion/:codigo/eventos", rlSesion.Middleware(), h.EventosSesionPublicaHandler)
	r.POST("/api/sesion/:codigo/propuesta", rlSesion.Middleware(), h.EnviarPropuestaMecanicoHandler)

	// Webhook de Mercado Pago (público: MP no puede enviar nuestro
	// X-Api-Key — protegido por la firma HMAC del header x-signature) y
	// página de retorno del checkout (back_url).
	r.POST("/api/webhooks/mercadopago",
		rlSesion.Middleware(),
		seguridad.MaxBodyBytesMiddleware(16<<10),
		ch.WebhookMercadoPagoHandler,
	)
	r.GET("/pagos/resultado", cuentas.PaginaResultadoPago)

	// Webhooks de tienda: RTDN de Google Play (puente Pub/Sub → Cloud
	// Function → aquí, autenticado por token compartido) y App Store
	// Server Notifications V2 (el signedPayload JWS firmado por Apple
	// ES la autenticación).
	r.POST("/api/webhooks/googleplay",
		rlSesion.Middleware(),
		seguridad.MaxBodyBytesMiddleware(16<<10),
		ch.WebhookGooglePlayHandler,
	)
	r.POST("/api/webhooks/appstore",
		rlSesion.Middleware(),
		seguridad.MaxBodyBytesMiddleware(64<<10),
		ch.WebhookAppStoreHandler,
	)

	// Web del Mecánico
	mHandler := webmecanico.Handler()
	r.GET("/m", mHandler)
	r.GET("/m/*path", mHandler)

	// Interfaz Web / PWA del dueño (Flutter Web)
	appHandler := webapp.Handler()
	r.GET("/", func(c *gin.Context) {
		c.Redirect(http.StatusFound, "/app/")
	})
	r.GET("/app", func(c *gin.Context) {
		c.Redirect(http.StatusMovedPermanently, "/app/")
	})
	r.GET("/app/*path", appHandler)

	protegido := r.Group("/")
	protegido.Use(seguridad.APIKeyMiddleware(apiKey))
	{
		api := protegido.Group("/api", rlGlobal.Middleware(), seguridad.CapsMiddleware(64,
			"marca", "modelo", "trim", "codigo", "motorCodigo", "transCodigo", "motorOriginal", "transOriginal"))

		// Catálogo público de planes, precios y límites vigentes (single source of truth)
		api.GET("/planes", ch.ObtenerCatalogoPlanesHandler)

		// Autenticación y gestión de cuentas
		api.POST("/auth/registro",
			seguridad.MaxBodyBytesMiddleware(16<<10),
			rlRegistro.Middleware(),
			ch.RegistroHandler,
		)
		api.POST("/auth/login",
			seguridad.MaxBodyBytesMiddleware(16<<10),
			rlSesion.Middleware(),
			ch.LoginHandler,
		)
		api.POST("/auth/logout", ch.MiddlewareRequerido(), ch.LogoutHandler)
		api.POST("/auth/recuperar/solicitar",
			seguridad.MaxBodyBytesMiddleware(4<<10),
			rlRecuperacion.Middleware(),
			ch.SolicitarResetPasswordHandler,
		)
		api.POST("/auth/recuperar/confirmar",
			seguridad.MaxBodyBytesMiddleware(4<<10),
			rlRecuperacion.Middleware(),
			ch.ConfirmarResetPasswordHandler,
		)
		api.POST("/auth/verificacion/enviar",
			rlRecuperacion.Middleware(),
			ch.MiddlewareRequerido(),
			ch.EnviarVerificacionEmailHandler,
		)
		api.POST("/auth/verificacion/confirmar",
			seguridad.MaxBodyBytesMiddleware(4<<10),
			ch.MiddlewareRequerido(),
			ch.ConfirmarVerificacionEmailHandler,
		)
		api.GET("/cuenta", ch.MiddlewareRequerido(), ch.ObtenerCuentaHandler)
		api.PATCH("/cuenta",
			seguridad.MaxBodyBytesMiddleware(4<<10),
			ch.MiddlewareRequerido(),
			ch.ActualizarCuentaHandler,
		)
		api.POST("/cuenta/password",
			seguridad.MaxBodyBytesMiddleware(4<<10),
			rlSesion.Middleware(),
			ch.MiddlewareRequerido(),
			ch.CambiarPasswordHandler,
		)
		api.DELETE("/cuenta",
			seguridad.MaxBodyBytesMiddleware(4<<10),
			rlSesion.Middleware(),
			ch.MiddlewareRequerido(),
			ch.EliminarCuentaHandler,
		)
		api.DELETE("/cuenta/sesiones", ch.MiddlewareRequerido(), ch.CerrarTodasSesionesHandler)
		api.POST("/cuenta/vehiculos",
			seguridad.MaxBodyBytesMiddleware(8<<10),
			ch.MiddlewareRequerido(),
			ch.RegistrarVehiculoHandler,
		)
		api.DELETE("/cuenta/vehiculos/:id", ch.MiddlewareRequerido(), ch.LiberarVehiculoHandler)
		api.POST("/cuenta/interes",
			seguridad.MaxBodyBytesMiddleware(8<<10),
			rlRegistro.Middleware(),
			ch.MiddlewareRequerido(),
			ch.RegistrarInteresHandler,
		)

		// Backup en la nube (M-2 Plus) — el handler aplica su propio tope
		// de 2 MB y verifica el entitlement BackupNube de la cuenta.
		api.POST("/cuenta/backup", ch.MiddlewareRequerido(), ch.GuardarBackupHandler)
		api.GET("/cuenta/backup", ch.MiddlewareRequerido(), ch.ObtenerBackupHandler)
		api.DELETE("/cuenta/backup", ch.MiddlewareRequerido(), ch.EliminarBackupHandler)

		// Suscripciones de pago (Mercado Pago): iniciar (crea el preapproval
		// y devuelve init_point), verificar ("Ya pagué" — consulta MP en
		// vivo) y cancelar.
		api.POST("/cuenta/suscripcion/iniciar",
			seguridad.MaxBodyBytesMiddleware(4<<10),
			ch.MiddlewareRequerido(),
			ch.IniciarSuscripcionHandler,
		)
		api.GET("/cuenta/suscripcion", ch.MiddlewareRequerido(), ch.VerificarSuscripcionHandler)
		api.DELETE("/cuenta/suscripcion", ch.MiddlewareRequerido(), ch.CancelarSuscripcionHandler)

		// Verificación de compras de tienda: la app envía el purchaseToken
		// (Google Play) o el JWS de la transacción (App Store) y el servidor
		// verifica contra la API/firma correspondiente antes de activar.
		api.POST("/cuenta/suscripcion/google/verificar",
			seguridad.MaxBodyBytesMiddleware(8<<10),
			ch.MiddlewareRequerido(),
			ch.VerificarSuscripcionGoogleHandler,
		)
		api.POST("/cuenta/suscripcion/apple/verificar",
			seguridad.MaxBodyBytesMiddleware(64<<10),
			ch.MiddlewareRequerido(),
			ch.VerificarSuscripcionAppleHandler,
		)

		// Endpoints de IA (protegidos por cuenta autenticada + rate limit)
		api.GET("/plan", ch.MiddlewareRequerido(), rl.Middleware(), h.PlanHandler)
		api.GET("/motorizacion", ch.MiddlewareRequerido(), rl.Middleware(), h.MotorizacionHandler)
		api.GET("/componente", ch.MiddlewareRequerido(), rl.Middleware(), h.ComponenteHandler)

		// Sesiones de taller (protegidas por cuenta autenticada + verificación de ownership)
		api.POST("/sesion",
			seguridad.MaxBodyBytesMiddleware(256<<10),
			rlSesion.Middleware(),
			ch.MiddlewareRequerido(),
			h.CrearSesionHandler,
		)
		api.DELETE("/sesion/:codigo", ch.MiddlewareRequerido(), h.RevocarSesionHandler)
		api.GET("/sesion/:codigo/propuestas", ch.MiddlewareRequerido(), h.ObtenerPropuestasPendientesHandler)
		api.POST("/sesion/:codigo/confirmar", ch.MiddlewareRequerido(), h.ConfirmarPropuestasHandler)
		api.POST("/sesion/:codigo/respuesta", ch.MiddlewareRequerido(), h.ResponderPropuestaHandler)
	}

	// S-24 / P0-7: El relay WebSocket permanece desactivado por defecto mientras la app
	// móvil usa exclusivamente el buzón store-and-forward por HTTPS. Activar solo con ENABLE_RELAY=true.
	if os.Getenv("ENABLE_RELAY") == "true" {
		protegido.GET("/relay", ch.MiddlewareRequerido(), relay.Handler)
	}

	return r
}

func rateLimitProduccion() *seguridad.RateLimiter {
	return seguridad.NewRateLimiter(60, time.Minute)
}
