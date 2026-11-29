package cuentas

import (
	"crypto/rand"
	"crypto/sha256"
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
	PlanPlus      = "plus"
	PlanTallerPro = "taller_pro"

	CicloMensual = "mensual"
	CicloAnual   = "anual"

	duracionSesion      = 30 * 24 * time.Hour
	maxIntereses        = 5000
	bcryptCost          = 12
	maxFallosLogin      = 5
	bloqueoBaseLogin    = time.Minute
	bloqueoMaximoLogin  = 15 * time.Minute
)

var (
	ErrEmailInvalido         = errors.New("correo electrónico inválido")
	ErrPasswordCorta         = errors.New("la contraseña debe tener al menos 8 caracteres")
	ErrPasswordMuyLarga      = errors.New("la contraseña excede el máximo de 72 bytes")
	ErrEmailYaRegistrado     = errors.New("ya existe una cuenta registrada con ese correo")
	ErrCredencialesInvalidas = errors.New("correo o contraseña incorrectos")
	ErrCuentaBloqueada       = errors.New("demasiados intentos fallidos; intenta de nuevo en unos minutos")
	ErrCuentaNoEncontrada    = errors.New("cuenta no encontrada")
	ErrPlanInvalido          = errors.New("plan inválido")
	ErrCicloInvalido         = errors.New("ciclo de facturación inválido")
	ErrCupoVehiculosExcedido = errors.New("alcanzaste el límite de vehículos de tu plan actual")
	ErrVehiculoIDInvalido    = errors.New("vehiculoId inválido")
)

var emailRegex = regexp.MustCompile(`^[^\s@]+@[^\s@]+\.[^\s@]+$`)

// Entitlements define los topes y capacidades efectivas según el plan.
// 0 en MaxVehiculos o MaxSesionesActivas significa ilimitado.
type Entitlements struct {
	MaxVehiculos         int  `json:"maxVehiculos"`
	MaxSesionesActivas   int  `json:"maxSesionesActivas"`
	BackupNube           bool `json:"backupNube"`
	ReportePDF           bool `json:"reportePdf"`
	AlertasSwapCompletas bool `json:"alertasSwapCompletas"`
	SelloTaller          bool `json:"selloTaller"`
}

// EntitlementsDePlan devuelve los permisos y topes vigentes para un plan dado.
func EntitlementsDePlan(plan string) Entitlements {
	switch plan {
	case PlanPlus:
		return Entitlements{
			MaxVehiculos:         0,
			MaxSesionesActivas:   0,
			BackupNube:           true,
			ReportePDF:           true,
			AlertasSwapCompletas: true,
			SelloTaller:          false,
		}
	case PlanTallerPro:
		return Entitlements{
			MaxVehiculos:         0,
			MaxSesionesActivas:   0,
			BackupNube:           true,
			ReportePDF:           true,
			AlertasSwapCompletas: true,
			SelloTaller:          true,
		}
	default:
		return Entitlements{
			MaxVehiculos:         1,
			MaxSesionesActivas:   1,
			BackupNube:           false,
			ReportePDF:           false,
			AlertasSwapCompletas: false,
			SelloTaller:          false,
		}
	}
}

// Cuenta representa una cuenta persistida en el servidor (uso interno).
type Cuenta struct {
	ID            string    `json:"id"`
	Email         string    `json:"email"`
	Nombre        string    `json:"nombre"`
	PasswordHash  string    `json:"passwordHash"`
	Plan          string    `json:"plan"`
	Ciclo         string    `json:"ciclo"`
	VehiculoIDs   []string  `json:"vehiculoIds"`
	CreadaEn      time.Time `json:"creadaEn"`
	ActualizadaEn time.Time `json:"actualizadaEn"`
}

// CuentaPublica es la vista segura enviada al cliente (sin passwordHash).
type CuentaPublica struct {
	ID            string       `json:"id"`
	Email         string       `json:"email"`
	Nombre        string       `json:"nombre"`
	Plan          string       `json:"plan"`
	Ciclo         string       `json:"ciclo"`
	VehiculoIDs   []string     `json:"vehiculoIds"`
	Entitlements  Entitlements `json:"entitlements"`
	CreadaEn      time.Time    `json:"creadaEn"`
	ActualizadaEn time.Time    `json:"actualizadaEn"`
}

func (c Cuenta) aPublica() CuentaPublica {
	ids := make([]string, len(c.VehiculoIDs))
	copy(ids, c.VehiculoIDs)
	return CuentaPublica{
		ID:            c.ID,
		Email:         c.Email,
		Nombre:        c.Nombre,
		Plan:          c.Plan,
		Ciclo:         c.Ciclo,
		VehiculoIDs:   ids,
		Entitlements:  EntitlementsDePlan(c.Plan),
		CreadaEn:      c.CreadaEn,
		ActualizadaEn: c.ActualizadaEn,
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

type archivoEstado struct {
	Cuentas   map[string]Cuenta      `json:"cuentas"`
	Sesiones  map[string]SesionToken `json:"sesiones"`
	Intereses []InteresPlan          `json:"intereses,omitempty"`
}

type intentoLogin struct {
	fallos         int
	bloqueadoHasta time.Time
}

// Store administra cuentas, tokens hasheados e intereses con respaldo JSON atómico.
type Store struct {
	mu           sync.RWMutex
	rutaArchivo  string
	cuentas      map[string]Cuenta      // id -> Cuenta
	porEmail     map[string]string      // email normalizado -> id
	sesiones     map[string]SesionToken // tokenHash -> SesionToken
	intereses    []InteresPlan
	fallosLogin  map[string]*intentoLogin // email normalizado -> estado lockout (RAM)
}

func hashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

// NewStore inicializa el almacén cargando desde rutaArchivo si existe.
func NewStore(rutaArchivo string) (*Store, error) {
	s := &Store{
		rutaArchivo: rutaArchivo,
		cuentas:     make(map[string]Cuenta),
		porEmail:    make(map[string]string),
		sesiones:    make(map[string]SesionToken),
		intereses:   make([]InteresPlan, 0),
		fallosLogin: make(map[string]*intentoLogin),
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
	if migro {
		s.mu.Lock()
		_ = s.guardarLocked()
		s.mu.Unlock()
	}
	return s, nil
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
	return plan == PlanGratis || plan == PlanPlus || plan == PlanTallerPro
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

// purgarSesionesExpiradasLocked limpia sesiones vencidas con el lock de escritura tomado.
func (s *Store) purgarSesionesExpiradasLocked(ahora time.Time) {
	for th, ses := range s.sesiones {
		if !ahora.Before(ses.ExpiraEn) {
			delete(s.sesiones, th)
		}
	}
}

// IniciarLimpiadorPeriodico elimina sesiones vencidas en memoria y disco cada intervalo.
func (s *Store) IniciarLimpiadorPeriodico(intervalo time.Duration) {
	ticker := time.NewTicker(intervalo)
	go func() {
		for range ticker.C {
			s.mu.Lock()
			antes := len(s.sesiones)
			s.purgarSesionesExpiradasLocked(time.Now().UTC())
			if len(s.sesiones) != antes {
				_ = s.guardarLocked()
			}
			s.mu.Unlock()
		}
	}()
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
		Cuentas:   s.cuentas,
		Sesiones:  s.sesiones,
		Intereses: s.intereses,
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
		return c.aPublica(), nil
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
	return c.aPublica(), nil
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
	return c.aPublica(), tok, nil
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
	return s.cuentas[c.ID].aPublica(), tok, nil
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
	return c.aPublica(), true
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
			return c.aPublica(), nil
		}
	}

	ent := EntitlementsDePlan(c.Plan)
	if ent.MaxVehiculos > 0 && len(c.VehiculoIDs) >= ent.MaxVehiculos {
		return c.aPublica(), ErrCupoVehiculosExcedido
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
	return c.aPublica(), nil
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
		return c.aPublica(), nil
	}

	prev := c
	c.VehiculoIDs = filtrados
	c.ActualizadaEn = time.Now().UTC()
	s.cuentas[cuentaID] = c
	if err := s.guardarLocked(); err != nil {
		s.cuentas[cuentaID] = prev
		return CuentaPublica{}, err
	}
	return c.aPublica(), nil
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
