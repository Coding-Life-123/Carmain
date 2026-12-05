package main

import (
	"crypto/rand"
	"encoding/base64"
	"flag"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"strings"

	"github.com/carmain/servidor-go/cuentas"
)

func generarPasswordSeguro() (string, error) {
	b := make([]byte, 12)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	s := base64.RawURLEncoding.EncodeToString(b)
	return "Cm-" + s[:12], nil
}

// leerCredencialesExistentes lee email -> password desde un archivo previo para
// no invalidar credenciales ya entregadas si no se pasa -reset.
func leerCredencialesExistentes(ruta string) map[string]string {
	res := make(map[string]string)
	raw, err := os.ReadFile(ruta)
	if err != nil {
		return res
	}
	var correoActual string
	for _, linea := range strings.Split(string(raw), "\n") {
		s := strings.TrimSpace(linea)
		if strings.HasPrefix(s, "Correo:") {
			correoActual = strings.ToLower(strings.TrimSpace(strings.TrimPrefix(s, "Correo:")))
		} else if strings.HasPrefix(s, "Contraseña:") && correoActual != "" {
			res[correoActual] = strings.TrimSpace(strings.TrimPrefix(s, "Contraseña:"))
			correoActual = ""
		}
	}
	return res
}

func main() {
	dbPath := flag.String("db", "data/cuentas.json", "Ruta al archivo JSON de cuentas")
	outTxt := flag.String("out", "../credenciales_prueba.txt", "Ruta del archivo .txt de salida con credenciales")
	reset := flag.Bool("reset", false, "Regenerar contraseñas aunque las cuentas ya existan")
	adminPassFlag := flag.String("admin-pass", "", "Contraseña explícita (mín. 8 caracteres) para admin@carmain.app")
	confirmar := flag.Bool("confirmar", false, "Confirmar explícitamente el uso de una BD no estándar (p. ej. producción)")
	flag.Parse()

	// Guard (S-08): este tool crea cuentas con planes PAGOS y escribe sus
	// contraseñas a disco. Correrlo contra la BD de producción instala
	// backdoors de pago. Solo la ruta estándar de desarrollo corre sin
	// confirmación explícita.
	if *dbPath != "data/cuentas.json" && !*confirmar {
		log.Fatalf("Cuidado: -db %q no es la BD estándar de desarrollo.\n"+
			"Si de verdad quieres sembrar cuentas de PRUEBA ahí (¿es producción?),"+
			" vuelve a ejecutar con -confirmar.", *dbPath)
	}

	store, err := cuentas.NewStore(*dbPath)
	if err != nil {
		log.Fatalf("Error abriendo store (%s): %v", *dbPath, err)
	}

	existentes := leerCredencialesExistentes(*outTxt)

	obtenerORotarPass := func(email string) (string, error) {
		if !*reset && store.ExisteEmail(email) {
			if prev, ok := existentes[email]; ok && prev != "" {
				return prev, nil
			}
		}
		return generarPasswordSeguro()
	}

	emailGratis := "prueba.gratis@carmain.app"
	emailBasico := "prueba.basico@carmain.app"
	emailPlus := "prueba.plus@carmain.app"
	emailTaller := "prueba.taller@carmain.app"
	emailAdmin := "admin@carmain.app"

	passGratis, err := obtenerORotarPass(emailGratis)
	if err != nil {
		log.Fatal(err)
	}
	passBasico, err := obtenerORotarPass(emailBasico)
	if err != nil {
		log.Fatal(err)
	}
	passPlus, err := obtenerORotarPass(emailPlus)
	if err != nil {
		log.Fatal(err)
	}
	passTaller, err := obtenerORotarPass(emailTaller)
	if err != nil {
		log.Fatal(err)
	}
	var passAdmin string
	if strings.TrimSpace(*adminPassFlag) != "" {
		passAdmin = strings.TrimSpace(*adminPassFlag)
	} else {
		passAdmin, err = obtenerORotarPass(emailAdmin)
		if err != nil {
			log.Fatal(err)
		}
	}

	asegurarSiFaltaOActualizar := func(email, pass, nombre, plan, ciclo string) cuentas.CuentaPublica {
		if !*reset && store.ExisteEmail(email) {
			if c, _, err := store.Login(email, pass); err == nil {
				return c
			}
		}
		c, err := store.AsegurarCuentaSemilla(email, pass, nombre, plan, ciclo)
		if err != nil {
			log.Fatalf("Error creando cuenta %s: %v", email, err)
		}
		return c
	}

	cGratis := asegurarSiFaltaOActualizar(emailGratis, passGratis, "Usuario Prueba Gratis", cuentas.PlanGratis, cuentas.CicloMensual)
	cBasico := asegurarSiFaltaOActualizar(emailBasico, passBasico, "Usuario Prueba Básico", cuentas.PlanBasico, cuentas.CicloAnual)
	cPlus := asegurarSiFaltaOActualizar(emailPlus, passPlus, "Usuario Prueba Plus", cuentas.PlanPlus, cuentas.CicloAnual)
	cTaller := asegurarSiFaltaOActualizar(emailTaller, passTaller, "Taller Prueba Pro", cuentas.PlanTallerPro, cuentas.CicloAnual)
	cAdmin, err := store.AsegurarCuentaAdmin(emailAdmin, passAdmin, "Admin CarMain")
	if err != nil {
		log.Fatalf("Error creando cuenta admin %s: %v", emailAdmin, err)
	}

	contenido := strings.Join([]string{
		"CarMain - Cuentas de Prueba (NO subir a Git)",
		"==============================================",
		"",
		"=== CUENTA ADMINISTRADOR (SIN LÍMITES) ===",
		"",
		"0) ADMIN (vehículos, sesiones e IA ilimitados + todas las funciones)",
		fmt.Sprintf("   Correo:     %s", cAdmin.Email),
		fmt.Sprintf("   Contraseña: %s", passAdmin),
		fmt.Sprintf("   Plan:       %s (esAdmin: true)", cAdmin.Plan),
		fmt.Sprintf("   ID cuenta:  %s", cAdmin.ID),
		"",
		"=== CUENTAS PARA DUEÑOS ===",
		"",
		"1) Plan GRATIS (tope: 1 vehículo, 1 sesión activa, sin IA)",
		fmt.Sprintf("   Correo:     %s", cGratis.Email),
		fmt.Sprintf("   Contraseña: %s", passGratis),
		fmt.Sprintf("   Plan:       %s", cGratis.Plan),
		fmt.Sprintf("   ID cuenta:  %s", cGratis.ID),
		"",
		"2) Plan CARMAIN BÁSICO (1 vehículo, IA + backup nube · $5.900/mes o $49.900/año)",
		fmt.Sprintf("   Correo:     %s", cBasico.Email),
		fmt.Sprintf("   Contraseña: %s", passBasico),
		fmt.Sprintf("   Plan:       %s (%s)", cBasico.Plan, cBasico.Ciclo),
		fmt.Sprintf("   ID cuenta:  %s", cBasico.ID),
		"",
		"3) Plan CARMAIN PLUS (hasta 10 vehículos/sesiones · $14.900/mes o $119.000/año)",
		fmt.Sprintf("   Correo:     %s", cPlus.Email),
		fmt.Sprintf("   Contraseña: %s", passPlus),
		fmt.Sprintf("   Plan:       %s (%s)", cPlus.Plan, cPlus.Ciclo),
		fmt.Sprintf("   ID cuenta:  %s", cPlus.ID),
		"",
		"=== CUENTA PARA TALLER ===",
		"",
		"4) Plan TALLER PRO (hasta 50 vehículos/sesiones · $59.900/mes o $549.000/año)",
		fmt.Sprintf("   Correo:     %s", cTaller.Email),
		fmt.Sprintf("   Contraseña: %s", passTaller),
		fmt.Sprintf("   Plan:       %s (%s)", cTaller.Plan, cTaller.Ciclo),
		fmt.Sprintf("   ID cuenta:  %s", cTaller.ID),
		"",
		"Notas:",
		"- Inicia sesión desde Mi Garaje -> Mi Plan -> Iniciar sesión en la app.",
		"- También puedes registrar cuentas nuevas desde la app (arrancan en Gratis).",
		"",
	}, "\n")

	absOut, _ := filepath.Abs(*outTxt)
	if err := os.WriteFile(*outTxt, []byte(contenido), 0o600); err != nil {
		log.Fatalf("Error escribiendo %s: %v", absOut, err)
	}
	fmt.Printf("Cuentas actualizadas en %s y credenciales guardadas en %s\n", *dbPath, absOut)
}
