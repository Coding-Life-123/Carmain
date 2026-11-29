package cuentas

import (
	"path/filepath"
	"testing"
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

	// Sembrar cuenta Plus y verificar persistencia tras recargar Store
	cPlus, err := s.AsegurarCuentaSemilla("plus@ejemplo.com", "clave456", "Tester Plus", PlanPlus, CicloAnual)
	if err != nil {
		t.Fatalf("AsegurarCuentaSemilla error: %v", err)
	}
	if cPlus.Entitlements.MaxVehiculos != 0 || !cPlus.Entitlements.BackupNube {
		t.Fatalf("plus debe ser ilimitado, got %+v", cPlus.Entitlements)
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

	// Plus admite múltiples vehículos
	for _, id := range []string{"v1", "v2", "v3"} {
		if _, err := s2.RegistrarVehiculo(cPlusLogin.ID, id); err != nil {
			t.Fatalf("Plus falló registrando %s: %v", id, err)
		}
	}
}
