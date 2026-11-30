package shared

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"math/big"
	"sync"
	"time"
)

var ErrCupoSesionesExcedido = errors.New("límite de sesiones activas alcanzado")

// ManejadorSesiones gestiona las sesiones de relay en memoria.
// Es thread-safe: todas las operaciones están protegidas por un RWMutex.
type ManejadorSesiones struct {
	sesiones     map[string]*SesionRelay // indexado tanto por codigo corto como por token largo
	suscriptores map[string]map[chan struct{}]struct{}
	mu           sync.RWMutex
}

// Sesiones es la instancia global del manejador de sesiones.
var Sesiones = &ManejadorSesiones{
	sesiones:     make(map[string]*SesionRelay),
	suscriptores: make(map[string]map[chan struct{}]struct{}),
}

const charsCodigo = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"

func generarCodigoLocked(sesiones map[string]*SesionRelay) (string, error) {
	for {
		codigo := make([]byte, 6)
		for i := 0; i < 6; i++ {
			n, err := rand.Int(rand.Reader, big.NewInt(int64(len(charsCodigo))))
			if err != nil {
				return "", err
			}
			codigo[i] = charsCodigo[n.Int64()]
		}
		c := string(codigo)
		if _, exists := sesiones[c]; !exists {
			return c, nil
		}
	}
}

// GenerarCodigoUnico genera un código corto legible de 6 caracteres (ej. A7F9K2).
func (m *ManejadorSesiones) GenerarCodigoUnico() string {
	m.mu.RLock()
	defer m.mu.RUnlock()
	c, err := generarCodigoLocked(m.sesiones)
	if err != nil {
		return ""
	}
	return c
}

// GenerarTokenLargo genera un token seguro de alta entropía (16 bytes = 128 bits en hex).
func (m *ManejadorSesiones) GenerarTokenLargo() string {
	b := make([]byte, 16)
	if _, err := rand.Read(b); err != nil {
		return ""
	}
	return hex.EncodeToString(b)
}

// GuardarRespuesta registra la respuesta del dueño a una propuesta del
// taller (M-8) con ownership estricta: la sesión debe pertenecer
// exactamente a cuentaID. Retorna (encontrada, autorizada).
func (m *ManejadorSesiones) GuardarRespuesta(
	clave, cuentaID string,
	respuesta RespuestaPropuesta,
) (bool, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()

	s, ok := m.sesiones[clave]
	if !ok {
		return false, false
	}
	if s.CuentaID != cuentaID {
		return true, false
	}
	r := respuesta
	s.Respuesta = &r
	return true, true
}

func copiarSesion(s *SesionRelay) *SesionRelay {
	copia := *s
	if s.ConsultadaEn != nil {
		t := *s.ConsultadaEn
		copia.ConsultadaEn = &t
	}
	if s.Propuestas != nil {
		copia.Propuestas = make([]any, len(s.Propuestas))
		copy(copia.Propuestas, s.Propuestas)
	}
	if s.Respuesta != nil {
		r := *s.Respuesta
		copia.Respuesta = &r
	}
	return &copia
}

// Crear registra una nueva sesión en memoria con su código, token largo, vehículo y duración.
func (m *ManejadorSesiones) Crear(codigo, vehiculoID string, duracion time.Duration, snapshot any) *SesionRelay {
	s, _ := m.CrearParaCuenta(codigo, vehiculoID, "", 0, "", duracion, snapshot)
	return s
}

// CrearParaCuenta valida el tope de sesiones activas (si maxActivas > 0 y cuentaID != "")
// y crea la sesión atómicamente bajo el mismo lock (evita race TOCTOU).
func (m *ManejadorSesiones) CrearParaCuenta(
	codigo, vehiculoID, cuentaID string,
	maxActivas int,
	deviceID string,
	duracion time.Duration,
	snapshot any,
) (*SesionRelay, error) {
	ahora := time.Now()
	b := make([]byte, 16)
	if _, err := rand.Read(b); err != nil {
		return nil, err
	}
	tokenLargo := hex.EncodeToString(b)

	m.mu.Lock()
	defer m.mu.Unlock()

	if cuentaID != "" && maxActivas > 0 {
		activas := m.contarActivasPorCuentaLocked(cuentaID, ahora)
		if activas >= maxActivas {
			return nil, ErrCupoSesionesExcedido
		}
	}

	if codigo == "" || m.sesiones[codigo] != nil {
		var err error
		codigo, err = generarCodigoLocked(m.sesiones)
		if err != nil {
			return nil, err
		}
	}

	s := &SesionRelay{
		Codigo:        codigo,
		TokenLargo:    tokenLargo,
		VehiculoID:    vehiculoID,
		CuentaID:      cuentaID,
		DuenoDeviceID: deviceID,
		Activa:        true,
		CreadaEn:      ahora,
		ExpiraEn:      ahora.Add(duracion),
		Snapshot:      snapshot,
		Propuestas:    make([]any, 0),
	}

	m.sesiones[codigo] = s
	m.sesiones[tokenLargo] = s
	return copiarSesion(s), nil
}

// Validar verifica que una sesión existe, está activa y no ha expirado.
// Devuelve una copia segura por valor (evita data races en callers concurrentes).
func (m *ManejadorSesiones) Validar(clave string) (*SesionRelay, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()

	s, ok := m.sesiones[clave]
	if !ok {
		return nil, false
	}

	if !s.Activa || time.Now().After(s.ExpiraEn) {
		return nil, false
	}

	if s.ConsultadaEn == nil {
		ahora := time.Now()
		s.ConsultadaEn = &ahora
	}

	return copiarSesion(s), true
}

// ValidarTokenLargo exige exclusivamente el token criptográfico largo (128 bits, >=16 chars)
// y rechaza el código corto de 6 caracteres. Usado para lectura pública del snapshot (S-21).
func (m *ManejadorSesiones) ValidarTokenLargo(token string) (*SesionRelay, bool) {
	if len(token) < 16 {
		return nil, false
	}
	m.mu.Lock()
	defer m.mu.Unlock()

	s, ok := m.sesiones[token]
	if !ok || s.TokenLargo == "" || s.TokenLargo != token {
		return nil, false
	}
	if !s.Activa || time.Now().After(s.ExpiraEn) {
		return nil, false
	}
	if s.ConsultadaEn == nil {
		ahora := time.Now()
		s.ConsultadaEn = &ahora
	}
	return copiarSesion(s), true
}

// ExisteActiva reporta si una sesión existe y está vigente, sin efectos
// secundarios (no marca ConsultadaEn). Usado por el anti-fuerza bruta de
// los endpoints públicos antes de operar sobre la sesión.
func (m *ManejadorSesiones) ExisteActiva(clave string) bool {
	m.mu.RLock()
	defer m.mu.RUnlock()
	s, ok := m.sesiones[clave]
	return ok && s.Activa && time.Now().Before(s.ExpiraEn)
}

// ContarActivas retorna el número de sesiones únicas vigentes en memoria (para telemetría S-03).
func (m *ManejadorSesiones) ContarActivas() int {
	ahora := time.Now()
	m.mu.RLock()
	defer m.mu.RUnlock()

	vistas := make(map[string]struct{})
	for _, s := range m.sesiones {
		if s.Activa && ahora.Before(s.ExpiraEn) {
			vistas[s.Codigo] = struct{}{}
		}
	}
	return len(vistas)
}

func (m *ManejadorSesiones) notificarRevocacionLocked(codigo string) {
	if codigo == "" || m.suscriptores == nil {
		return
	}
	subs, ok := m.suscriptores[codigo]
	if !ok {
		return
	}
	delete(m.suscriptores, codigo)
	for ch := range subs {
		close(ch)
	}
}

// SuscribirRevocacion registra un observador para saber al instante cuando una
// sesión es revocada mientras está abierta en la web del mecánico.
func (m *ManejadorSesiones) SuscribirRevocacion(clave string) (string, time.Time, <-chan struct{}, func(), bool) {
	ahora := time.Now()
	m.mu.Lock()
	defer m.mu.Unlock()

	s, ok := m.sesiones[clave]
	if !ok || !s.Activa || !ahora.Before(s.ExpiraEn) {
		return "", time.Time{}, nil, nil, false
	}

	if m.suscriptores == nil {
		m.suscriptores = make(map[string]map[chan struct{}]struct{})
	}
	codigo := s.Codigo
	if m.suscriptores[codigo] == nil {
		m.suscriptores[codigo] = make(map[chan struct{}]struct{})
	}
	ch := make(chan struct{})
	m.suscriptores[codigo][ch] = struct{}{}

	cancelar := func() {
		m.mu.Lock()
		defer m.mu.Unlock()
		if m.suscriptores == nil {
			return
		}
		if subs, exists := m.suscriptores[codigo]; exists {
			delete(subs, ch)
			if len(subs) == 0 {
				delete(m.suscriptores, codigo)
			}
		}
	}

	return codigo, s.ExpiraEn, ch, cancelar, true
}

// Revocar marca una sesión como inactiva. Retorna true si existía.
func (m *ManejadorSesiones) Revocar(clave string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()

	s, ok := m.sesiones[clave]
	if !ok {
		return false
	}

	s.Activa = false
	m.notificarRevocacionLocked(s.Codigo)
	return true
}

// RevocarPorCuenta revoca una sesión verificando ownership estricta de la
// cuenta: la sesión debe pertenecer EXACTAMENTE a cuentaID. Las sesiones
// legacy sin CuentaID (previas a la exigencia de cuenta) no son operables
// por nadie vía los endpoints autenticados — deny-by-default.
// Retorna (codigoCanonico, encontrada, autorizada).
func (m *ManejadorSesiones) RevocarPorCuenta(clave, cuentaID string) (string, bool, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()

	s, ok := m.sesiones[clave]
	if !ok {
		return "", false, false
	}
	if s.CuentaID != cuentaID {
		return "", true, false
	}
	s.Activa = false
	m.notificarRevocacionLocked(s.Codigo)
	return s.Codigo, true, true
}

// RevocarPorVehiculo revoca todas las sesiones activas asociadas a (cuentaID, vehiculoID)
// y retorna los códigos canónicos revocados para cerrar WebSockets activos.
func (m *ManejadorSesiones) RevocarPorVehiculo(cuentaID, vehiculoID string) []string {
	m.mu.Lock()
	defer m.mu.Unlock()

	vistas := make(map[string]struct{})
	var codigos []string
	for _, s := range m.sesiones {
		if s.VehiculoID == vehiculoID && (cuentaID == "" || s.CuentaID == cuentaID) && s.Activa {
			s.Activa = false
			if _, ok := vistas[s.Codigo]; !ok {
				vistas[s.Codigo] = struct{}{}
				codigos = append(codigos, s.Codigo)
				m.notificarRevocacionLocked(s.Codigo)
			}
		}
	}
	return codigos
}

// RevocarTodasPorCuenta revoca todas las sesiones de taller activas pertenecientes a cuentaID.
func (m *ManejadorSesiones) RevocarTodasPorCuenta(cuentaID string) []string {
	if cuentaID == "" {
		return nil
	}
	m.mu.Lock()
	defer m.mu.Unlock()

	vistas := make(map[string]struct{})
	var codigos []string
	for _, s := range m.sesiones {
		if s.CuentaID == cuentaID && s.Activa {
			s.Activa = false
			if _, ok := vistas[s.Codigo]; !ok {
				vistas[s.Codigo] = struct{}{}
				codigos = append(codigos, s.Codigo)
				m.notificarRevocacionLocked(s.Codigo)
			}
		}
	}
	return codigos
}

// Eliminar remueve una sesión del mapa en memoria.
func (m *ManejadorSesiones) Eliminar(clave string) {
	m.mu.Lock()
	defer m.mu.Unlock()

	s, ok := m.sesiones[clave]
	if ok {
		m.notificarRevocacionLocked(s.Codigo)
		delete(m.sesiones, s.Codigo)
		delete(m.sesiones, s.TokenLargo)
	} else {
		delete(m.sesiones, clave)
	}
}

// LimpiarExpiradas elimina todas las sesiones inactivas o vencidas.
func (m *ManejadorSesiones) LimpiarExpiradas() int {
	m.mu.Lock()
	defer m.mu.Unlock()

	ahora := time.Now()
	eliminadas := 0
	for k, s := range m.sesiones {
		if !s.Activa || ahora.After(s.ExpiraEn) {
			m.notificarRevocacionLocked(s.Codigo)
			delete(m.sesiones, k)
			eliminadas++
		}
	}
	return eliminadas
}

// IniciarLimpiadorPeriodico inicia una goroutine que limpia sesiones periódicamente.
func (m *ManejadorSesiones) IniciarLimpiadorPeriodico(intervalo time.Duration) {
	ticker := time.NewTicker(intervalo)
	go func() {
		for range ticker.C {
			m.LimpiarExpiradas()
		}
	}()
}

// AsignarDueno registra el device ID del dueño en la sesión.
func (m *ManejadorSesiones) AsignarDueno(clave, deviceID string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()

	s, ok := m.sesiones[clave]
	if !ok {
		return false
	}
	s.DuenoDeviceID = deviceID
	return true
}

// AsignarCuenta asocia una sesión de compartir con el ID de cuenta que la creó.
func (m *ManejadorSesiones) AsignarCuenta(clave, cuentaID string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()

	s, ok := m.sesiones[clave]
	if !ok {
		return false
	}
	s.CuentaID = cuentaID
	return true
}

func (m *ManejadorSesiones) contarActivasPorCuentaLocked(cuentaID string, ahora time.Time) int {
	if cuentaID == "" {
		return 0
	}
	vistas := make(map[string]struct{})
	for _, s := range m.sesiones {
		if s.CuentaID == cuentaID && s.Activa && !ahora.After(s.ExpiraEn) {
			vistas[s.Codigo] = struct{}{}
		}
	}
	return len(vistas)
}

// ContarActivasPorCuenta cuenta cuántas sesiones únicas activas y vigentes tiene la cuenta.
func (m *ManejadorSesiones) ContarActivasPorCuenta(cuentaID string) int {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return m.contarActivasPorCuentaLocked(cuentaID, time.Now())
}

// AsignarMecanico registra el device ID del mecánico en la sesión.
func (m *ManejadorSesiones) AsignarMecanico(clave, deviceID string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()

	s, ok := m.sesiones[clave]
	if !ok {
		return false
	}
	s.MecanicoDevice = deviceID
	return true
}

// GuardarPropuesta añade una propuesta de mantenimiento al buzón de la sesión.
func (m *ManejadorSesiones) GuardarPropuesta(clave string, propuesta any) (bool, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()

	s, ok := m.sesiones[clave]
	if !ok || !s.Activa || time.Now().After(s.ExpiraEn) {
		return false, false
	}

	if len(s.Propuestas) >= 20 {
		return false, false
	}

	var propID string
	if pMap, ok := propuesta.(map[string]interface{}); ok {
		if id, ok := pMap["id"].(string); ok {
			propID = id
		}
	} else if pV1, ok := propuesta.(PropuestaV1); ok {
		propID = pV1.ID
	}

	if propID != "" {
		for _, existente := range s.Propuestas {
			if eMap, ok := existente.(map[string]interface{}); ok {
				if eMap["id"] == propID {
					return true, true
				}
			} else if eV1, ok := existente.(PropuestaV1); ok {
				if eV1.ID == propID {
					return true, true
				}
			}
		}
	}

	s.Propuestas = append(s.Propuestas, propuesta)
	return true, false
}

// ObtenerPropuestas obtiene todas las propuestas acumuladas en el buzón.
func (m *ManejadorSesiones) ObtenerPropuestas(clave string) ([]any, bool) {
	p, ok, auth := m.ObtenerPropuestasPorCuenta(clave, "")
	if !ok || !auth {
		return nil, false
	}
	return p, true
}

// ObtenerPropuestasPorCuenta obtiene las propuestas verificando ownership
// estricta: la sesión debe pertenecer exactamente a cuentaID. Sesiones
// legacy sin CuentaID quedan inaccesibles desde endpoints autenticados.
// Retorna (propuestas, encontradaYActiva, autorizada).
func (m *ManejadorSesiones) ObtenerPropuestasPorCuenta(clave, cuentaID string) ([]any, bool, bool) {
	m.mu.RLock()
	defer m.mu.RUnlock()

	s, ok := m.sesiones[clave]
	if !ok || !s.Activa || time.Now().After(s.ExpiraEn) {
		return nil, false, false
	}
	if s.CuentaID != cuentaID {
		return nil, true, false
	}

	propuestas := make([]any, len(s.Propuestas))
	copy(propuestas, s.Propuestas)
	return propuestas, true, true
}

// ConfirmarPropuestas vacía las propuestas del buzón tras ser integradas por el dueño.
func (m *ManejadorSesiones) ConfirmarPropuestas(clave string) bool {
	ok, auth := m.ConfirmarPropuestasPorCuenta(clave, "")
	return ok && auth
}

// ConfirmarPropuestasPorCuenta vacía propuestas verificando ownership
// estricta de la cuenta (deny-by-default para sesiones legacy sin CuentaID).
func (m *ManejadorSesiones) ConfirmarPropuestasPorCuenta(clave, cuentaID string) (bool, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()

	s, ok := m.sesiones[clave]
	if !ok || !s.Activa || time.Now().After(s.ExpiraEn) {
		return false, false
	}
	if s.CuentaID != cuentaID {
		return true, false
	}

	s.Propuestas = make([]any, 0)
	return true, true
}
