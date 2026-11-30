package shared

import (
	"fmt"
	"testing"
	"time"
)

func TestSesionesTokenLargoYCodigoCorto(t *testing.T) {
	m := &ManejadorSesiones{
		sesiones: make(map[string]*SesionRelay),
	}

	snapshot := map[string]interface{}{"marca": "Toyota", "modelo": "Supra"}
	s := m.Crear("", "veh-1", 1*time.Hour, snapshot)

	if len(s.Codigo) != 6 {
		t.Fatalf("código corto esperado de 6 caracteres, got %s", s.Codigo)
	}
	if len(s.TokenLargo) != 32 {
		t.Fatalf("token largo esperado de 32 caracteres hex, got %s", s.TokenLargo)
	}

	// Validar por código corto
	s1, ok1 := m.Validar(s.Codigo)
	if !ok1 || s1 == nil {
		t.Fatal("validación por código corto falló")
	}
	if s1.ConsultadaEn == nil {
		t.Fatal("ConsultadaEn debería haberse inicializado al validar")
	}

	// Validar por token largo
	s2, ok2 := m.Validar(s.TokenLargo)
	if !ok2 || s2 == nil {
		t.Fatal("validación por token largo falló")
	}
	if s1.Codigo != s2.Codigo || s1.TokenLargo != s2.TokenLargo {
		t.Fatal("código corto y token largo deben referenciar la misma sesión")
	}
}

func TestGuardarPropuestaIdempotenciaYLimite(t *testing.T) {
	m := &ManejadorSesiones{
		sesiones: make(map[string]*SesionRelay),
	}

	s := m.Crear("ABC123", "veh-1", 1*time.Hour, nil)

	p1 := map[string]interface{}{
		"id":          "uuid-1",
		"kilometraje": 50000,
	}

	// Primer guardado: exitoso, no existía
	guardado, yaExistia := m.GuardarPropuesta(s.Codigo, p1)
	if !guardado || yaExistia {
		t.Fatalf("primer guardado esperado guardado=true, yaExistia=false; got (%v, %v)", guardado, yaExistia)
	}

	// Reintento con mismo ID (idempotencia)
	guardado2, yaExistia2 := m.GuardarPropuesta(s.Codigo, p1)
	if !guardado2 || !yaExistia2 {
		t.Fatalf("reintento esperado guardado=true, yaExistia=true; got (%v, %v)", guardado2, yaExistia2)
	}

	propuestas, ok := m.ObtenerPropuestas(s.Codigo)
	if !ok || len(propuestas) != 1 {
		t.Fatalf("se esperaba exactamente 1 propuesta en el buzón tras reintento, got %d", len(propuestas))
	}

	// Probar límite de 20 propuestas
	for i := 2; i <= 20; i++ {
		p := map[string]interface{}{"id": fmt.Sprintf("uuid-%d", i), "i": i}
		m.GuardarPropuesta(s.Codigo, p)
	}

	// Propuesta 21 debe ser rechazada
	p21 := map[string]interface{}{"id": "uuid-21"}
	guardado21, _ := m.GuardarPropuesta(s.Codigo, p21)
	if guardado21 {
		t.Fatal("se esperaba rechazo al superar el límite de 20 propuestas por sesión")
	}
}

// TestSesionesLegacySinCuentaNoOperablesPorCuentas (S-37): las sesiones
// creadas antes de la exigencia de cuenta (sin CuentaID) no pueden ser
// revocadas, leídas ni confirmadas por NINGUNA cuenta autenticada —
// deny-by-default. Solo el flujo público (código/token) les aplica.
func TestSesionesLegacySinCuentaNoOperablesPorCuentas(t *testing.T) {
	m := &ManejadorSesiones{
		sesiones: make(map[string]*SesionRelay),
	}

	// Sesión "legacy": creada sin cuenta (como se hacía antes del hardening).
	s := m.Crear("LEGACY", "veh-old", 1*time.Hour, nil)
	_, _ = m.GuardarPropuesta(s.Codigo, map[string]interface{}{"id": "p1"})

	cuentaAtacante := "cuenta-atacante"

	if _, encontrada, autorizada := m.RevocarPorCuenta(s.Codigo, cuentaAtacante); autorizada {
		t.Fatal("una cuenta ajena no puede revocar una sesión legacy sin CuentaID")
	} else if !encontrada {
		t.Fatal("la sesión legacy existe — debe reportarse como encontrada")
	}

	if _, _, autorizada := m.ObtenerPropuestasPorCuenta(s.Codigo, cuentaAtacante); autorizada {
		t.Fatal("una cuenta ajena no puede leer propuestas de una sesión legacy")
	}

	if _, autorizada := m.ConfirmarPropuestasPorCuenta(s.Codigo, cuentaAtacante); autorizada {
		t.Fatal("una cuenta ajena no puede confirmar propuestas de una sesión legacy")
	}

	// La sesión sigue viva para el flujo público (mecánico con código/token):
	// el deny-by-default no rompe el depósito store-and-forward.
	if !m.ExisteActiva(s.Codigo) {
		t.Fatal("la sesión legacy debe seguir activa para el flujo público")
	}
	guardadoPub, _ := m.GuardarPropuesta(s.Codigo, map[string]interface{}{"id": "p2"})
	if !guardadoPub {
		t.Fatal("el depósito público de propuestas en sesión legacy debe seguir funcionando")
	}
}

func TestLimpiarExpiradas(t *testing.T) {
	m := &ManejadorSesiones{
		sesiones: make(map[string]*SesionRelay),
	}

	// Sesión que expira en el pasado
	s := m.Crear("EXPIR1", "veh-exp", -1*time.Minute, nil)

	if _, ok := m.Validar(s.Codigo); ok {
		t.Fatal("sesión con fecha pasada no debe ser válida")
	}

	eliminadas := m.LimpiarExpiradas()
	if eliminadas < 2 { // tanto por código como por tokenLargo
		t.Fatalf("se esperaban al menos 2 entradas eliminadas, got %d", eliminadas)
	}
}

func TestSuscribirRevocacionNotificaAlInstante(t *testing.T) {
	m := &ManejadorSesiones{
		sesiones: make(map[string]*SesionRelay),
	}

	s, err := m.CrearParaCuenta("LIVE01", "veh-1", "cta-1", 1, "dev-1", 1*time.Hour, nil)
	if err != nil {
		t.Fatalf("CrearParaCuenta error: %v", err)
	}

	cod, _, ch, cancelar, ok := m.SuscribirRevocacion(s.TokenLargo)
	if !ok || cod != s.Codigo {
		t.Fatalf("esperada suscripción activa para %s, got ok=%v cod=%q", s.Codigo, ok, cod)
	}
	defer cancelar()

	if _, encontrada, autorizada := m.RevocarPorCuenta(s.Codigo, "cta-1"); !encontrada || !autorizada {
		t.Fatalf("RevocarPorCuenta falló: encontrada=%v autorizada=%v", encontrada, autorizada)
	}

	select {
	case <-ch:
	case <-time.After(500 * time.Millisecond):
		t.Fatal("el observador no fue notificado inmediatamente al revocar")
	}

	if _, _, _, _, ok2 := m.SuscribirRevocacion(s.TokenLargo); ok2 {
		t.Fatal("no debe permitir suscribirse a una sesión ya revocada")
	}
}
