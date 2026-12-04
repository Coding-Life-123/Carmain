package biblioteca

import (
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/carmain/servidor-go/cuentas"
	"github.com/carmain/servidor-go/relay"
	"github.com/carmain/servidor-go/seguridad"
	"github.com/carmain/servidor-go/shared"
	"github.com/gin-gonic/gin"
)

const (
	minDuracionSesion = 60 * time.Second
	maxDuracionSesion = 7 * 24 * time.Hour
)

type Handler struct {
	Cache   *Cache
	Cuentas *cuentas.Store
	// FB bloquea temporalmente IPs con demasiados códigos/tokens inválidos
	// consecutivos contra los endpoints públicos de sesión (anti-fuerza
	// bruta S-21). Nil = sin bloqueo (tests que no lo necesitan).
	FB *seguridad.FailureBlocker
}

// Umbral anti-fuerza bruta de los endpoints públicos de sesión: 10 fallos
// consecutivos por IP → 15 minutos de bloqueo. Con 31^6 ≈ 887M códigos
// posibles, un ataque distribuido queda en el orden de años por IP.
const (
	fallosBloqueoSesion = 10
	bloqueoSesion       = 15 * time.Minute
)

func NewHandler() *Handler {
	return &Handler{
		Cache: GetCache(),
		FB:    seguridad.NewFailureBlocker(fallosBloqueoSesion, bloqueoSesion),
	}
}

// bloqueadoOFallaSesion centraliza el anti-fuerza bruta de los endpoints
// públicos: reporta si la IP está bloqueada (429) y, si el código/token no
// corresponde a una sesión vigente, registra el fallo (404). Retorna true
// si la petición ya fue respondida y el handler debe cortar.
func (h *Handler) bloqueadoOFallaSesion(c *gin.Context, clave string) bool {
	ip := c.ClientIP()
	if h.FB != nil {
		if bloqueada, restante := h.FB.EstaBloqueada(ip); bloqueada {
			c.Header("Retry-After", strconv.Itoa(int(restante.Seconds())+1))
			c.AbortWithStatusJSON(http.StatusTooManyRequests, gin.H{
				"error": "demasiados intentos fallidos — espera unos minutos",
			})
			return true
		}
	}
	if !shared.Sesiones.ExisteActiva(clave) {
		if h.FB != nil {
			h.FB.RegistrarFallo(ip)
		}
		c.JSON(http.StatusNotFound, gin.H{"error": "sesión inválida o expirada"})
		return true
	}
	if h.FB != nil {
		h.FB.RegistrarExito(ip)
	}
	return false
}

var planCoalescer = NewCoalescer[*shared.PlanMantenimiento]()

type crearSesionRequest struct {
	VehiculoID       string                 `json:"vehiculoId" binding:"required"`
	DuracionSegundos int                    `json:"duracionSegundos"`
	DeviceID         string                 `json:"deviceId,omitempty"`
	Snapshot         map[string]interface{} `json:"snapshot,omitempty"`
}

var (
	combustiblesValidos = map[string]bool{
		"": true, "gasolina": true, "diesel": true, "hibrido": true, "electrico": true, "gas": true,
	}
	transTiposValidos = map[string]bool{
		"": true, "manual": true, "automatica": true, "cvt": true, "dct": true, "automatedManual": true,
	}
)

// verificarAccesoIA exige un plan con IA habilitada (Básico o superior).
// Si el plan actual es Gratis (MaxConsultasIAMes <= 0), responde 403.
func (h *Handler) verificarAccesoIA(c *gin.Context) (string, bool) {
	cuentaAuth, ok := cuentas.DesdeContext(c)
	if !ok {
		return "", true
	}
	if cuentaAuth.Entitlements.MaxConsultasIAMes <= 0 {
		c.JSON(http.StatusForbidden, gin.H{
			"error": "La investigación con IA requiere CarMain Básico o superior.",
			"code":  "IA_REQUIRES_PAID_PLAN",
			"plan":  cuentaAuth.Plan,
		})
		return "", false
	}
	return cuentaAuth.ID, true
}

// verificarCupoIAMiss valida antes de invocar Gemini (cache miss) que la cuenta
// conserve cupo mensual disponible. Responde 429 si se agotó.
func (h *Handler) verificarCupoIAMiss(c *gin.Context, cuentaID string) bool {
	if h.Cuentas == nil || cuentaID == "" {
		return true
	}
	if _, maxMes, ok := h.Cuentas.PuedeConsultarIA(cuentaID); !ok {
		c.JSON(http.StatusTooManyRequests, gin.H{
			"error":             "Alcanzaste el límite mensual de consultas IA de tu plan.",
			"code":              "IA_QUOTA_EXCEEDED",
			"maxConsultasIaMes": maxMes,
		})
		return false
	}
	return true
}

func (h *Handler) registrarUsoIAMiss(cuentaID string) {
	if h.Cuentas != nil && cuentaID != "" {
		_ = h.Cuentas.RegistrarConsultaIA(cuentaID)
	}
}

func (h *Handler) PlanHandler(c *gin.Context) {
	tipoVehiculo := normalizarTipoVehiculo(c.Query("tipoVehiculo"))
	if tipoVehiculo == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "tipoVehiculo inválido"})
		return
	}
	marca := strings.TrimSpace(c.Query("marca"))
	modelo := strings.TrimSpace(c.Query("modelo"))
	anioStr := strings.TrimSpace(c.Query("anio"))
	drivetrain := normalizarDrivetrain(c.Query("drivetrain"))
	motorCodigo := strings.TrimSpace(c.Query("motorCodigo"))
	transCodigo := strings.TrimSpace(c.Query("transCodigo"))
	trim := strings.TrimSpace(c.Query("trim"))

	if marca == "" || modelo == "" || anioStr == "" || drivetrain == "" || motorCodigo == "" || transCodigo == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"error": "parámetros requeridos: marca, modelo, anio, drivetrain, motorCodigo, transCodigo",
		})
		return
	}

	switch drivetrain {
	case "FWD", "RWD", "AWD", "4WD", "CADENA", "CORREA", "CARDAN":
	default:
		c.JSON(http.StatusBadRequest, gin.H{"error": "drivetrain inválido"})
		return
	}

	anio, err := strconv.Atoi(anioStr)
	if err != nil || anio < 1900 || anio > time.Now().Year()+2 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "anio inválido"})
		return
	}

	combustible := strings.TrimSpace(c.Query("combustible"))
	if !combustiblesValidos[combustible] {
		c.JSON(http.StatusBadRequest, gin.H{"error": "combustible inválido"})
		return
	}
	transTipo := strings.TrimSpace(c.Query("transTipo"))
	if !transTiposValidos[transTipo] {
		c.JSON(http.StatusBadRequest, gin.H{"error": "transTipo inválido"})
		return
	}
	aspiracion := truncarStr(c.Query("aspiracion"), 32)
	motorOriginal := strings.TrimSpace(c.Query("motorOriginal"))
	transOriginal := strings.TrimSpace(c.Query("transOriginal"))

	motorEsSwap := c.Query("motorEsSwap") == "true"
	transEsSwap := c.Query("transEsSwap") == "true"

	var cilindradaPtr *float64
	if v, err := strconv.ParseFloat(c.Query("cilindrada"), 64); err == nil && v > 0 && v <= 30 {
		cilindradaPtr = &v
	}
	var cilindrosPtr *int
	if v, err := strconv.Atoi(c.Query("cilindros")); err == nil && v > 0 && v <= 24 {
		cilindrosPtr = &v
	}
	var potenciaPtr *int
	if v, err := strconv.Atoi(c.Query("potenciaHp")); err == nil && v > 0 && v <= 5000 {
		potenciaPtr = &v
	}
	var torquePtr *int
	if v, err := strconv.Atoi(c.Query("torqueNm")); err == nil && v > 0 && v <= 20000 {
		torquePtr = &v
	}
	var marchasPtr *int
	if v, err := strconv.Atoi(c.Query("transMarchas")); err == nil && v > 0 && v <= 24 {
		marchasPtr = &v
	}

	tieneSwaps := motorEsSwap || transEsSwap

	config := shared.ConfigVehiculo{
		TipoVehiculo:  tipoVehiculo,
		Marca:         marca,
		Modelo:        modelo,
		Anio:          anio,
		Trim:          trim,
		Drivetrain:    drivetrain,
		MotorCodigo:   motorCodigo,
		TransCodigo:   transCodigo,
		MotorEsSwap:   motorEsSwap,
		MotorOriginal: motorOriginal,
		TransEsSwap:   transEsSwap,
		TransOriginal: transOriginal,
		Combustible:   combustible,
		Cilindrada:    cilindradaPtr,
		Cilindros:     cilindrosPtr,
		Aspiracion:    aspiracion,
		PotenciaHP:    potenciaPtr,
		TorqueNm:      torquePtr,
		TransTipo:     transTipo,
		TransMarchas:  marchasPtr,
	}

	cuentaID, permitido := h.verificarAccesoIA(c)
	if !permitido {
		return
	}

	if plan := h.Cache.Get(config); plan != nil {
		log.Printf("[audit] plan origin=cache swaps=%t sesiones_activas=%d", tieneSwaps, shared.Sesiones.ContarActivas())
		c.JSON(http.StatusOK, shared.RespuestaPlan{
			Plan:           plan,
			DesdeCache:     true,
			TieneSwaps:     tieneSwaps,
			RequiereReview: false,
		})
		return
	}

	if !h.verificarCupoIAMiss(c, cuentaID) {
		return
	}

	ctx := c.Request.Context()
	type planResultado struct {
		plan       *shared.PlanMantenimiento
		esFallback bool
	}
	_ = planResultado{}

	clave := generarClave(config)
	var esFallback bool
	plan, err := planCoalescer.Do(clave, func() (*shared.PlanMantenimiento, error) {
		p, fb, err := InvestigarPlanCtx(ctx, config)
		esFallback = fb
		if err != nil {
			return nil, err
		}
		if !fb {
			h.Cache.Set(config, p)
			log.Printf("[audit] plan origin=gemini items=%d swaps=%t sesiones_activas=%d", len(p.Items), tieneSwaps, shared.Sesiones.ContarActivas())
		} else {
			log.Printf("[audit] plan origin=fallback swaps=%t sesiones_activas=%d", tieneSwaps, shared.Sesiones.ContarActivas())
		}
		return p, nil
	})
	if err != nil {
		log.Printf("[handler] error investigando plan: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "error generando plan de mantenimiento"})
		return
	}
	h.registrarUsoIAMiss(cuentaID)

	c.JSON(http.StatusOK, shared.RespuestaPlan{
		Plan:           plan,
		DesdeCache:     false,
		TieneSwaps:     tieneSwaps,
		RequiereReview: esFallback,
	})
}

func normalizarTipoVehiculo(s string) string {
	switch strings.ToLower(strings.TrimSpace(s)) {
	case "", "automovil", "automóvil", "auto", "carro", "camioneta":
		return "automovil"
	case "motocicleta", "moto":
		return "motocicleta"
	}
	return ""
}

func normalizarDrivetrain(s string) string {
	switch strings.ToLower(strings.TrimSpace(s)) {
	case "fwd":
		return "FWD"
	case "rwd":
		return "RWD"
	case "awd":
		return "AWD"
	case "4wd", "fourwd":
		return "4WD"
	case "cadena", "chain":
		return "CADENA"
	case "correa", "belt":
		return "CORREA"
	case "cardan", "cardán", "shaft":
		return "CARDAN"
	}
	return s
}

func (h *Handler) CrearSesionHandler(c *gin.Context) {
	cuentaAuth, hayCuenta := cuentas.DesdeContext(c)
	if !hayCuenta {
		c.JSON(http.StatusUnauthorized, gin.H{
			"error": "sesión de cuenta requerida",
			"code":  "AUTH_REQUIRED",
		})
		return
	}

	var req crearSesionRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "solicitud inválida"})
		return
	}
	if len(req.VehiculoID) > 64 || strings.TrimSpace(req.VehiculoID) == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "vehiculoId inválido"})
		return
	}
	if len(req.DeviceID) > 64 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "deviceId excede 64 caracteres"})
		return
	}

	if req.DuracionSegundos < 0 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "duracionSegundos no puede ser negativa"})
		return
	}
	duracion := 24 * time.Hour
	if req.DuracionSegundos > 0 {
		d := time.Duration(req.DuracionSegundos) * time.Second
		if d > maxDuracionSesion {
			c.JSON(http.StatusBadRequest, gin.H{"error": "duracionSegundos excede el máximo permitido de 7 días"})
			return
		}
		if d < minDuracionSesion {
			d = minDuracionSesion
		}
		duracion = d
	}

	sesion, err := shared.Sesiones.CrearParaCuenta(
		"",
		req.VehiculoID,
		cuentaAuth.ID,
		cuentaAuth.Entitlements.MaxSesionesActivas,
		req.DeviceID,
		duracion,
		req.Snapshot,
	)
	if err != nil {
		if errors.Is(err, shared.ErrCupoSesionesExcedido) {
			c.JSON(http.StatusForbidden, gin.H{
				"error":              "Alcanzaste el límite de sesiones activas de tu plan actual. Mejora tu plan para ampliar el cupo.",
				"code":               "QUOTA_EXCEEDED",
				"plan":               cuentaAuth.Plan,
				"maxSesionesActivas": cuentaAuth.Entitlements.MaxSesionesActivas,
			})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo crear la sesión"})
		return
	}

	log.Printf("[handler] sesión creada: codigo=%s cuenta=%s duracion=%v",
		enmascararClave(sesion.Codigo), seguridad.SanitizeLog(cuentaAuth.ID), duracion)

	c.JSON(http.StatusCreated, gin.H{
		"codigo":     sesion.Codigo,
		"tokenLargo": sesion.TokenLargo,
		"expiraEn":   sesion.ExpiraEn,
	})
}

func enmascararClave(clave string) string {
	if len(clave) > 8 {
		return "***" + clave[len(clave)-4:]
	}
	return "***"
}

func (h *Handler) RevocarSesionHandler(c *gin.Context) {
	cuentaAuth, hayCuenta := cuentas.DesdeContext(c)
	if !hayCuenta {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión de cuenta requerida", "code": "AUTH_REQUIRED"})
		return
	}

	codigo := c.Param("codigo")
	if codigo == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "código de sesión requerido"})
		return
	}

	codigoCanonico, encontrada, autorizada := shared.Sesiones.RevocarPorCuenta(codigo, cuentaAuth.ID)
	if !encontrada {
		c.JSON(http.StatusNotFound, gin.H{"error": "sesión no encontrada"})
		return
	}
	if !autorizada {
		c.JSON(http.StatusForbidden, gin.H{"error": "no autorizado para revocar esta sesión"})
		return
	}

	relay.CerrarSesion(codigoCanonico)
	log.Printf("[handler] sesión revocada: %s", enmascararClave(codigoCanonico))
	c.JSON(http.StatusOK, gin.H{"ok": true})
}

// ObtenerSesionPublicaHandler maneja GET /api/sesion/:codigo para la Web del Mecánico.
// Nunca expone tokenLargo cuando se consulta desde fuera.
func (h *Handler) ObtenerSesionPublicaHandler(c *gin.Context) {
	codigo := c.Param("codigo")
	if codigo == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "código de sesión requerido"})
		return
	}

	if h.bloqueadoOFallaSesion(c, codigo) {
		return
	}

	sesion, ok := shared.Sesiones.Validar(codigo)
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"error": "sesión inválida o expirada"})
		return
	}

	c.Header("Cache-Control", "no-store")
	c.Header("Referrer-Policy", "no-referrer")
	c.Header("X-Content-Type-Options", "nosniff")

	c.JSON(http.StatusOK, gin.H{
		"codigo":       sesion.Codigo,
		"vehiculoId":   sesion.VehiculoID,
		"activa":       sesion.Activa,
		"creadaEn":     sesion.CreadaEn,
		"expiraEn":     sesion.ExpiraEn,
		"consultadaEn": sesion.ConsultadaEn,
		"snapshot":     sesion.Snapshot,
		// M-8: cierre del loop — el mecánico ve si su propuesta fue
		// aceptada o rechazada al reabrir el enlace.
		"respuesta": sesion.Respuesta,
	})
}

// EventosSesionPublicaHandler emite eventos SSE en tiempo real para que la
// Web del Mecánico cierre el acceso al instante cuando el dueño revoca la sesión.
func (h *Handler) EventosSesionPublicaHandler(c *gin.Context) {
	codigo := c.Param("codigo")
	if codigo == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "código de sesión requerido"})
		return
	}

	if h.bloqueadoOFallaSesion(c, codigo) {
		return
	}

	codigoCanonico, expiraEn, chRevocacion, cancelar, ok := shared.Sesiones.SuscribirRevocacion(codigo)
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"error": "sesión inválida o expirada"})
		return
	}
	defer cancelar()

	c.Header("Content-Type", "text/event-stream; charset=utf-8")
	c.Header("Cache-Control", "no-cache, no-store, must-revalidate")
	c.Header("X-Accel-Buffering", "no")
	c.Header("Referrer-Policy", "no-referrer")
	c.Header("X-Content-Type-Options", "nosniff")
	c.Status(http.StatusOK)

	rc := http.NewResponseController(c.Writer)
	escribir := func(payload string) bool {
		_ = rc.SetWriteDeadline(time.Now().Add(45 * time.Second))
		if _, err := fmt.Fprint(c.Writer, payload); err != nil {
			return false
		}
		if err := rc.Flush(); err != nil && !errors.Is(err, http.ErrNotSupported) {
			return false
		}
		return true
	}

	if !escribir("event: activa\ndata: {\"activa\":true}\n\n") {
		return
	}

	restante := time.Until(expiraEn)
	if restante < time.Millisecond {
		escribir("event: expirada\ndata: {\"activa\":false}\n\n")
		return
	}

	expiraTimer := time.NewTimer(restante)
	defer expiraTimer.Stop()
	keepalive := time.NewTicker(25 * time.Second)
	defer keepalive.Stop()

	ctx := c.Request.Context()
	for {
		select {
		case <-ctx.Done():
			return
		case <-chRevocacion:
			escribir("event: revocada\ndata: {\"activa\":false}\n\n")
			return
		case <-expiraTimer.C:
			escribir("event: expirada\ndata: {\"activa\":false}\n\n")
			return
		case <-keepalive.C:
			if !shared.Sesiones.ExisteActiva(codigoCanonico) {
				escribir("event: revocada\ndata: {\"activa\":false}\n\n")
				return
			}
			if !escribir(": keepalive\n\n") {
				return
			}
		}
	}
}

// ResponderPropuestaHandler maneja POST /api/sesion/:codigo/respuesta (M-8).
// El dueño informa al taller que su propuesta fue aceptada o rechazada —
// sin esto el mecánico nunca sabe si volver a usar el canal.
func (h *Handler) ResponderPropuestaHandler(c *gin.Context) {
	cuentaAuth, hayCuenta := cuentas.DesdeContext(c)
	if !hayCuenta {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión de cuenta requerida", "code": "AUTH_REQUIRED"})
		return
	}

	codigo := c.Param("codigo")
	if codigo == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "código de sesión requerido"})
		return
	}

	c.Request.Body = http.MaxBytesReader(c.Writer, c.Request.Body, 4<<10)
	var req struct {
		PropuestaID string `json:"propuestaId" binding:"required"`
		Estado      string `json:"estado" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "propuestaId y estado requeridos"})
		return
	}
	req.PropuestaID = strings.TrimSpace(req.PropuestaID)
	if len(req.PropuestaID) > 64 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "propuestaId inválido"})
		return
	}
	if req.Estado != "aceptada" && req.Estado != "rechazada" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "estado debe ser 'aceptada' o 'rechazada'"})
		return
	}

	encontrada, autorizada := shared.Sesiones.GuardarRespuesta(codigo, cuentaAuth.ID,
		shared.RespuestaPropuesta{
			PropuestaID: req.PropuestaID,
			Estado:      req.Estado,
			Respondida:  time.Now().UTC(),
		})
	if !encontrada {
		c.JSON(http.StatusNotFound, gin.H{"error": "sesión no encontrada"})
		return
	}
	if !autorizada {
		c.JSON(http.StatusForbidden, gin.H{"error": "no autorizado para responder en esta sesión"})
		return
	}

	log.Printf("[handler] respuesta '%s' registrada para sesión %s",
		req.Estado, enmascararClave(codigo))
	c.JSON(http.StatusCreated, gin.H{"ok": true})
}

func (h *Handler) EnviarPropuestaMecanicoHandler(c *gin.Context) {
	codigo := c.Param("codigo")
	if codigo == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "código de sesión requerido"})
		return
	}

	// Anti-fuerza bruta antes de leer el body: un buzón lleno NO cuenta
	// como fallo (ExisteActiva valida la sesión, no el depósito).
	if h.bloqueadoOFallaSesion(c, codigo) {
		return
	}

	c.Request.Body = http.MaxBytesReader(c.Writer, c.Request.Body, 64*1024)

	var p shared.PropuestaV1
	dec := json.NewDecoder(c.Request.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&p); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "formato de propuesta inválido"})
		return
	}

	if err := validarPropuestaV1(&p); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	p.RecibidaEn = time.Now().UTC()
	if p.Moneda == "" {
		p.Moneda = "COP"
	}

	// Serializar a mapa limpio para el buzón/relay conservando schema exacto.
	raw, err := json.Marshal(p)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "no se pudo procesar la propuesta"})
		return
	}
	var propuestaMap map[string]interface{}
	_ = json.Unmarshal(raw, &propuestaMap)

	guardado, yaExistia := shared.Sesiones.GuardarPropuesta(codigo, propuestaMap)
	if !guardado {
		c.JSON(http.StatusNotFound, gin.H{"error": "sesión inválida, inactiva o buzón lleno"})
		return
	}

	if yaExistia {
		log.Printf("[handler] propuesta duplicada ignorada para sesión %s", enmascararClave(codigo))
		c.JSON(http.StatusOK, gin.H{"ok": true, "duplicado": true, "mensaje": "propuesta ya registrada"})
		return
	}

	relay.NotificarDueno(codigo, "propuesta_mecanico", propuestaMap)

	log.Printf("[handler] propuesta guardada en buzón para sesión %s", enmascararClave(codigo))
	c.JSON(http.StatusCreated, gin.H{"ok": true, "mensaje": "propuesta guardada exitosamente"})
}

func validarPropuestaV1(p *shared.PropuestaV1) error {
	p.ID = strings.TrimSpace(p.ID)
	if p.ID == "" || len(p.ID) > 64 {
		return errors.New("id de propuesta inválido")
	}
	if p.Kilometraje < 0 || p.Kilometraje > 5000000 {
		return errors.New("kilometraje fuera de rango")
	}
	p.Fecha = strings.TrimSpace(p.Fecha)
	if len(p.Fecha) > 32 {
		return errors.New("fecha inválida")
	}
	if p.Costo != nil && (*p.Costo < 0 || *p.Costo > 999999999) {
		return errors.New("costo fuera de rango")
	}
	if len(p.Notas) > 2000 {
		return errors.New("notas exceden el límite de 2000 caracteres")
	}
	if p.Mecanico != nil {
		p.Mecanico.Taller = truncarStr(p.Mecanico.Taller, 120)
		p.Mecanico.Nombre = truncarStr(p.Mecanico.Nombre, 120)
	}
	if len(p.ItemsRealizados) == 0 || len(p.ItemsRealizados) > 50 {
		return errors.New("itemsRealizados debe contener entre 1 y 50 ítems")
	}
	for i := range p.ItemsRealizados {
		it := &p.ItemsRealizados[i]
		it.Descripcion = truncarStr(it.Descripcion, 240)
		if it.Descripcion == "" {
			return errors.New("cada ítem realizado requiere descripción")
		}
		if !categoriasPlanValidas[it.Categoria] {
			it.Categoria = "inspeccion"
		}
		if !componentesPlanValidos[it.ComponenteAplica] {
			it.ComponenteAplica = "otro"
		}
	}
	if len(p.Adjuntos) > 10 {
		return errors.New("máximo 10 adjuntos por propuesta")
	}
	return nil
}

func (h *Handler) ObtenerPropuestasPendientesHandler(c *gin.Context) {
	cuentaAuth, hayCuenta := cuentas.DesdeContext(c)
	if !hayCuenta {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión de cuenta requerida", "code": "AUTH_REQUIRED"})
		return
	}

	codigo := c.Param("codigo")
	if codigo == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "código de sesión requerido"})
		return
	}

	propuestas, ok, autorizada := shared.Sesiones.ObtenerPropuestasPorCuenta(codigo, cuentaAuth.ID)
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"error": "sesión no encontrada o expirada"})
		return
	}
	if !autorizada {
		c.JSON(http.StatusForbidden, gin.H{"error": "no autorizado para consultar esta sesión"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"codigo":     codigo,
		"propuestas": propuestas,
	})
}

func (h *Handler) ConfirmarPropuestasHandler(c *gin.Context) {
	cuentaAuth, hayCuenta := cuentas.DesdeContext(c)
	if !hayCuenta {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "sesión de cuenta requerida", "code": "AUTH_REQUIRED"})
		return
	}

	codigo := c.Param("codigo")
	if codigo == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "código de sesión requerido"})
		return
	}

	ok, autorizada := shared.Sesiones.ConfirmarPropuestasPorCuenta(codigo, cuentaAuth.ID)
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"error": "sesión no encontrada o inactiva"})
		return
	}
	if !autorizada {
		c.JSON(http.StatusForbidden, gin.H{"error": "no autorizado para confirmar esta sesión"})
		return
	}

	log.Printf("[handler] propuestas confirmadas y buzón vaciado para sesión %s", enmascararClave(codigo))
	c.JSON(http.StatusOK, gin.H{"ok": true})
}
