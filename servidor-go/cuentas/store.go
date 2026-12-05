package cuentas

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"
)

const (
	PlanGratis    = "gratis"
	PlanBasico    = "basico"
	PlanPlus      = "plus"
	PlanTallerPro = "taller_pro"

	CicloMensual = "mensual"
	CicloAnual   = "anual"

	PropositoResetPassword  = "reset_password"
	PropositoVerificarEmail = "verify_email"

	duracionSesion     = 30 * 24 * time.Hour
	ttlCodigoOTP       = 15 * time.Minute
	cooldownCodigoOTP  = 60 * time.Second
	maxIntentosOTP     = 5
	maxIntereses       = 5000
	bcryptCost         = 12
	maxFallosLogin     = 5
	bloqueoBaseLogin   = time.Minute
	bloqueoMaximoLogin = 15 * time.Minute
)

var (
	ErrEmailInvalido            = errors.New("correo electrónico inválido")
	ErrPasswordCorta            = errors.New("la contraseña debe tener al menos 8 caracteres")
	ErrPasswordMuyLarga         = errors.New("la contraseña excede el máximo de 72 bytes")
	ErrEmailYaRegistrado        = errors.New("ya existe una cuenta registrada con ese correo")
	ErrCredencialesInvalidas    = errors.New("correo o contraseña incorrectos")
	ErrCuentaBloqueada          = errors.New("demasiados intentos fallidos; intenta de nuevo en unos minutos")
	ErrCuentaNoEncontrada       = errors.New("cuenta no encontrada")
	ErrPlanInvalido             = errors.New("plan inválido")
	ErrCicloInvalido            = errors.New("ciclo de facturación inválido")
	ErrCupoVehiculosExcedido    = errors.New("alcanzaste el límite de vehículos de tu plan actual")
	ErrVehiculoIDInvalido       = errors.New("vehiculoId inválido")
	ErrNombreInvalido           = errors.New("nombre inválido (máximo 80 caracteres)")
	ErrCodigoOTPInvalido        = errors.New("código inválido o expirado")
	ErrCooldownOTP              = errors.New("espera un momento antes de solicitar otro código")
	ErrPasswordActualIncorrecta = errors.New("la contraseña actual es incorrecta")
)

var emailRegex = regexp.MustCompile(`^[^\s@]+@[^\s@]+\.[^\s@]+$`)

// Entitlements define los topes y capacidades efectivas según el plan.
// 0 en MaxConsultasIAMes significa IA deshabilitada (plan Gratis).
type Entitlements struct {
	MaxVehiculos         int  `json:"maxVehiculos"`
	MaxSesionesActivas   int  `json:"maxSesionesActivas"`
	MaxConsultasIAMes    int  `json:"maxConsultasIaMes"`
	BackupNube           bool `json:"backupNube"`
	ReportePDF           bool `json:"reportePdf"`
	AlertasSwapCompletas bool `json:"alertasSwapCompletas"`
	SelloTaller          bool `json:"selloTaller"`
}

// EntitlementsDePlan devuelve los permisos y topes vigentes para un plan dado.
func EntitlementsDePlan(plan string) Entitlements {
	switch plan {
	case PlanBasico:
		return Entitlements{
			MaxVehiculos:         1,
			MaxSesionesActivas:   1,
			MaxConsultasIAMes:    8,
			BackupNube:           true,
			ReportePDF:           false,
			AlertasSwapCompletas: false,
			SelloTaller:          false,
		}
	case PlanPlus:
		return Entitlements{
			MaxVehiculos:         10,
			MaxSesionesActivas:   10,
			MaxConsultasIAMes:    30,
			BackupNube:           true,
			ReportePDF:           true,
			AlertasSwapCompletas: true,
			SelloTaller:          false,
		}
	case PlanTallerPro:
		return Entitlements{
			MaxVehiculos:         50,
			MaxSesionesActivas:   50,
			MaxConsultasIAMes:    150,
			BackupNube:           true,
			ReportePDF:           true,
			AlertasSwapCompletas: true,
			SelloTaller:          true,
		}
	default:
		return Entitlements{
			MaxVehiculos:         1,
			MaxSesionesActivas:   1,
			MaxConsultasIAMes:    0,
			BackupNube:           false,
			ReportePDF:           false,
			AlertasSwapCompletas: false,
			SelloTaller:          false,
		}
	}
}

// EntitlementsAdmin devuelve permisos sin límite para cuentas administrativas de prueba.
func EntitlementsAdmin() Entitlements {
	return Entitlements{
		MaxVehiculos:         0, // 0 = ilimitado en Store y Flutter
		MaxSesionesActivas:   0, // 0 = ilimitado en shared.Sesiones
		MaxConsultasIAMes:    999999,
		BackupNube:           true,
		ReportePDF:           true,
		AlertasSwapCompletas: true,
		SelloTaller:          true,
	}
}

// Cuenta representa una cuenta persistida en el servidor (uso interno).
type Cuenta struct {
	ID              string       `json:"id"`
	Email           string       `json:"email"`
	Nombre          string       `json:"nombre"`
	PasswordHash    string       `json:"passwordHash"`
	EmailVerificado bool         `json:"emailVerificado,omitempty"`
	EsAdmin         bool         `json:"esAdmin,omitempty"`
	Plan            string       `json:"plan"`
	Ciclo           string       `json:"ciclo"`
	VehiculoIDs     []string     `json:"vehiculoIds"`
	ConsultasIAMes  int          `json:"consultasIaMes,omitempty"`
	MesConsultasIA  string       `json:"mesConsultasIa,omitempty"`
	Suscripcion     *Suscripcion `json:"suscripcion,omitempty"`
	CreadaEn        time.Time    `json:"creadaEn"`
	ActualizadaEn   time.Time    `json:"actualizadaEn"`
}

// Estados de la suscripción de pago (Mercado Pago).
const (
	EstadoSuscripcionActiva    = "activa"
	EstadoSuscripcionPastDue   = "past_due"
	EstadoSuscripcionCancelada = "cancelada"
	EstadoSuscripcionExpirada  = "expirada"
)

// graciaPastDue es cuánto conserva los entitlements una suscripción tras
// un cobro rechazado: Mercado Pago reintenta automáticamente, y el usuario
// tiene esta ventana para actualizar su medio de pago.
const graciaPastDue = 3 * 24 * time.Hour

// Proveedores de suscripción.
const (
	ProveedorMercadoPago = "mercadopago"
	ProveedorGooglePlay  = "google_play"
	ProveedorAppStore    = "app_store"
)

// Suscripcion es el estado de la suscripción de pago de la cuenta.
// El ciclo de cobro lo maneja el proveedor (cobros automáticos con
// reintentos); el servidor solo refleja y deriva los entitlements.
type Suscripcion struct {
	Estado              string    `json:"estado"`                // activa | past_due | cancelada | expirada
	Plan                string    `json:"plan"`                  // plus | taller_pro
	Ciclo               string    `json:"ciclo"`                 // mensual | anual
	Proveedor           string    `json:"proveedor,omitempty"`   // mercadopago | google_play | app_store
	PreapprovalID       string    `json:"preapprovalId"`         // id en el proveedor (preapproval MP / purchaseToken Google / originalTransactionId Apple)
	FechaFin            time.Time `json:"fechaFin"`              // fin del período pagado
	UltimoPagoID        string    `json:"ultimoPagoId,omitempty"` // último evento de pago visto (idempotencia)
	UltimaActualizacion time.Time `json:"ultimaActualizacion"`
}

// planEfectivo deriva el plan vigente: la suscripción de pago manda
// mientras esté activa o en gracia past_due (la degradación past_due →
// expirada la hace ExpirarSuscripciones); sin suscripción decide el campo
// Plan (cuentas seed de desarrollo, que siguen funcionando igual).
func (c Cuenta) planEfectivo() string {
	if s := c.Suscripcion; s != nil {
		switch s.Estado {
		case EstadoSuscripcionActiva, EstadoSuscripcionPastDue:
			return s.Plan
		}
	}
	return c.Plan
}

// CuentaPublica es la vista segura enviada al cliente (sin passwordHash).
type CuentaPublica struct {
	ID              string       `json:"id"`
	Email           string       `json:"email"`
	Nombre          string       `json:"nombre"`
	EmailVerificado bool         `json:"emailVerificado"`
	EsAdmin         bool         `json:"esAdmin,omitempty"`
	Plan            string       `json:"plan"`
	Ciclo           string       `json:"ciclo"`
	VehiculoIDs     []string     `json:"vehiculoIds"`
	Entitlements    Entitlements `json:"entitlements"`
	Suscripcion     *Suscripcion `json:"suscripcion,omitempty"`
	CreadaEn        time.Time    `json:"creadaEn"`
	ActualizadaEn   time.Time    `json:"actualizadaEn"`
}

func (c Cuenta) aPublica() CuentaPublica {
	return c.aPublicaWithAdmin(c.EsAdmin)
}

func (c Cuenta) aPublicaWithAdmin(esAdmin bool) CuentaPublica {
	ids := make([]string, len(c.VehiculoIDs))
	copy(ids, c.VehiculoIDs)
	plan := c.planEfectivo()
	ent := EntitlementsDePlan(plan)
	if esAdmin {
		ent = EntitlementsAdmin()
		plan = PlanTallerPro
	}
	return CuentaPublica{
		ID:              c.ID,
		Email:           c.Email,
		Nombre:          c.Nombre,
		EmailVerificado: c.EmailVerificado,
		EsAdmin:         esAdmin,
		Plan:            plan,
		Ciclo:           c.Ciclo,
		VehiculoIDs:     ids,
		Entitlements:    ent,
		Suscripcion:     c.Suscripcion,
		CreadaEn:        c.CreadaEn,
		ActualizadaEn:   c.ActualizadaEn,
	}
}

// SesionToken almacena únicamente el hash SHA-256 del token Bearer.
type SesionToken struct {
	TokenHash string    `json:"tokenHash,omitempty"`
	Token     string    `json:"token,omitempty"` // solo compatibilidad de migración al cargar JSON antiguo
	CuentaID  string    `json:"cuentaId"`
	ExpiraEn  time.Time `json:"expiraEn"`
}

type InteresPlan struct {
	ID             string    `json:"id"`
	CuentaID       string    `json:"cuentaId,omitempty"`
	Email          string    `json:"email"`
	PlanSolicitado string    `json:"planSolicitado"`
	Ciclo          string    `json:"ciclo"`
	CreadaEn       time.Time `json:"creadaEn"`
}

// TokenOTP almacena el hash de un código OTP temporal (recuperación o verificación).
type TokenOTP struct {
	CuentaID         string    `json:"cuentaId"`
	Email            string    `json:"email"`
	Proposito        string    `json:"proposito"`
	CodigoHash       string    `json:"codigoHash"`
	ExpiraEn         time.Time `json:"expiraEn"`
	IntentosFallidos int       `json:"intentosFallidos,omitempty"`
	CreadoEn         time.Time `json:"creadoEn"`
}

type archivoEstado struct {
	Cuentas   map[string]Cuenta      `json:"cuentas"`
	Sesiones  map[string]SesionToken `json:"sesiones"`
	Intereses []InteresPlan          `json:"intereses,omitempty"`
	// PagosProcesados es el guard de idempotencia de webhooks de Mercado
	// Pago: MP reintenta cada 15 min y la activación debe ocurrir una vez.
	PagosProcesados map[string]time.Time `json:"pagosProcesados,omitempty"`
	TokensOTP       map[string]TokenOTP  `json:"tokensOtp,omitempty"`
}

type intentoLogin struct {
	fallos         int
	bloqueadoHasta time.Time
}

// Store administra cuentas, tokens hasheados, OTPs e intereses con respaldo JSON atómico.
type Store struct {
	mu              sync.RWMutex
	rutaArchivo     string
	cuentas         map[string]Cuenta      // id -> Cuenta
	porEmail        map[string]string      // email normalizado -> id
	sesiones        map[string]SesionToken // tokenHash -> SesionToken
	intereses       []InteresPlan
	pagosProcesados map[string]time.Time    // pagoID -> cuándo (idempotencia webhooks MP)
	tokensOTP       map[string]TokenOTP     // proposito:email -> TokenOTP
	fallosLogin     map[string]*intentoLogin // email normalizado -> estado lockout (RAM)
	adminEmails     map[string]bool         // emails marcados admin vía env ADMIN_EMAILS
}

func hashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

func otpKey(proposito, emailNorm string) string {
	return proposito + ":" + emailNorm
}

// NewStore inicializa el almacén cargando desde rutaArchivo si existe.
func NewStore(rutaArchivo string) (*Store, error) {
	s := &Store{
		rutaArchivo:     rutaArchivo,
		cuentas:         make(map[string]Cuenta),
		porEmail:        make(map[string]string),
		sesiones:        make(map[string]SesionToken),
		intereses:       make([]InteresPlan, 0),
		pagosProcesados: make(map[string]time.Time),
		tokensOTP:       make(map[string]TokenOTP),
		fallosLogin:     make(map[string]*intentoLogin),
		adminEmails:     make(map[string]bool),
	}
	if rutaArchivo == "" {
		return s, nil
	}

	if fi, err := os.Lstat(rutaArchivo); err == nil && fi.Mode()&os.ModeSymlink != 0 {
		return nil, errors.New("el archivo de cuentas no puede ser un enlace simbólico")
	}

	raw, err := os.ReadFile(rutaArchivo)
	if err != nil {
		if os.IsNotExist(err) {
			return s, nil
		}
		return nil, err
	}
	if len(strings.TrimSpace(string(raw))) == 0 {
		return s, nil
	}

	var est archivoEstado
	if err := json.Unmarshal(raw, &est); err != nil {
		return nil, err
	}
	for id, c := range est.Cuentas {
		emailNorm := normalizarEmail(c.Email)
		c.Email = emailNorm
		if c.VehiculoIDs == nil {
			c.VehiculoIDs = []string{}
		}
		s.cuentas[id] = c
		s.porEmail[emailNorm] = id
	}
	ahora := time.Now().UTC()
	migro := false
	for key, ses := range est.Sesiones {
		if !ahora.Before(ses.ExpiraEn) {
			migro = true
			continue
		}
		th := ses.TokenHash
		if th == "" && ses.Token != "" {
			th = hashToken(ses.Token)
			migro = true
		} else if th == "" {
			th = key
		}
		ses.TokenHash = th
		ses.Token = ""
		s.sesiones[th] = ses
	}
	s.intereses = est.Intereses
	s.pagosProcesados = est.PagosProcesados
	if s.pagosProcesados == nil {
		s.pagosProcesados = make(map[string]time.Time)
	}
	for k, tok := range est.TokensOTP {
		if ahora.Before(tok.ExpiraEn) && tok.IntentosFallidos < maxIntentosOTP {
			s.tokensOTP[k] = tok
		} else {
			migro = true
		}
	}
	if migro {
		s.mu.Lock()
		_ = s.guardarLocked()
		s.mu.Unlock()
	}
	return s, nil
}

// SetAdminEmails configura correos con privilegios administrativos sin límites
// desde configuración de servidor (ej. ADMIN_EMAILS).
func (s *Store) SetAdminEmails(emails []string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.adminEmails = make(map[string]bool)
	for _, e := range emails {
		norm := normalizarEmail(e)
		if norm != "" {
			s.adminEmails[norm] = true
		}
	}
}

// AdminEmailsDesdeEnv parsea ADMIN_EMAILS separada por comas.
func AdminEmailsDesdeEnv() []string {
	raw := strings.TrimSpace(os.Getenv("ADMIN_EMAILS"))
	if raw == "" {
		return nil
	}
	var out []string
	for _, parte := range strings.Split(raw, ",") {
		norm := normalizarEmail(parte)
		if norm != "" {
			out = append(out, norm)
		}
	}
	return out
}

func (s *Store) esAdminLocked(c Cuenta) bool {
	if c.EsAdmin {
		return true
	}
	return s.adminEmails[normalizarEmail(c.Email)]
}

func (s *Store) aPublicaLocked(c Cuenta) CuentaPublica {
	return c.aPublicaWithAdmin(s.esAdminLocked(c))
}

func (s *Store) entitlementsCuentaLocked(c Cuenta) Entitlements {
	if s.esAdminLocked(c) {
		return EntitlementsAdmin()
	}
	return EntitlementsDePlan(c.planEfectivo())
}

func normalizarEmail(email string) string {
	return strings.ToLower(strings.TrimSpace(email))
}

func validarPassword(password string) error {
	if len(password) < 8 {
		return ErrPasswordCorta
	}
	if len([]byte(password)) > 72 {
		return ErrPasswordMuyLarga
	}
	return nil
}

func validarPlan(plan string) bool {
	return plan == PlanGratis || plan == PlanBasico || plan == PlanPlus || plan == PlanTallerPro
}

func validarCiclo(ciclo string) bool {
	return ciclo == CicloMensual || ciclo == CicloAnual
}

func generarTokenAleatorio() (string, error) {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return hex.EncodeToString(b), nil
}

// purgarSesionesExpiradasLocked limpia sesiones y códigos OTP vencidos con el lock de escritura tomado.
func (s *Store) purgarSesionesExpiradasLocked(ahora time.Time) {
	for th, ses := range s.sesiones {
		if !ahora.Before(ses.ExpiraEn) {
			delete(s.sesiones, th)
		}
	}
	for k, tok := range s.tokensOTP {
		if !ahora.Before(tok.ExpiraEn) || tok.IntentosFallidos >= maxIntentosOTP {
			delete(s.tokensOTP, k)
		}
	}
}

// IniciarLimpiadorPeriodico elimina sesiones vencidas y pagos procesados
// antiguos (>90 días) en memoria y disco cada intervalo.
func (s *Store) IniciarLimpiadorPeriodico(intervalo time.Duration) {
	ticker := time.NewTicker(intervalo)
	go func() {
		for range ticker.C {
			s.mu.Lock()
			antes := len(s.sesiones) + len(s.tokensOTP)
			s.purgarSesionesExpiradasLocked(time.Now().UTC())
			s.purgarPagosProcesadosLocked(time.Now().UTC())
			if len(s.sesiones)+len(s.tokensOTP) != antes {
				_ = s.guardarLocked()
			}
			s.mu.Unlock()
		}
	}()
}

// purgarPagosProcesadosLocked poda el guard de idempotencia de webhooks:
// un pago de hace más de 90 días no puede volver a notificarse.
// Llamado con s.mu tomado.
func (s *Store) purgarPagosProcesadosLocked(ahora time.Time) {
	const retencion = 90 * 24 * time.Hour
	for id, cuando := range s.pagosProcesados {
		if ahora.Sub(cuando) > retencion {
			delete(s.pagosProcesados, id)
		}
	}
}

// guardarLocked persiste el estado en disco de forma atómica con permisos estrictos 0700/0600.
// Debe llamarse con s.mu tomado en escritura.
func (s *Store) guardarLocked() error {
	if s.rutaArchivo == "" {
		return nil
	}
	if fi, err := os.Lstat(s.rutaArchivo); err == nil && fi.Mode()&os.ModeSymlink != 0 {
		return errors.New("el archivo de cuentas no puede ser un enlace simbólico")
	}
	dir := filepath.Dir(s.rutaArchivo)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	_ = os.Chmod(dir, 0o700)

	s.purgarSesionesExpiradasLocked(time.Now().UTC())

	est := archivoEstado{
		Cuentas:         s.cuentas,
		Sesiones:        s.sesiones,
		Intereses:       s.intereses,
		PagosProcesados: s.pagosProcesados,
		TokensOTP:       s.tokensOTP,
	}
	data, err := json.MarshalIndent(est, "", "  ")
	if err != nil {
		return err
	}

	tmpFile, err := os.CreateTemp(dir, ".cuentas-*.tmp")
	if err != nil {
		return err
	}
	tmpPath := tmpFile.Name()
	cleanup := func() {
		_ = tmpFile.Close()
		_ = os.Remove(tmpPath)
	}
	if err := tmpFile.Chmod(0o600); err != nil {
		cleanup()
		return err
	}
	if _, err := tmpFile.Write(data); err != nil {
		cleanup()
		return err
	}
	if err := tmpFile.Sync(); err != nil {
		cleanup()
		return err
	}
	if err := tmpFile.Close(); err != nil {
		_ = os.Remove(tmpPath)
		return err
	}
	if err := os.Rename(tmpPath, s.rutaArchivo); err != nil {
		_ = os.Remove(tmpPath)
		return err
	}
	_ = os.Chmod(s.rutaArchivo, 0o600)
	return nil
}

// Registrar crea una nueva cuenta en el plan Gratis y abre su primera sesión.
func (s *Store) Registrar(email, password, nombre string) (CuentaPublica, string, error) {
	return s.crearCuentaConSesion(email, password, nombre, PlanGratis, CicloMensual)
}

// ExisteEmail indica si ya existe una cuenta registrada para ese correo.
func (s *Store) ExisteEmail(email string) bool {
	s.mu.RLock()
	defer s.mu.RUnlock()
	_, ok := s.porEmail[normalizarEmail(email)]
	return ok
}

// AsegurarCuentaSemilla crea o actualiza una cuenta de prueba en el plan indicado.
func (s *Store) AsegurarCuentaSemilla(email, password, nombre, plan, ciclo string) (CuentaPublica, error) {
	emailNorm := normalizarEmail(email)
	if !emailRegex.MatchString(emailNorm) {
		return CuentaPublica{}, ErrEmailInvalido
	}
	if err := validarPassword(password); err != nil {
		return CuentaPublica{}, err
	}
	if !validarPlan(plan) {
		return CuentaPublica{}, ErrPlanInvalido
	}
	if ciclo == "" {
		ciclo = CicloMensual
	}
	if !validarCiclo(ciclo) {
		return CuentaPublica{}, ErrCicloInvalido
	}

	hash, err := bcrypt.GenerateFromPassword([]byte(password), bcryptCost)
	if err != nil {
		return CuentaPublica{}, err
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	ahora := time.Now().UTC()
	if id, existe := s.porEmail[emailNorm]; existe {
		prev := s.cuentas[id]
		c := prev
		c.Nombre = strings.TrimSpace(nombre)
		c.PasswordHash = string(hash)
		c.Plan = plan
		c.Ciclo = ciclo
		c.ActualizadaEn = ahora
		s.cuentas[id] = c
		if err := s.guardarLocked(); err != nil {
			s.cuentas[id] = prev
			return CuentaPublica{}, err
		}
		return s.aPublicaLocked(c), nil
	}

	c := Cuenta{
		ID:            uuid.NewString(),
		Email:         emailNorm,
		Nombre:        strings.TrimSpace(nombre),
		PasswordHash:  string(hash),
		Plan:          plan,
		Ciclo:         ciclo,
		VehiculoIDs:   []string{},
		CreadaEn:      ahora,
		ActualizadaEn: ahora,
	}
	s.cuentas[c.ID] = c
	s.porEmail[emailNorm] = c.ID
	if err := s.guardarLocked(); err != nil {
		delete(s.cuentas, c.ID)
		delete(s.porEmail, emailNorm)
		return CuentaPublica{}, err
	}
	return s.aPublicaLocked(c), nil
}

// AsegurarCuentaAdmin crea o actualiza una cuenta administrativa sin límites.
func (s *Store) AsegurarCuentaAdmin(email, password, nombre string) (CuentaPublica, error) {
	emailNorm := normalizarEmail(email)
	if !emailRegex.MatchString(emailNorm) {
		return CuentaPublica{}, ErrEmailInvalido
	}
	if err := validarPassword(password); err != nil {
		return CuentaPublica{}, err
	}
	hash, err := bcrypt.GenerateFromPassword([]byte(password), bcryptCost)
	if err != nil {
		return CuentaPublica{}, err
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	ahora := time.Now().UTC()
	if id, existe := s.porEmail[emailNorm]; existe {
		prev := s.cuentas[id]
		c := prev
		c.Nombre = strings.TrimSpace(nombre)
		c.PasswordHash = string(hash)
		c.EsAdmin = true
		c.EmailVerificado = true
		c.Plan = PlanTallerPro
		c.Ciclo = CicloAnual
		c.ActualizadaEn = ahora
		s.cuentas[id] = c
		if err := s.guardarLocked(); err != nil {
			s.cuentas[id] = prev
			return CuentaPublica{}, err
		}
		return s.aPublicaLocked(c), nil
	}

	c := Cuenta{
		ID:              uuid.NewString(),
		Email:           emailNorm,
		Nombre:          strings.TrimSpace(nombre),
		PasswordHash:    string(hash),
		EsAdmin:         true,
		EmailVerificado: true,
		Plan:            PlanTallerPro,
		Ciclo:           CicloAnual,
		VehiculoIDs:     []string{},
		CreadaEn:        ahora,
		ActualizadaEn:   ahora,
	}
	s.cuentas[c.ID] = c
	s.porEmail[emailNorm] = c.ID
	if err := s.guardarLocked(); err != nil {
		delete(s.cuentas, c.ID)
		delete(s.porEmail, emailNorm)
		return CuentaPublica{}, err
	}
	return s.aPublicaLocked(c), nil
}

func (s *Store) crearCuentaConSesion(email, password, nombre, plan, ciclo string) (CuentaPublica, string, error) {
	emailNorm := normalizarEmail(email)
	if !emailRegex.MatchString(emailNorm) {
		return CuentaPublica{}, "", ErrEmailInvalido
	}
	if err := validarPassword(password); err != nil {
		return CuentaPublica{}, "", err
	}
	if !validarPlan(plan) {
		return CuentaPublica{}, "", ErrPlanInvalido
	}
	if !validarCiclo(ciclo) {
		ciclo = CicloMensual
	}

	hash, err := bcrypt.GenerateFromPassword([]byte(password), bcryptCost)
	if err != nil {
		return CuentaPublica{}, "", err
	}
	tok, err := generarTokenAleatorio()
	if err != nil {
		return CuentaPublica{}, "", err
	}
	th := hashToken(tok)

	s.mu.Lock()
	defer s.mu.Unlock()

	if _, existe := s.porEmail[emailNorm]; existe {
		return CuentaPublica{}, "", ErrEmailYaRegistrado
	}

	ahora := time.Now().UTC()
	nombreLimpio := strings.TrimSpace(nombre)
	if nombreLimpio == "" {
		nombreLimpio = strings.Split(emailNorm, "@")[0]
	}

	c := Cuenta{
		ID:            uuid.NewString(),
		Email:         emailNorm,
		Nombre:        nombreLimpio,
		PasswordHash:  string(hash),
		Plan:          plan,
		Ciclo:         ciclo,
		VehiculoIDs:   []string{},
		CreadaEn:      ahora,
		ActualizadaEn: ahora,
	}
	s.cuentas[c.ID] = c
	s.porEmail[emailNorm] = c.ID
	s.sesiones[th] = SesionToken{
		TokenHash: th,
		CuentaID:  c.ID,
		ExpiraEn:  ahora.Add(duracionSesion),
	}

	if err := s.guardarLocked(); err != nil {
		delete(s.cuentas, c.ID)
		delete(s.porEmail, emailNorm)
		delete(s.sesiones, th)
		return CuentaPublica{}, "", err
	}
	return s.aPublicaLocked(c), tok, nil
}

// Login verifica credenciales (con lockout exponencial por cuenta y re-hash transparente
// a bcrypt cost 12) y devuelve la cuenta pública junto con un nuevo token Bearer.
func (s *Store) Login(email, password string) (CuentaPublica, string, error) {
	emailNorm := normalizarEmail(email)
	if !emailRegex.MatchString(emailNorm) || password == "" || len([]byte(password)) > 72 {
		return CuentaPublica{}, "", ErrCredencialesInvalidas
	}

	ahora := time.Now().UTC()
	s.mu.RLock()
	if est, existeFallo := s.fallosLogin[emailNorm]; existeFallo && ahora.Before(est.bloqueadoHasta) {
		s.mu.RUnlock()
		return CuentaPublica{}, "", ErrCuentaBloqueada
	}
	id, ok := s.porEmail[emailNorm]
	var c Cuenta
	if ok {
		c = s.cuentas[id]
	}
	s.mu.RUnlock()

	if !ok {
		return CuentaPublica{}, "", ErrCredencialesInvalidas
	}
	if err := bcrypt.CompareHashAndPassword([]byte(c.PasswordHash), []byte(password)); err != nil {
		s.mu.Lock()
		est, existeFallo := s.fallosLogin[emailNorm]
		if !existeFallo {
			est = &intentoLogin{}
			s.fallosLogin[emailNorm] = est
		}
		est.fallos++
		if est.fallos >= maxFallosLogin {
			exp := est.fallos - maxFallosLogin
			if exp > 4 {
				exp = 4
			}
			dur := bloqueoBaseLogin << exp
			if dur > bloqueoMaximoLogin {
				dur = bloqueoMaximoLogin
			}
			est.bloqueadoHasta = time.Now().UTC().Add(dur)
		}
		s.mu.Unlock()
		return CuentaPublica{}, "", ErrCredencialesInvalidas
	}

	// Re-hash transparente a bcryptCost (12) si el hash antiguo tenía cost menor (S-30).
	var nuevoHash string
	if costActual, errCost := bcrypt.Cost([]byte(c.PasswordHash)); errCost == nil && costActual < bcryptCost {
		if h, errGen := bcrypt.GenerateFromPassword([]byte(password), bcryptCost); errGen == nil {
			nuevoHash = string(h)
		}
	}

	tok, err := generarTokenAleatorio()
	if err != nil {
		return CuentaPublica{}, "", err
	}
	th := hashToken(tok)

	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.fallosLogin, emailNorm)
	prevCuenta := s.cuentas[c.ID]
	if nuevoHash != "" {
		actualizada := prevCuenta
		actualizada.PasswordHash = nuevoHash
		actualizada.ActualizadaEn = time.Now().UTC()
		s.cuentas[c.ID] = actualizada
	}
	s.sesiones[th] = SesionToken{
		TokenHash: th,
		CuentaID:  c.ID,
		ExpiraEn:  time.Now().UTC().Add(duracionSesion),
	}
	if err := s.guardarLocked(); err != nil {
		delete(s.sesiones, th)
		s.cuentas[c.ID] = prevCuenta
		return CuentaPublica{}, "", err
	}
	return s.aPublicaLocked(s.cuentas[c.ID]), tok, nil
}

// Logout revoca el token de sesión indicado.
func (s *Store) Logout(token string) error {
	if token == "" {
		return nil
	}
	th := hashToken(token)
	s.mu.Lock()
	defer s.mu.Unlock()
	prev, ok := s.sesiones[th]
	if !ok {
		return nil
	}
	delete(s.sesiones, th)
	if err := s.guardarLocked(); err != nil {
		s.sesiones[th] = prev
		return err
	}
	return nil
}

// ContarCuentas retorna el número de cuentas registradas (telemetría S-03).
func (s *Store) ContarCuentas() int {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return len(s.cuentas)
}

// RevocarTodasSesiones invalida todos los tokens Bearer activos de una cuenta (S-29).
func (s *Store) RevocarTodasSesiones(cuentaID string) (int, error) {
	if cuentaID == "" {
		return 0, nil
	}
	s.mu.Lock()
	defer s.mu.Unlock()

	respaldo := make(map[string]SesionToken)
	for th, ses := range s.sesiones {
		if ses.CuentaID == cuentaID {
			respaldo[th] = ses
			delete(s.sesiones, th)
		}
	}
	if len(respaldo) == 0 {
		return 0, nil
	}
	if err := s.guardarLocked(); err != nil {
		for th, ses := range respaldo {
			s.sesiones[th] = ses
		}
		return 0, err
	}
	return len(respaldo), nil
}

// ValidarToken retorna la cuenta asociada al token si este sigue vigente.
func (s *Store) ValidarToken(token string) (CuentaPublica, bool) {
	if token == "" {
		return CuentaPublica{}, false
	}
	th := hashToken(token)
	s.mu.RLock()
	defer s.mu.RUnlock()

	ses, ok := s.sesiones[th]
	if !ok || !time.Now().UTC().Before(ses.ExpiraEn) {
		return CuentaPublica{}, false
	}
	c, ok := s.cuentas[ses.CuentaID]
	if !ok {
		return CuentaPublica{}, false
	}
	return s.aPublicaLocked(c), true
}

// RegistrarVehiculo asocia un vehiculoId a la cuenta verificando el tope del plan.
func (s *Store) RegistrarVehiculo(cuentaID, vehiculoID string) (CuentaPublica, error) {
	vID := strings.TrimSpace(vehiculoID)
	if vID == "" || len(vID) > 64 {
		return CuentaPublica{}, ErrVehiculoIDInvalido
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	c, ok := s.cuentas[cuentaID]
	if !ok {
		return CuentaPublica{}, ErrCuentaNoEncontrada
	}

	for _, exist := range c.VehiculoIDs {
		if exist == vID {
			return s.aPublicaLocked(c), nil
		}
	}

	ent := s.entitlementsCuentaLocked(c)
	if ent.MaxVehiculos > 0 && len(c.VehiculoIDs) >= ent.MaxVehiculos {
		return s.aPublicaLocked(c), ErrCupoVehiculosExcedido
	}

	prev := c
	nuevosIDs := make([]string, len(c.VehiculoIDs), len(c.VehiculoIDs)+1)
	copy(nuevosIDs, c.VehiculoIDs)
	c.VehiculoIDs = append(nuevosIDs, vID)
	c.ActualizadaEn = time.Now().UTC()
	s.cuentas[cuentaID] = c
	if err := s.guardarLocked(); err != nil {
		s.cuentas[cuentaID] = prev
		return CuentaPublica{}, err
	}
	return s.aPublicaLocked(c), nil
}

// LiberarVehiculo remueve un vehiculoId de la cuenta (ej. al eliminarlo).
func (s *Store) LiberarVehiculo(cuentaID, vehiculoID string) (CuentaPublica, error) {
	vID := strings.TrimSpace(vehiculoID)
	if vID == "" {
		return CuentaPublica{}, ErrVehiculoIDInvalido
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	c, ok := s.cuentas[cuentaID]
	if !ok {
		return CuentaPublica{}, ErrCuentaNoEncontrada
	}

	filtrados := make([]string, 0, len(c.VehiculoIDs))
	cambio := false
	for _, exist := range c.VehiculoIDs {
		if exist == vID {
			cambio = true
			continue
		}
		filtrados = append(filtrados, exist)
	}
	if !cambio {
		return s.aPublicaLocked(c), nil
	}

	prev := c
	c.VehiculoIDs = filtrados
	c.ActualizadaEn = time.Now().UTC()
	s.cuentas[cuentaID] = c
	if err := s.guardarLocked(); err != nil {
		s.cuentas[cuentaID] = prev
		return CuentaPublica{}, err
	}
	return s.aPublicaLocked(c), nil
}

// RegistrarInteres guarda una solicitud de lista de espera deduplicada y acotada.
func (s *Store) RegistrarInteres(cuentaID, email, plan, ciclo string) error {
	emailNorm := normalizarEmail(email)
	if !emailRegex.MatchString(emailNorm) {
		return ErrEmailInvalido
	}
	if !validarPlan(plan) {
		return ErrPlanInvalido
	}
	if ciclo == "" {
		ciclo = CicloAnual
	}
	if !validarCiclo(ciclo) {
		return ErrCicloInvalido
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	for _, exist := range s.intereses {
		if exist.Email == emailNorm && exist.PlanSolicitado == plan {
			return nil
		}
	}
	if len(s.intereses) >= maxIntereses {
		return nil
	}

	prev := s.intereses
	nueva := make([]InteresPlan, len(s.intereses)+1)
	copy(nueva, s.intereses)
	nueva[len(s.intereses)] = InteresPlan{
		ID:             uuid.NewString(),
		CuentaID:       cuentaID,
		Email:          emailNorm,
		PlanSolicitado: plan,
		Ciclo:          ciclo,
		CreadaEn:       time.Now().UTC(),
	}
	s.intereses = nueva
	if err := s.guardarLocked(); err != nil {
		s.intereses = prev
		return err
	}
	return nil
}

// ─────────────────── Suscripciones de pago (Mercado Pago) ───────────────────

// SuscripcionActiva indica si la cuenta tiene una suscripción de pago
// vigente (activa o en gracia past_due).
func (s *Store) SuscripcionActiva(cuentaID string) bool {
	s.mu.RLock()
	defer s.mu.RUnlock()
	c, ok := s.cuentas[cuentaID]
	if !ok || c.Suscripcion == nil {
		return false
	}
	return c.Suscripcion.Estado == EstadoSuscripcionActiva ||
		c.Suscripcion.Estado == EstadoSuscripcionPastDue
}

// VincularSuscripcion registra la suscripción recién creada en Mercado
// Pago (aún pending). Reemplaza cualquier suscripción previa terminada.
func (s *Store) VincularSuscripcion(cuentaID, plan, ciclo, proveedor, preapprovalID string) error {
	s.mu.Lock()
	defer s.mu.Unlock()

	c, ok := s.cuentas[cuentaID]
	if !ok {
		return ErrCuentaNoEncontrada
	}
	if c.Suscripcion != nil &&
		(c.Suscripcion.Estado == EstadoSuscripcionActiva ||
			c.Suscripcion.Estado == EstadoSuscripcionPastDue) {
		return errors.New("ya existe una suscripción activa")
	}
	c.Suscripcion = &Suscripcion{
		Estado:              "pending",
		Plan:                plan,
		Ciclo:               ciclo,
		Proveedor:           proveedor,
		PreapprovalID:       preapprovalID,
		UltimaActualizacion: time.Now().UTC(),
	}
	c.ActualizadaEn = time.Now().UTC()
	s.cuentas[cuentaID] = c
	return s.guardarLocked()
}

// ActivarSuscripcion marca la suscripción activa con la fecha del próximo
// cobro y registra el pago para idempotencia. Retorna (activada, err).
func (s *Store) ActivarSuscripcion(cuentaID, pagoID string, fechaFin time.Time) (bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	c, ok := s.cuentas[cuentaID]
	if !ok || c.Suscripcion == nil {
		return false, ErrCuentaNoEncontrada
	}
	if pagoID != "" && c.Suscripcion.UltimoPagoID == pagoID {
		// Webhook repetido (MP reintenta cada 15 min): ya procesado.
		return false, nil
	}
	c.Suscripcion.Estado = EstadoSuscripcionActiva
	c.Suscripcion.FechaFin = fechaFin
	if pagoID != "" {
		c.Suscripcion.UltimoPagoID = pagoID
	}
	c.Suscripcion.UltimaActualizacion = time.Now().UTC()
	c.ActualizadaEn = time.Now().UTC()
	s.cuentas[cuentaID] = c
	return true, s.guardarLocked()
}

// MarcarPastDue refleja un cobro recurrente rechazado: la suscripción
// conserva entitlements durante la gracia (Mercado Pago reintenta solo).
func (s *Store) MarcarPastDue(cuentaID, pagoID string) error {
	s.mu.Lock()
	defer s.mu.Unlock()

	c, ok := s.cuentas[cuentaID]
	if !ok || c.Suscripcion == nil {
		return ErrCuentaNoEncontrada
	}
	c.Suscripcion.Estado = EstadoSuscripcionPastDue
	if pagoID != "" {
		c.Suscripcion.UltimoPagoID = pagoID
	}
	c.Suscripcion.UltimaActualizacion = time.Now().UTC()
	c.ActualizadaEn = time.Now().UTC()
	s.cuentas[cuentaID] = c
	return s.guardarLocked()
}

// CancelarSuscripcion marca la suscripción cancelada. Los entitlements
// corren hasta el período ya pagado (FechaFin) — enfoque honesto: la
// degradación del plan la hace planEfectivo al pasar la fecha.
func (s *Store) CancelarSuscripcion(cuentaID string) error {
	s.mu.Lock()
	defer s.mu.Unlock()

	c, ok := s.cuentas[cuentaID]
	if !ok || c.Suscripcion == nil {
		return ErrCuentaNoEncontrada
	}
	c.Suscripcion.Estado = EstadoSuscripcionCancelada
	c.Suscripcion.UltimaActualizacion = time.Now().UTC()
	c.ActualizadaEn = time.Now().UTC()
	s.cuentas[cuentaID] = c
	return s.guardarLocked()
}

// ExpirarSuscripciones degrada a expirada las suscripciones past_due cuya
// gracia ya venció. Retorna cuántas degradó. Las suscripciones activas con
// FechaFin pasada NO se tocan aquí: las reconcilia el ticker diario contra
// Mercado Pago (red de seguridad si un webhook se perdió).
func (s *Store) ExpirarSuscripciones(ahora time.Time) int {
	s.mu.Lock()
	defer s.mu.Unlock()

	expiradas := 0
	for id, c := range s.cuentas {
		sus := c.Suscripcion
		if sus == nil || sus.Estado != EstadoSuscripcionPastDue {
			continue
		}
		if ahora.Sub(sus.UltimaActualizacion) > graciaPastDue {
			sus.Estado = EstadoSuscripcionExpirada
			sus.UltimaActualizacion = ahora
			c.ActualizadaEn = ahora
			s.cuentas[id] = c
			expiradas++
		}
	}
	if expiradas > 0 {
		_ = s.guardarLocked()
	}
	return expiradas
}

// BuscarPorPreapproval encuentra la cuenta dueña de una suscripción de
// Mercado Pago. Escaneo lineal: suficiente a esta escala (miles de cuentas).
func (s *Store) BuscarPorPreapproval(preapprovalID string) (string, bool) {
	if preapprovalID == "" {
		return "", false
	}
	s.mu.RLock()
	defer s.mu.RUnlock()
	for id, c := range s.cuentas {
		if c.Suscripcion != nil && c.Suscripcion.PreapprovalID == preapprovalID {
			return id, true
		}
	}
	return "", false
}

// PagoYaProcesado consulta el guard de idempotencia de webhooks.
func (s *Store) PagoYaProcesado(pagoID string) bool {
	if pagoID == "" {
		return false
	}
	s.mu.RLock()
	defer s.mu.RUnlock()
	_, ok := s.pagosProcesados[pagoID]
	return ok
}

// MarcarPagoProcesado registra un pago como procesado (idempotencia).
func (s *Store) MarcarPagoProcesado(pagoID string, cuando time.Time) {
	if pagoID == "" {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.pagosProcesados[pagoID] = cuando
	_ = s.guardarLocked()
}

// SuscripcionesParaReconciliar lista las cuentas con suscripción activa o
// past_due cuyo período ya venció (FechaFin pasada): el ticker diario las
// re-consulta en Mercado Pago para sincronizar el estado real.
func (s *Store) SuscripcionesParaReconciliar(ahora time.Time) []string {
	s.mu.RLock()
	defer s.mu.RUnlock()

	var pendientes []string
	for id, c := range s.cuentas {
		sus := c.Suscripcion
		if sus == nil {
			continue
		}
		if (sus.Estado == EstadoSuscripcionActiva || sus.Estado == EstadoSuscripcionPastDue) &&
			ahora.After(sus.FechaFin) {
			pendientes = append(pendientes, id)
		}
	}
	return pendientes
}

// PreapprovalDeCuenta retorna el id de suscripción de Mercado Pago de la
// cuenta (error si no tiene suscripción).
func (s *Store) PreapprovalDeCuenta(cuentaID string) (string, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	c, ok := s.cuentas[cuentaID]
	if !ok || c.Suscripcion == nil || c.Suscripcion.PreapprovalID == "" {
		return "", ErrCuentaNoEncontrada
	}
	return c.Suscripcion.PreapprovalID, nil
}

// CuentaPorID retorna la vista pública de una cuenta.
func (s *Store) CuentaPorID(cuentaID string) (CuentaPublica, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	c, ok := s.cuentas[cuentaID]
	if !ok {
		return CuentaPublica{}, ErrCuentaNoEncontrada
	}
	return s.aPublicaLocked(c), nil
}

// EstablecerEstadoSuscripcion fuerza el estado de la suscripción de una
// cuenta (webhooks de tienda: EXPIRED/REVOKED → expirada/cancelada).
func (s *Store) EstablecerEstadoSuscripcion(cuentaID, estado string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	c, ok := s.cuentas[cuentaID]
	if !ok || c.Suscripcion == nil {
		return ErrCuentaNoEncontrada
	}
	c.Suscripcion.Estado = estado
	c.Suscripcion.UltimaActualizacion = time.Now().UTC()
	c.ActualizadaEn = time.Now().UTC()
	s.cuentas[cuentaID] = c
	return s.guardarLocked()
}

// CuentaPorToken resuelve la cuenta pública de un token Bearer vigente.
func (s *Store) CuentaPorToken(token string) (CuentaPublica, bool) {
	if token == "" {
		return CuentaPublica{}, false
	}
	s.mu.RLock()
	defer s.mu.RUnlock()
	ses, ok := s.sesiones[hashToken(token)]
	if !ok || time.Now().UTC().After(ses.ExpiraEn) {
		return CuentaPublica{}, false
	}
	c, ok := s.cuentas[ses.CuentaID]
	if !ok {
		return CuentaPublica{}, false
	}
	return s.aPublicaLocked(c), true
}

// PuedeConsultarIA indica si la cuenta tiene habilitada la IA y aún dispone
// de consultas sin caché en el mes calendario UTC vigente.
func (s *Store) PuedeConsultarIA(cuentaID string) (restantes int, maxMes int, ok bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()

	c, existe := s.cuentas[cuentaID]
	if !existe {
		return 0, 0, false
	}
	if s.esAdminLocked(c) {
		return 999999, 999999, true
	}
	max := s.entitlementsCuentaLocked(c).MaxConsultasIAMes
	if max <= 0 {
		return 0, 0, false
	}
	mesActual := time.Now().UTC().Format("2006-01")
	usadas := 0
	if c.MesConsultasIA == mesActual {
		usadas = c.ConsultasIAMes
	}
	if usadas >= max {
		return 0, max, false
	}
	return max - usadas, max, true
}

// RegistrarConsultaIA contabiliza una consulta IA no cacheada en el mes UTC vigente.
func (s *Store) RegistrarConsultaIA(cuentaID string) error {
	s.mu.Lock()
	defer s.mu.Unlock()

	c, existe := s.cuentas[cuentaID]
	if !existe {
		return ErrCuentaNoEncontrada
	}
	if s.esAdminLocked(c) {
		return nil
	}
	mesActual := time.Now().UTC().Format("2006-01")
	prev := c
	if c.MesConsultasIA != mesActual {
		c.MesConsultasIA = mesActual
		c.ConsultasIAMes = 1
	} else {
		c.ConsultasIAMes++
	}
	c.ActualizadaEn = time.Now().UTC()
	s.cuentas[cuentaID] = c
	if err := s.guardarLocked(); err != nil {
		s.cuentas[cuentaID] = prev
		return err
	}
	return nil
}

// ─────────────────── OTP, recuperación y gestión de cuenta ───────────────────

// SolicitarOTP genera y almacena un código OTP hasheado (TTL 15m, cooldown 60s).
// Si el correo no existe, retorna ok=false, err=nil para preservar anti-enumeración.
func (s *Store) SolicitarOTP(email, proposito string) (CuentaPublica, string, bool, error) {
	emailNorm := normalizarEmail(email)
	if !emailRegex.MatchString(emailNorm) {
		return CuentaPublica{}, "", false, ErrEmailInvalido
	}
	codigo, err := GenerarCodigoOTP6()
	if err != nil {
		return CuentaPublica{}, "", false, err
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	id, existe := s.porEmail[emailNorm]
	if !existe {
		return CuentaPublica{}, "", false, nil
	}
	c := s.cuentas[id]
	ahora := time.Now().UTC()
	key := otpKey(proposito, emailNorm)
	if prev, hay := s.tokensOTP[key]; hay && ahora.Sub(prev.CreadoEn) < cooldownCodigoOTP && ahora.Before(prev.ExpiraEn) {
		return CuentaPublica{}, "", false, ErrCooldownOTP
	}

	prevTok, teniaPrev := s.tokensOTP[key]
	s.tokensOTP[key] = TokenOTP{
		CuentaID:         c.ID,
		Email:            emailNorm,
		Proposito:        proposito,
		CodigoHash:       hashToken(proposito + ":" + emailNorm + ":" + codigo),
		ExpiraEn:         ahora.Add(ttlCodigoOTP),
		IntentosFallidos: 0,
		CreadoEn:         ahora,
	}
	if err := s.guardarLocked(); err != nil {
		if teniaPrev {
			s.tokensOTP[key] = prevTok
		} else {
			delete(s.tokensOTP, key)
		}
		return CuentaPublica{}, "", false, err
	}
	return s.aPublicaLocked(c), codigo, true, nil
}

// validarOTPLocked verifica un código OTP para (proposito, emailNorm) con
// comparación en tiempo constante y máximo 5 intentos. Debe llamarse con s.mu en escritura.
func (s *Store) validarOTPLocked(emailNorm, proposito, codigo string) (TokenOTP, bool) {
	key := otpKey(proposito, emailNorm)
	tok, existe := s.tokensOTP[key]
	ahora := time.Now().UTC()
	if !existe || !ahora.Before(tok.ExpiraEn) || tok.IntentosFallidos >= maxIntentosOTP {
		if existe {
			delete(s.tokensOTP, key)
			_ = s.guardarLocked()
		}
		return TokenOTP{}, false
	}

	esperado := tok.CodigoHash
	recibido := hashToken(proposito + ":" + emailNorm + ":" + strings.TrimSpace(codigo))
	if subtle.ConstantTimeCompare([]byte(esperado), []byte(recibido)) != 1 {
		tok.IntentosFallidos++
		if tok.IntentosFallidos >= maxIntentosOTP {
			delete(s.tokensOTP, key)
		} else {
			s.tokensOTP[key] = tok
		}
		_ = s.guardarLocked()
		return TokenOTP{}, false
	}
	return tok, true
}

// ConfirmarResetPassword verifica el OTP, actualiza la contraseña, desbloquea
// posibles lockouts y revoca todas las sesiones Bearer activas de la cuenta.
func (s *Store) ConfirmarResetPassword(email, codigo, nuevaPassword string) (string, error) {
	emailNorm := normalizarEmail(email)
	if !emailRegex.MatchString(emailNorm) || strings.TrimSpace(codigo) == "" {
		return "", ErrCodigoOTPInvalido
	}
	if err := validarPassword(nuevaPassword); err != nil {
		return "", err
	}

	hash, err := bcrypt.GenerateFromPassword([]byte(nuevaPassword), bcryptCost)
	if err != nil {
		return "", err
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	tok, ok := s.validarOTPLocked(emailNorm, PropositoResetPassword, codigo)
	if !ok {
		return "", ErrCodigoOTPInvalido
	}
	c, existe := s.cuentas[tok.CuentaID]
	if !existe {
		delete(s.tokensOTP, otpKey(PropositoResetPassword, emailNorm))
		_ = s.guardarLocked()
		return "", ErrCodigoOTPInvalido
	}

	prevCuenta := c
	prevTok := tok
	sesionesRevocadas := make(map[string]SesionToken)
	for th, ses := range s.sesiones {
		if ses.CuentaID == c.ID {
			sesionesRevocadas[th] = ses
			delete(s.sesiones, th)
		}
	}

	c.PasswordHash = string(hash)
	c.EmailVerificado = true
	c.ActualizadaEn = time.Now().UTC()
	s.cuentas[c.ID] = c
	delete(s.tokensOTP, otpKey(PropositoResetPassword, emailNorm))
	delete(s.fallosLogin, emailNorm)

	if err := s.guardarLocked(); err != nil {
		s.cuentas[c.ID] = prevCuenta
		s.tokensOTP[otpKey(PropositoResetPassword, emailNorm)] = prevTok
		for th, ses := range sesionesRevocadas {
			s.sesiones[th] = ses
		}
		return "", err
	}
	return c.ID, nil
}

// ConfirmarVerificacionEmail valida el código OTP enviado al usuario autenticado.
func (s *Store) ConfirmarVerificacionEmail(cuentaID, codigo string) (CuentaPublica, error) {
	if strings.TrimSpace(codigo) == "" {
		return CuentaPublica{}, ErrCodigoOTPInvalido
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	c, existe := s.cuentas[cuentaID]
	if !existe {
		return CuentaPublica{}, ErrCuentaNoEncontrada
	}
	emailNorm := normalizarEmail(c.Email)
	tok, ok := s.validarOTPLocked(emailNorm, PropositoVerificarEmail, codigo)
	if !ok {
		return CuentaPublica{}, ErrCodigoOTPInvalido
	}

	prev := c
	c.EmailVerificado = true
	c.ActualizadaEn = time.Now().UTC()
	s.cuentas[c.ID] = c
	delete(s.tokensOTP, otpKey(PropositoVerificarEmail, emailNorm))

	if err := s.guardarLocked(); err != nil {
		s.cuentas[c.ID] = prev
		s.tokensOTP[otpKey(PropositoVerificarEmail, emailNorm)] = tok
		return CuentaPublica{}, err
	}
	return s.aPublicaLocked(c), nil
}

// ActualizarNombre actualiza el nombre visible de la cuenta.
func (s *Store) ActualizarNombre(cuentaID, nombre string) (CuentaPublica, error) {
	limpio := strings.TrimSpace(nombre)
	if len([]rune(limpio)) == 0 || len([]rune(limpio)) > 80 {
		return CuentaPublica{}, ErrNombreInvalido
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	c, existe := s.cuentas[cuentaID]
	if !existe {
		return CuentaPublica{}, ErrCuentaNoEncontrada
	}
	prev := c
	c.Nombre = limpio
	c.ActualizadaEn = time.Now().UTC()
	s.cuentas[cuentaID] = c
	if err := s.guardarLocked(); err != nil {
		s.cuentas[cuentaID] = prev
		return CuentaPublica{}, err
	}
	return s.aPublicaLocked(c), nil
}

// CambiarPassword verifica la contraseña actual, actualiza la nueva y revoca
// todas las demás sesiones Bearer activas conservando tokenActual vigente.
func (s *Store) CambiarPassword(cuentaID, passwordActual, nuevaPassword, tokenActual string) (int, error) {
	if passwordActual == "" || len([]byte(passwordActual)) > 72 {
		return 0, ErrPasswordActualIncorrecta
	}
	if err := validarPassword(nuevaPassword); err != nil {
		return 0, err
	}

	s.mu.RLock()
	c, existe := s.cuentas[cuentaID]
	s.mu.RUnlock()
	if !existe {
		return 0, ErrCuentaNoEncontrada
	}
	if err := bcrypt.CompareHashAndPassword([]byte(c.PasswordHash), []byte(passwordActual)); err != nil {
		return 0, ErrPasswordActualIncorrecta
	}

	hash, err := bcrypt.GenerateFromPassword([]byte(nuevaPassword), bcryptCost)
	if err != nil {
		return 0, err
	}

	thActual := ""
	if tokenActual != "" {
		thActual = hashToken(tokenActual)
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	c, existe = s.cuentas[cuentaID]
	if !existe {
		return 0, ErrCuentaNoEncontrada
	}
	prev := c
	revocadas := make(map[string]SesionToken)
	for th, ses := range s.sesiones {
		if ses.CuentaID == cuentaID && th != thActual {
			revocadas[th] = ses
			delete(s.sesiones, th)
		}
	}

	c.PasswordHash = string(hash)
	c.ActualizadaEn = time.Now().UTC()
	s.cuentas[cuentaID] = c

	if err := s.guardarLocked(); err != nil {
		s.cuentas[cuentaID] = prev
		for th, ses := range revocadas {
			s.sesiones[th] = ses
		}
		return 0, err
	}
	return len(revocadas), nil
}

// EliminarCuenta verifica la contraseña y elimina la cuenta, sesiones y OTPs asociados.
func (s *Store) EliminarCuenta(cuentaID, passwordActual string) error {
	if passwordActual == "" || len([]byte(passwordActual)) > 72 {
		return ErrPasswordActualIncorrecta
	}

	s.mu.RLock()
	c, existe := s.cuentas[cuentaID]
	s.mu.RUnlock()
	if !existe {
		return ErrCuentaNoEncontrada
	}
	if err := bcrypt.CompareHashAndPassword([]byte(c.PasswordHash), []byte(passwordActual)); err != nil {
		return ErrPasswordActualIncorrecta
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	c, existe = s.cuentas[cuentaID]
	if !existe {
		return ErrCuentaNoEncontrada
	}
	emailNorm := normalizarEmail(c.Email)
	prevCuenta := c
	sesionesEliminadas := make(map[string]SesionToken)
	for th, ses := range s.sesiones {
		if ses.CuentaID == cuentaID {
			sesionesEliminadas[th] = ses
			delete(s.sesiones, th)
		}
	}
	otpsEliminados := make(map[string]TokenOTP)
	for k, tok := range s.tokensOTP {
		if tok.CuentaID == cuentaID || tok.Email == emailNorm {
			otpsEliminados[k] = tok
			delete(s.tokensOTP, k)
		}
	}

	delete(s.cuentas, cuentaID)
	delete(s.porEmail, emailNorm)
	delete(s.fallosLogin, emailNorm)

	if err := s.guardarLocked(); err != nil {
		s.cuentas[cuentaID] = prevCuenta
		s.porEmail[emailNorm] = cuentaID
		for th, ses := range sesionesEliminadas {
			s.sesiones[th] = ses
		}
		for k, tok := range otpsEliminados {
			s.tokensOTP[k] = tok
		}
		return err
	}
	return nil
}
