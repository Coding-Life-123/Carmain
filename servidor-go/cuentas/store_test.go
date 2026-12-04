package cuentas

import (
	"path/filepath"
	"testing"
	"time"
)

func TestRegistroLoginYCupoGratisVsPlus(t *testing.T) {
	dir := t.TempDir()
	ruta := filepath.Join(dir, "cuentas.json")

	s, err := NewStore(ruta)
	if err != nil {
		t.Fatalf("NewStore error: %v", err)
	}

	// Registro crea cuenta Gratis (tope 1 vehículo)
	cGratis, tokGratis, err := s.Registrar("Gratis@Ejemplo.com", "clave123", "Tester Gratis")
	if err != nil {
		t.Fatalf("Registrar error: %v", err)
	}
	if cGratis.Plan != PlanGratis || cGratis.Entitlements.MaxVehiculos != 1 {
		t.Fatalf("plan esperado gratis con max 1, got %+v", cGratis)
	}
	if tokGratis == "" {
		t.Fatal("se esperaba token no vacío")
	}

	// Registrar vehículo 1 OK
	cGratis, err = s.RegistrarVehiculo(cGratis.ID, "veh-1")
	if err != nil {
		t.Fatalf("primer vehículo debe permitirse: %v", err)
	}
	// Idempotente sobre el mismo vehículo
	if _, err := s.RegistrarVehiculo(cGratis.ID, "veh-1"); err != nil {
		t.Fatalf("re-registrar mismo vehículo debe ser idempotente: %v", err)
	}
	// Segundo vehículo debe rechazar por tope
	if _, err := s.RegistrarVehiculo(cGratis.ID, "veh-2"); err != ErrCupoVehiculosExcedido {
		t.Fatalf("segundo vehículo en gratis debía dar ErrCupoVehiculosExcedido, got %v", err)
	}

	// Liberar vehículo 1 permite registrar veh-2
	if _, err := s.LiberarVehiculo(cGratis.ID, "veh-1"); err != nil {
		t.Fatalf("LiberarVehiculo error: %v", err)
	}
	if _, err := s.RegistrarVehiculo(cGratis.ID, "veh-2"); err != nil {
		t.Fatalf("veh-2 tras liberar veh-1 debía permitirse: %v", err)
	}

	// Sembrar cuenta Plus y verificar persistencia tras recargar Store (tope 10)
	cPlus, err := s.AsegurarCuentaSemilla("plus@ejemplo.com", "clave456", "Tester Plus", PlanPlus, CicloAnual)
	if err != nil {
		t.Fatalf("AsegurarCuentaSemilla error: %v", err)
	}
	if cPlus.Entitlements.MaxVehiculos != 10 || cPlus.Entitlements.MaxSesionesActivas != 10 || !cPlus.Entitlements.BackupNube {
		t.Fatalf("plus debe tener tope 10 y backup nube, got %+v", cPlus.Entitlements)
	}

	// Recargar desde disco
	s2, err := NewStore(ruta)
	if err != nil {
		t.Fatalf("NewStore reload error: %v", err)
	}
	cPlusLogin, tokPlus, err := s2.Login("plus@ejemplo.com", "clave456")
	if err != nil {
		t.Fatalf("Login tras recarga falló: %v", err)
	}
	if tokPlus == "" || cPlusLogin.Plan != PlanPlus {
		t.Fatalf("cuenta plus tras login inesperada: %+v", cPlusLogin)
	}

	// Plus admite hasta 10 vehículos y rechaza el 11vo
	for _, id := range []string{"v1", "v2", "v3", "v4", "v5", "v6", "v7", "v8", "v9", "v10"} {
		if _, err := s2.RegistrarVehiculo(cPlusLogin.ID, id); err != nil {
			t.Fatalf("Plus falló registrando %s: %v", id, err)
		}
	}
	if _, err := s2.RegistrarVehiculo(cPlusLogin.ID, "v11"); err != ErrCupoVehiculosExcedido {
		t.Fatalf("11vo vehículo en Plus debía dar ErrCupoVehiculosExcedido, got %v", err)
	}
}

// ─────────────────── Suscripciones de pago (Mercado Pago) ───────────────────

func nuevaCuentaSuscripcion(t *testing.T, s *Store) CuentaPublica {
	t.Helper()
	cuenta, _, err := s.Registrar("suscriptor@test.dev", "clave123", "Suscriptor")
	if err != nil {
		t.Fatalf("Registrar error: %v", err)
	}
	return cuenta
}

func TestPlanEfectivoSuscripcion(t *testing.T) {
	s, err := NewStore("")
	if err != nil {
		t.Fatal(err)
	}
	cuenta := nuevaCuentaSuscripcion(t, s)

	// Sin suscripción: el campo Plan manda (cuentas seed de desarrollo).
	pub, _ := s.CuentaPorID(cuenta.ID)
	if pub.Plan != PlanGratis {
		t.Fatalf("sin suscripción esperado gratis, got %s", pub.Plan)
	}

	// Suscripción activa: el plan pagado manda sobre el campo Plan.
	if err := s.VincularSuscripcion(cuenta.ID, PlanPlus, CicloMensual, ProveedorMercadoPago, "pre-1"); err != nil {
		t.Fatal(err)
	}
	if _, err := s.ActivarSuscripcion(cuenta.ID, "pago-1", time.Now().Add(30*24*time.Hour)); err != nil {
		t.Fatal(err)
	}
	pub, _ = s.CuentaPorID(cuenta.ID)
	if pub.Plan != PlanPlus || pub.Entitlements.MaxVehiculos != 10 {
		t.Fatalf("suscripción activa esperaba plus con tope 10, got %s %+v", pub.Plan, pub.Entitlements)
	}
	if pub.Suscripcion == nil || pub.Suscripcion.Estado != EstadoSuscripcionActiva {
		t.Fatalf("suscripción pública esperaba activa, got %+v", pub.Suscripcion)
	}

	// Past_due: gracia — conserva entitlements.
	if err := s.MarcarPastDue(cuenta.ID, "pago-2"); err != nil {
		t.Fatal(err)
	}
	pub, _ = s.CuentaPorID(cuenta.ID)
	if pub.Plan != PlanPlus {
		t.Fatalf("past_due en gracia esperaba plus, got %s", pub.Plan)
	}

	// Cancelada: el plan pagado deja de regir de inmediato (el período
	// pagado corre hasta FechaFin, pero el estado es cancelada).
	if err := s.CancelarSuscripcion(cuenta.ID); err != nil {
		t.Fatal(err)
	}
	pub, _ = s.CuentaPorID(cuenta.ID)
	if pub.Plan != PlanGratis {
		t.Fatalf("cancelada esperaba gratis, got %s", pub.Plan)
	}
}

func TestActivarSuscripcionIdempotente(t *testing.T) {
	s, err := NewStore("")
	if err != nil {
		t.Fatal(err)
	}
	cuenta := nuevaCuentaSuscripcion(t, s)
	_ = s.VincularSuscripcion(cuenta.ID, PlanPlus, CicloAnual, ProveedorMercadoPago, "pre-1")

	fecha := time.Now().Add(365 * 24 * time.Hour)
	activada, err := s.ActivarSuscripcion(cuenta.ID, "pago-1", fecha)
	if err != nil || !activada {
		t.Fatalf("primera activación esperaba (true, nil), got (%v, %v)", activada, err)
	}
	// Webhook repetido (MP reintenta cada 15 min): sin doble activación.
	activada, err = s.ActivarSuscripcion(cuenta.ID, "pago-1", fecha)
	if err != nil || activada {
		t.Fatalf("reintento esperaba (false, nil), got (%v, %v)", activada, err)
	}
}

func TestExpirarSuscripciones(t *testing.T) {
	s, err := NewStore("")
	if err != nil {
		t.Fatal(err)
	}
	cuenta := nuevaCuentaSuscripcion(t, s)
	_ = s.VincularSuscripcion(cuenta.ID, PlanPlus, CicloMensual, ProveedorMercadoPago, "pre-1")
	if err := s.MarcarPastDue(cuenta.ID, "pago-1"); err != nil {
		t.Fatal(err)
	}

	ahora := time.Now().UTC()

	// Recién en past_due: la gracia lo conserva.
	if n := s.ExpirarSuscripciones(ahora); n != 0 {
		t.Fatalf("past_due reciente no debe expirar, got %d", n)
	}

	// Con la gracia vencida (UltimaActualizacion hace 4 días): expira.
	s.mu.Lock()
	c := s.cuentas[cuenta.ID]
	c.Suscripcion.UltimaActualizacion = ahora.Add(-4 * 24 * time.Hour)
	s.cuentas[cuenta.ID] = c
	s.mu.Unlock()

	if n := s.ExpirarSuscripciones(ahora); n != 1 {
		t.Fatalf("esperaba 1 expirada tras la gracia, got %d", n)
	}
	pub, _ := s.CuentaPorID(cuenta.ID)
	if pub.Plan != PlanGratis {
		t.Fatalf("expirada esperaba gratis, got %s", pub.Plan)
	}
}

func TestCatalogoPlanes(t *testing.T) {
	// El cliente jamás envía montos: el catálogo es la única fuente.
	casos := []struct {
		plan, ciclo string
		monto       float64
		frequency   int
	}{
		{PlanBasico, CicloMensual, 5900, 1},
		{PlanBasico, CicloAnual, 49900, 12},
		{PlanPlus, CicloMensual, 14900, 1},
		{PlanPlus, CicloAnual, 119000, 12},
		{PlanTallerPro, CicloMensual, 59900, 1},
		{PlanTallerPro, CicloAnual, 549000, 12},
	}
	for _, caso := range casos {
		oferta, ok := CatalogoPlanes(caso.plan, caso.ciclo)
		if !ok || oferta.Monto != caso.monto || oferta.Frequency != caso.frequency {
			t.Fatalf("catálogo %s/%s esperaba (%v,%v), got (%+v,%v)",
				caso.plan, caso.ciclo, caso.monto, caso.frequency, oferta, ok)
		}
	}
	if _, ok := CatalogoPlanes("gratis", CicloMensual); ok {
		t.Fatal("el plan gratis no debe ser cobrable")
	}
	if _, ok := CatalogoPlanes(PlanPlus, "semanal"); ok {
		t.Fatal("ciclo inválido no debe existir en el catálogo")
	}

	entBasico := EntitlementsDePlan(PlanBasico)
	if entBasico.MaxVehiculos != 1 || !entBasico.BackupNube || entBasico.ReportePDF || entBasico.MaxConsultasIAMes <= 0 {
		t.Fatalf("entitlements PlanBasico inesperados: %+v", entBasico)
	}
	entTaller := EntitlementsDePlan(PlanTallerPro)
	if entTaller.MaxVehiculos != 50 || entTaller.MaxSesionesActivas != 50 || !entTaller.SelloTaller {
		t.Fatalf("entitlements PlanTallerPro inesperados: %+v", entTaller)
	}
}

func TestCupoIAMensual(t *testing.T) {
	s, err := NewStore("")
	if err != nil {
		t.Fatal(err)
	}
	cGratis, _, _ := s.Registrar("g-ia@test.dev", "clave123", "Gratis")
	if _, _, ok := s.PuedeConsultarIA(cGratis.ID); ok {
		t.Fatal("Gratis no debe tener IA habilitada")
	}

	cBasico, err := s.AsegurarCuentaSemilla("b-ia@test.dev", "clave123", "Basico", PlanBasico, CicloMensual)
	if err != nil {
		t.Fatal(err)
	}
	rest, maxMes, ok := s.PuedeConsultarIA(cBasico.ID)
	if !ok || maxMes != 8 || rest != 8 {
		t.Fatalf("esperaba (8,8,true), got (%d,%d,%v)", rest, maxMes, ok)
	}
	for i := 0; i < maxMes; i++ {
		if err := s.RegistrarConsultaIA(cBasico.ID); err != nil {
			t.Fatal(err)
		}
	}
	if _, _, ok := s.PuedeConsultarIA(cBasico.ID); ok {
		t.Fatal("tras consumir el tope mensual debía bloquear nuevas consultas IA")
	}
}

func TestBuscarPorPreapprovalYPagosProcesados(t *testing.T) {
	s, err := NewStore("")
	if err != nil {
		t.Fatal(err)
	}
	cuenta := nuevaCuentaSuscripcion(t, s)
	_ = s.VincularSuscripcion(cuenta.ID, PlanPlus, CicloMensual, ProveedorMercadoPago, "pre-abc")

	if id, ok := s.BuscarPorPreapproval("pre-abc"); !ok || id != cuenta.ID {
		t.Fatalf("BuscarPorPreapproval esperaba %s, got (%s,%v)", cuenta.ID, id, ok)
	}
	if _, ok := s.BuscarPorPreapproval("pre-inexistente"); ok {
		t.Fatal("preapproval inexistente no debe encontrar cuenta")
	}

	if s.PagoYaProcesado("pago-x") {
		t.Fatal("pago nunca visto no debe estar procesado")
	}
	s.MarcarPagoProcesado("pago-x", time.Now().UTC())
	if !s.PagoYaProcesado("pago-x") {
		t.Fatal("pago marcado debe estar procesado")
	}
}
