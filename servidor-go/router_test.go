package main

import (
	"bufio"
	"bytes"
	"crypto/hmac"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/carmain/servidor-go/cuentas"
	"github.com/carmain/servidor-go/seguridad"
	"github.com/gin-gonic/gin"
)

const paramsPlan = "/api/plan?marca=Renault&modelo=Megane&anio=2012&drivetrain=FWD&motorCodigo=K4J&transCodigo=JR5"

func pedirJSON(r *gin.Engine, metodo, ruta, apiKey, body string) *httptest.ResponseRecorder {
	return pedirConBearer(r, metodo, ruta, apiKey, "", body)
}

func pedirConBearer(r *gin.Engine, metodo, ruta, apiKey, bearer, body string) *httptest.ResponseRecorder {
	var req *http.Request
	if body != "" {
		req = httptest.NewRequest(metodo, ruta, bytes.NewBufferString(body))
		req.Header.Set("Content-Type", "application/json")
	} else {
		req = httptest.NewRequest(metodo, ruta, nil)
	}
	if apiKey != "" {
		req.Header.Set("X-Api-Key", apiKey)
	}
	if bearer != "" {
		req.Header.Set("Authorization", "Bearer "+bearer)
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func registrarYToken(t *testing.T, r *gin.Engine, apiKey, email string) string {
	t.Helper()
	body := `{"email":"` + email + `","password":"password123","nombre":"Tester"}`
	w := pedirJSON(r, http.MethodPost, "/api/auth/registro", apiKey, body)
	if w.Code != http.StatusCreated {
		t.Fatalf("registro %s falló (%d): %s", email, w.Code, w.Body.String())
	}
	var res struct {
		Token string `json:"token"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &res); err != nil || res.Token == "" {
		t.Fatalf("token inválido en registro: %s", w.Body.String())
	}
	return res.Token
}

func routerConCuentaPagoYToken(t *testing.T, apiKey string, rl *seguridad.RateLimiter, email, plan string) (*gin.Engine, *cuentas.Store, string) {
	t.Helper()
	store, err := cuentas.NewStore("")
	if err != nil {
		t.Fatalf("NewStore error: %v", err)
	}
	if _, err := store.AsegurarCuentaSemilla(email, "password123", "Tester Pago", plan, cuentas.CicloMensual); err != nil {
		t.Fatalf("seed %s error: %v", plan, err)
	}
	r := nuevoRouterConCuentas(apiKey, rl, store)
	wLogin := pedirJSON(r, http.MethodPost, "/api/auth/login", apiKey,
		`{"email":"`+email+`","password":"password123"}`)
	if wLogin.Code != http.StatusOK {
		t.Fatalf("login %s falló (%d): %s", email, wLogin.Code, wLogin.Body.String())
	}
	var res struct {
		Token string `json:"token"`
	}
	if err := json.Unmarshal(wLogin.Body.Bytes(), &res); err != nil || res.Token == "" {
		t.Fatalf("token inválido en login: %s", wLogin.Body.String())
	}
	return r, store, res.Token
}

func TestHealthPublicoSinKey(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	r := nuevoRouter("secreta", seguridad.NewRateLimiter(60, time.Minute))

	w := pedirJSON(r, http.MethodGet, "/api/health", "", "")
	if w.Code != http.StatusOK {
		t.Fatalf("health esperado 200, got %d", w.Code)
	}
	if !strings.Contains(w.Body.String(), `"ok"`) {
		t.Errorf("health debe devolver status ok, got %s", w.Body.String())
	}
	if w.Header().Get("X-Content-Type-Options") != "nosniff" {
		t.Errorf("cabecera X-Content-Type-Options ausente")
	}
}

func TestEndpointsProtegidosSinKey401(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	t.Setenv("ENABLE_RELAY", "")
	r := nuevoRouter("secreta", seguridad.NewRateLimiter(60, time.Minute))

	rutas := []struct{ metodo, ruta string }{
		{http.MethodGet, paramsPlan},
		{http.MethodGet, "/api/motorizacion?marca=A&modelo=B&anio=2000"},
		{http.MethodGet, "/api/componente?tipo=motor&codigo=K4J"},
		{http.MethodPost, "/api/sesion"},
	}
	for _, ruta := range rutas {
		w := pedirJSON(r, ruta.metodo, ruta.ruta, "", "")
		if w.Code != http.StatusUnauthorized {
			t.Errorf("%s sin key esperado 401, got %d", ruta.ruta, w.Code)
		}
		if !strings.Contains(w.Body.String(), "API key") {
			t.Errorf("%s: el 401 debe venir del middleware de auth, got %s",
				ruta.ruta, w.Body.String())
		}
	}

	// P0-7 / S-24: /relay desactivado por defecto -> 404.
	if w := pedirJSON(r, http.MethodGet, "/relay?sesion=x", "secreta", ""); w.Code != http.StatusNotFound {
		t.Errorf("/relay desactivado por defecto esperado 404, got %d", w.Code)
	}

	// Con ENABLE_RELAY=true requiere API key y sesión de cuenta (401).
	t.Setenv("ENABLE_RELAY", "true")
	rRelay := nuevoRouter("secreta", seguridad.NewRateLimiter(60, time.Minute))
	if w := pedirJSON(rRelay, http.MethodGet, "/relay?sesion=x", "", ""); w.Code != http.StatusUnauthorized {
		t.Errorf("/relay habilitado sin key esperado 401, got %d", w.Code)
	}
}

func TestEndpointsIASesionExigenCuenta401(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	r := nuevoRouter("secreta", seguridad.NewRateLimiter(60, time.Minute))

	// Con API_KEY válida pero SIN Bearer token deben exigir cuenta (AUTH_REQUIRED).
	for _, ruta := range []struct{ metodo, ruta, body string }{
		{http.MethodGet, paramsPlan, ""},
		{http.MethodGet, "/api/motorizacion?marca=Toyota&modelo=Corolla&anio=2020", ""},
		{http.MethodGet, "/api/componente?tipo=motor&codigo=2ZR", ""},
		{http.MethodPost, "/api/sesion", `{"vehiculoId":"v-1"}`},
	} {
		w := pedirJSON(r, ruta.metodo, ruta.ruta, "secreta", ruta.body)
		if w.Code != http.StatusUnauthorized {
			t.Errorf("%s sin Bearer esperado 401, got %d: %s", ruta.ruta, w.Code, w.Body.String())
		}
	}
}

func TestPlanConKeyYCuentaCorrecta(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	r, _, tok := routerConCuentaPagoYToken(t, "secreta", seguridad.NewRateLimiter(60, time.Minute), "plan@carmain.test", cuentas.PlanBasico)

	w := pedirConBearer(r, http.MethodGet, paramsPlan, "secreta", tok, "")
	if w.Code != http.StatusOK {
		t.Fatalf("plan esperado 200, got %d: %s", w.Code, w.Body.String())
	}
}

func TestGratisBloqueaIAYBasicoPermiteConTope(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	r, store, tokBasico := routerConCuentaPagoYToken(t, "secreta", seguridad.NewRateLimiter(120, time.Minute), "basico-ia@carmain.test", cuentas.PlanBasico)

	// Cuenta Gratis → 403 IA_REQUIRES_PAID_PLAN en los 3 endpoints de IA
	tokGratis := registrarYToken(t, r, "secreta", "gratis-ia@carmain.test")
	for _, ruta := range []string{
		paramsPlan,
		"/api/motorizacion?marca=Toyota&modelo=Corolla&anio=2020",
		"/api/componente?tipo=motor&codigo=2ZR",
	} {
		w := pedirConBearer(r, http.MethodGet, ruta, "secreta", tokGratis, "")
		if w.Code != http.StatusForbidden || !strings.Contains(w.Body.String(), "IA_REQUIRES_PAID_PLAN") {
			t.Fatalf("%s con Gratis esperado 403 IA_REQUIRES_PAID_PLAN, got %d: %s", ruta, w.Code, w.Body.String())
		}
	}

	// Cuenta Básico consume tope mensual (8 consultas sin caché) y la 9na recibe 429 IA_QUOTA_EXCEEDED
	cBasico, _ := store.CuentaPorToken(tokBasico)
	for i := 0; i < 8; i++ {
		anio := 2001 + i
		ruta := fmt.Sprintf("/api/motorizacion?marca=MarcaTest%d&modelo=Modelo%d&anio=%d", i, i, anio)
		w := pedirConBearer(r, http.MethodGet, ruta, "secreta", tokBasico, "")
		if w.Code != http.StatusOK {
			t.Fatalf("consulta %d en Básico esperada 200, got %d: %s", i+1, w.Code, w.Body.String())
		}
	}
	wExcedido := pedirConBearer(r, http.MethodGet, "/api/motorizacion?marca=Extra&modelo=X&anio=2024", "secreta", tokBasico, "")
	if wExcedido.Code != http.StatusTooManyRequests || !strings.Contains(wExcedido.Body.String(), "IA_QUOTA_EXCEEDED") {
		t.Fatalf("9na consulta sin caché en Básico (%s) esperada 429 IA_QUOTA_EXCEEDED, got %d: %s", cBasico.ID, wExcedido.Code, wExcedido.Body.String())
	}
}

func TestSinAPIKeyConCuentaFunciona(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	r, _, tok := routerConCuentaPagoYToken(t, "", seguridad.NewRateLimiter(60, time.Minute), "lan@carmain.test", cuentas.PlanBasico)

	if w := pedirConBearer(r, http.MethodGet, paramsPlan, "", tok, ""); w.Code != http.StatusOK {
		t.Errorf("plan debe responder 200, got %d", w.Code)
	}
	if w := pedirConBearer(r, http.MethodGet, "/api/motorizacion?marca=A&modelo=B&anio=2000", "", tok, ""); w.Code != http.StatusOK {
		t.Errorf("motorizacion debe responder 200, got %d", w.Code)
	}
}

func TestCapsYValidacionesATravesDelRouter(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	r, _, tok := routerConCuentaPagoYToken(t, "secreta", seguridad.NewRateLimiter(60, time.Minute), "caps@carmain.test", cuentas.PlanBasico)

	ruta := "/api/motorizacion?marca=" + strings.Repeat("a", 65) + "&modelo=B&anio=2000"
	if w := pedirConBearer(r, http.MethodGet, ruta, "secreta", tok, ""); w.Code != http.StatusBadRequest {
		t.Errorf("marca de 65 chars esperado 400, got %d", w.Code)
	}
	if w := pedirConBearer(r, http.MethodGet, "/api/plan?marca=A&modelo=B&anio=1800&drivetrain=FWD&motorCodigo=X&transCodigo=Y", "secreta", tok, ""); w.Code != http.StatusBadRequest {
		t.Errorf("anio fuera de rango esperado 400, got %d", w.Code)
	}
	if w := pedirConBearer(r, http.MethodGet, "/api/plan?marca=A&modelo=B&anio=2020&drivetrain=INJECT&motorCodigo=X&transCodigo=Y", "secreta", tok, ""); w.Code != http.StatusBadRequest {
		t.Errorf("drivetrain inválido esperado 400, got %d", w.Code)
	}
}

func TestSesionVehiculoIdLargo400(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	r := nuevoRouter("secreta", seguridad.NewRateLimiter(60, time.Minute))
	tok := registrarYToken(t, r, "secreta", "seslen@carmain.test")

	body := `{"vehiculoId":"` + strings.Repeat("v", 65) + `","duracionSegundos":600}`
	if w := pedirConBearer(r, http.MethodPost, "/api/sesion", "secreta", tok, body); w.Code != http.StatusBadRequest {
		t.Errorf("vehiculoId de 65 chars esperado 400, got %d", w.Code)
	}

	body = `{"vehiculoId":"` + strings.Repeat("v", 64) + `","duracionSegundos":600}`
	if w := pedirConBearer(r, http.MethodPost, "/api/sesion", "secreta", tok, body); w.Code != http.StatusCreated {
		t.Errorf("vehiculoId de 64 chars debe pasar, got %d: %s", w.Code, w.Body.String())
	}
}

func TestRateLimitATravesDelRouter(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	rl := seguridad.NewRateLimiter(3, time.Minute)
	r, _, tok := routerConCuentaPagoYToken(t, "secreta", rl, "rl@carmain.test", cuentas.PlanBasico)

	for i := 1; i <= 3; i++ {
		if w := pedirConBearer(r, http.MethodGet, paramsPlan, "secreta", tok, ""); w.Code != http.StatusOK {
			t.Fatalf("petición %d dentro del límite esperada 200, got %d", i, w.Code)
		}
	}
	w := pedirConBearer(r, http.MethodGet, paramsPlan, "secreta", tok, "")
	if w.Code != http.StatusTooManyRequests {
		t.Errorf("petición 4 esperada 429, got %d", w.Code)
	}
	if w.Header().Get("Retry-After") == "" {
		t.Error("el 429 debe traer Retry-After")
	}

	if w := pedirJSON(r, http.MethodGet, "/api/health", "", ""); w.Code != http.StatusOK {
		t.Errorf("health debe seguir disponible tras agotar el límite, got %d", w.Code)
	}
}

func TestSesionStoreAndForwardYProteccionIDOR(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	r := nuevoRouter("secreta", seguridad.NewRateLimiter(60, time.Minute))
	tokDueno := registrarYToken(t, r, "secreta", "dueno@carmain.test")
	tokAtacante := registrarYToken(t, r, "secreta", "atacante@carmain.test")

	// 1. Dueño crea sesión con snapshot del vehículo
	reqCrear := `{"vehiculoId":"veh-123","duracionSegundos":3600,"snapshot":{"marca":"Honda","modelo":"Civic","swaps":true}}`
	wCrear := pedirConBearer(r, http.MethodPost, "/api/sesion", "secreta", tokDueno, reqCrear)
	if wCrear.Code != http.StatusCreated {
		t.Fatalf("crear sesión esperado 201, got %d: %s", wCrear.Code, wCrear.Body.String())
	}

	var resCrear struct {
		Codigo string `json:"codigo"`
	}
	if err := json.Unmarshal(wCrear.Body.Bytes(), &resCrear); err != nil || resCrear.Codigo == "" {
		t.Fatalf("no se obtuvo código de sesión válido: %s", wCrear.Body.String())
	}
	codigo := resCrear.Codigo

	// 2. Mecánico consulta snapshot público SIN API key y SIN que filtre tokenLargo
	wGetPublico := pedirJSON(r, http.MethodGet, "/api/sesion/"+codigo, "", "")
	if wGetPublico.Code != http.StatusOK {
		t.Fatalf("mecanico obtener snapshot esperado 200, got %d: %s", wGetPublico.Code, wGetPublico.Body.String())
	}
	if !strings.Contains(wGetPublico.Body.String(), `"Honda"`) {
		t.Errorf("snapshot debe contener datos del auto: %s", wGetPublico.Body.String())
	}
	if strings.Contains(wGetPublico.Body.String(), "tokenLargo") {
		t.Errorf("GET público no debe exponer tokenLargo: %s", wGetPublico.Body.String())
	}

	// 3. Propuesta malformada (poison pill) debe ser rechazada con 400
	wMala := pedirJSON(r, http.MethodPost, "/api/sesion/"+codigo+"/propuesta", "", `{"id":123,"campoExtra":true}`)
	if wMala.Code != http.StatusBadRequest {
		t.Errorf("propuesta malformada esperada 400, got %d: %s", wMala.Code, wMala.Body.String())
	}

	// 4. Mecánico envía propuesta válida PropuestaV1 SIN API key
	reqPropuesta := `{
		"schema": 1,
		"id": "prop-uuid-1",
		"mecanico": {"nombre": "Juan Perez", "taller": "Taller Norte"},
		"kilometraje": 120000,
		"fecha": "2026-11-29",
		"costo": 180000,
		"itemsRealizados": [
			{"itemId": "aceite-motor", "categoria": "motor", "componenteAplica": "motor", "descripcion": "Cambio de aceite"}
		]
	}`
	wPropuesta := pedirJSON(r, http.MethodPost, "/api/sesion/"+codigo+"/propuesta", "", reqPropuesta)
	if wPropuesta.Code != http.StatusCreated {
		t.Fatalf("mecanico enviar propuesta esperado 201, got %d: %s", wPropuesta.Code, wPropuesta.Body.String())
	}

	// 5. Atacante (otra cuenta con API key válida) NO puede leer, confirmar ni revocar la sesión (IDOR -> 403)
	if w := pedirConBearer(r, http.MethodGet, "/api/sesion/"+codigo+"/propuestas", "secreta", tokAtacante, ""); w.Code != http.StatusForbidden {
		t.Errorf("IDOR leer propuestas esperado 403, got %d", w.Code)
	}
	if w := pedirConBearer(r, http.MethodPost, "/api/sesion/"+codigo+"/confirmar", "secreta", tokAtacante, ""); w.Code != http.StatusForbidden {
		t.Errorf("IDOR confirmar propuestas esperado 403, got %d", w.Code)
	}
	if w := pedirConBearer(r, http.MethodDelete, "/api/sesion/"+codigo, "secreta", tokAtacante, ""); w.Code != http.StatusForbidden {
		t.Errorf("IDOR revocar sesion esperado 403, got %d", w.Code)
	}

	// 6. Dueño consulta propuestas: debe verla
	wPropuestas := pedirConBearer(r, http.MethodGet, "/api/sesion/"+codigo+"/propuestas", "secreta", tokDueno, "")
	if wPropuestas.Code != http.StatusOK {
		t.Fatalf("dueño obtener propuestas esperado 200, got %d: %s", wPropuestas.Code, wPropuestas.Body.String())
	}
	if !strings.Contains(wPropuestas.Body.String(), "Juan Perez") {
		t.Errorf("propuestas debe contener al mecánico, got %s", wPropuestas.Body.String())
	}

	// 7. Dueño confirma propuestas: limpia el buzón
	wConfirmar := pedirConBearer(r, http.MethodPost, "/api/sesion/"+codigo+"/confirmar", "secreta", tokDueno, "")
	if wConfirmar.Code != http.StatusOK {
		t.Fatalf("confirmar propuestas esperado 200, got %d: %s", wConfirmar.Code, wConfirmar.Body.String())
	}

	wPropuestasVacio := pedirConBearer(r, http.MethodGet, "/api/sesion/"+codigo+"/propuestas", "secreta", tokDueno, "")
	if wPropuestasVacio.Code != http.StatusOK {
		t.Fatalf("obtener propuestas tras confirmar esperado 200, got %d", wPropuestasVacio.Code)
	}
	if strings.Contains(wPropuestasVacio.Body.String(), "Juan Perez") {
		t.Errorf("el buzón debería estar vacío tras confirmar: %s", wPropuestasVacio.Body.String())
	}

	wInvalido := pedirJSON(r, http.MethodGet, "/api/sesion/CODIGO_NO_EXISTE", "", "")
	if wInvalido.Code != http.StatusNotFound {
		t.Errorf("código inexistente esperado 404, got %d", wInvalido.Code)
	}
}

// TestSesionPublicaBloqueoAntiFuerzaBruta (S-21): tras 10 códigos inválidos
// consecutivos desde la misma IP, el endpoint público responde 429 aunque el
// siguiente código sea correcto — la IP queda bloqueada temporalmente.
func TestSesionPublicaBloqueoAntiFuerzaBruta(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	r := nuevoRouter("secreta", seguridad.NewRateLimiter(1000, time.Minute))
	tokDueno := registrarYToken(t, r, "secreta", "dueno-bf@carmain.test")

	// Crear una sesión real cuyo código quedará inaccesible tras el bloqueo.
	wCrear := pedirConBearer(r, http.MethodPost, "/api/sesion", "secreta", tokDueno,
		`{"vehiculoId":"veh-bf","duracionSegundos":3600,"snapshot":{"marca":"Mazda"}}`)
	if wCrear.Code != http.StatusCreated {
		t.Fatalf("crear sesión esperado 201, got %d: %s", wCrear.Code, wCrear.Body.String())
	}
	var res struct {
		Codigo string `json:"codigo"`
	}
	if err := json.Unmarshal(wCrear.Body.Bytes(), &res); err != nil || res.Codigo == "" {
		t.Fatalf("código de sesión inválido: %s", wCrear.Body.String())
	}

	// 10 códigos inválidos consecutivos desde la misma IP (127.0.0.1 en
	// httptest): todos 404, cada uno cuenta un fallo.
	for i := 0; i < 10; i++ {
		w := pedirJSON(r, http.MethodGet, "/api/sesion/AAAAAA", "", "")
		if w.Code != http.StatusNotFound {
			t.Fatalf("intento %d esperado 404, got %d: %s", i+1, w.Code, w.Body.String())
		}
	}

	// El 11º intento — incluso con el código CORRECTO — cae en el bloqueo.
	wBloqueado := pedirJSON(r, http.MethodGet, "/api/sesion/"+res.Codigo, "", "")
	if wBloqueado.Code != http.StatusTooManyRequests {
		t.Fatalf("tras 10 fallos esperado 429, got %d: %s", wBloqueado.Code, wBloqueado.Body.String())
	}
	if wBloqueado.Header().Get("Retry-After") == "" {
		t.Error("la respuesta 429 debe incluir header Retry-After")
	}

	// El bloqueo también aplica al depósito de propuestas.
	wPropBloq := pedirJSON(r, http.MethodPost, "/api/sesion/"+res.Codigo+"/propuesta", "", `{}`)
	if wPropBloq.Code != http.StatusTooManyRequests {
		t.Fatalf("propuesta tras bloqueo esperado 429, got %d", wPropBloq.Code)
	}
}

// TestRespuestaPropuestaFeedbackMecanico (M-8): el dueño registra la
// respuesta a una propuesta; el mecánico la ve en el snapshot público;
// una cuenta ajena no puede responder (IDOR → 403).
func TestRespuestaPropuestaFeedbackMecanico(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	r := nuevoRouter("secreta", seguridad.NewRateLimiter(1000, time.Minute))
	tokDueno := registrarYToken(t, r, "secreta", "dueno-fb@carmain.test")
	tokAtacante := registrarYToken(t, r, "secreta", "atacante-fb@carmain.test")

	wCrear := pedirConBearer(r, http.MethodPost, "/api/sesion", "secreta", tokDueno,
		`{"vehiculoId":"veh-fb","duracionSegundos":3600,"snapshot":{"marca":"Nissan"}}`)
	if wCrear.Code != http.StatusCreated {
		t.Fatalf("crear sesión esperado 201, got %d: %s", wCrear.Code, wCrear.Body.String())
	}
	var res struct {
		Codigo string `json:"codigo"`
	}
	if err := json.Unmarshal(wCrear.Body.Bytes(), &res); err != nil || res.Codigo == "" {
		t.Fatalf("código inválido: %s", wCrear.Body.String())
	}

	// Estado inválido → 400.
	wMalo := pedirConBearer(r, http.MethodPost, "/api/sesion/"+res.Codigo+"/respuesta",
		"secreta", tokDueno, `{"propuestaId":"p1","estado":"talvez"}`)
	if wMalo.Code != http.StatusBadRequest {
		t.Fatalf("estado inválido esperado 400, got %d", wMalo.Code)
	}

	// Cuenta ajena → 403 (IDOR).
	wAjena := pedirConBearer(r, http.MethodPost, "/api/sesion/"+res.Codigo+"/respuesta",
		"secreta", tokAtacante, `{"propuestaId":"p1","estado":"aceptada"}`)
	if wAjena.Code != http.StatusForbidden {
		t.Fatalf("respuesta de cuenta ajena esperado 403, got %d", wAjena.Code)
	}

	// Dueño → 201.
	wOk := pedirConBearer(r, http.MethodPost, "/api/sesion/"+res.Codigo+"/respuesta",
		"secreta", tokDueno, `{"propuestaId":"p1","estado":"aceptada"}`)
	if wOk.Code != http.StatusCreated {
		t.Fatalf("respuesta del dueño esperado 201, got %d: %s", wOk.Code, wOk.Body.String())
	}

	// El mecánico la ve en el snapshot público.
	wPublico := pedirJSON(r, http.MethodGet, "/api/sesion/"+res.Codigo, "", "")
	if wPublico.Code != http.StatusOK {
		t.Fatalf("snapshot público esperado 200, got %d", wPublico.Code)
	}
	if !strings.Contains(wPublico.Body.String(), `"aceptada"`) {
		t.Errorf("el snapshot público debe incluir la respuesta: %s", wPublico.Body.String())
	}
}

// TestBackupNubePlus (M-2 fase nube): la cuenta Plus guarda/restaura su
// backup; la cuenta Gratis recibe 403 BACKUP_REQUIRES_PLUS.
func TestBackupNubePlus(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	t.Setenv("CARMAIN_BACKUP_DIR", t.TempDir())

	store, err := cuentas.NewStore("")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := store.AsegurarCuentaSemilla(
		"plus@carmain.test", "password123", "Plus",
		cuentas.PlanPlus, cuentas.CicloMensual); err != nil {
		t.Fatal(err)
	}

	r := nuevoRouterConCuentas("secreta", seguridad.NewRateLimiter(1000, time.Minute), store)

	// Token Plus vía login.
	wLogin := pedirJSON(r, http.MethodPost, "/api/auth/login", "secreta",
		`{"email":"plus@carmain.test","password":"password123"}`)
	if wLogin.Code != http.StatusOK {
		t.Fatalf("login Plus esperado 200, got %d: %s", wLogin.Code, wLogin.Body.String())
	}
	var resLogin struct {
		Token string `json:"token"`
	}
	if err := json.Unmarshal(wLogin.Body.Bytes(), &resLogin); err != nil {
		t.Fatal(err)
	}

	// GET sin backup previo → 404.
	wVacio := pedirConBearer(r, http.MethodGet, "/api/cuenta/backup", "secreta", resLogin.Token, "")
	if wVacio.Code != http.StatusNotFound {
		t.Fatalf("GET sin backup esperado 404, got %d", wVacio.Code)
	}

	// POST backup → 201 y se lee idéntico.
	backup := `{"schema":"carmain-backup","version":1,"vehiculo":{"marca":"Mazda"}}`
	wGuardar := pedirConBearer(r, http.MethodPost, "/api/cuenta/backup", "secreta", resLogin.Token, backup)
	if wGuardar.Code != http.StatusCreated {
		t.Fatalf("POST backup esperado 201, got %d: %s", wGuardar.Code, wGuardar.Body.String())
	}
	wLeer := pedirConBearer(r, http.MethodGet, "/api/cuenta/backup", "secreta", resLogin.Token, "")
	if wLeer.Code != http.StatusOK || wLeer.Body.String() != backup {
		t.Fatalf("GET backup esperado 200 con contenido idéntico, got %d: %s", wLeer.Code, wLeer.Body.String())
	}

	// Cuenta Gratis (registro nuevo) → 403 BACKUP_REQUIRES_PLUS.
	tokGratis := registrarYToken(t, r, "secreta", "gratis-bk@carmain.test")
	wGratis := pedirConBearer(r, http.MethodPost, "/api/cuenta/backup", "secreta", tokGratis, backup)
	if wGratis.Code != http.StatusForbidden {
		t.Fatalf("backup con cuenta Gratis esperado 403, got %d", wGratis.Code)
	}
	if !strings.Contains(wGratis.Body.String(), "BACKUP_REQUIRES_PLUS") {
		t.Errorf("la respuesta debe incluir el code BACKUP_REQUIRES_PLUS: %s", wGratis.Body.String())
	}
}

func TestRutaWebMecanicoPublicaConCSP(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	r := nuevoRouter("secreta", seguridad.NewRateLimiter(60, time.Minute))

	w := pedirJSON(r, http.MethodGet, "/m", "", "")
	if w.Code != http.StatusOK {
		t.Fatalf("/m esperado status 200, got %d", w.Code)
	}
	if !strings.Contains(w.Body.String(), "<title>CarMain · Portal de Taller</title>") {
		t.Errorf("html de /m no contiene título esperado")
	}
	csp := w.Header().Get("Content-Security-Policy")
	if !strings.Contains(csp, "script-src 'self'") || !strings.Contains(csp, "font-src 'self'") || strings.Contains(csp, "fonts.googleapis.com") {
		t.Errorf("CSP estricta esperada en /m, got %q", csp)
	}

	wToken := pedirJSON(r, http.MethodGet, "/m?s=1234567890abcdef", "", "")
	if wToken.Code != http.StatusOK {
		t.Fatalf("/m?s=... esperado status 200, got %d", wToken.Code)
	}
}

func TestRutaWebAppPublicaYRedirecciones(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	r := nuevoRouter("secreta", seguridad.NewRateLimiter(60, time.Minute))

	wRoot := pedirJSON(r, http.MethodGet, "/", "", "")
	if wRoot.Code != http.StatusFound || wRoot.Header().Get("Location") != "/app/" {
		t.Fatalf("/ esperado 302 -> /app/, got %d (%s)", wRoot.Code, wRoot.Header().Get("Location"))
	}

	wApp := pedirJSON(r, http.MethodGet, "/app/", "", "")
	if wApp.Code != http.StatusOK || !strings.Contains(wApp.Body.String(), "<title>CarMain</title>") {
		t.Fatalf("/app/ esperado 200 con index.html de CarMain, got %d", wApp.Code)
	}
	if csp := wApp.Header().Get("Content-Security-Policy"); !strings.Contains(csp, "'wasm-unsafe-eval'") {
		t.Errorf("CSP en /app/ debe permitir wasm-unsafe-eval, got %q", csp)
	}
}

func TestCuentasYTopesEnRouter(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	store, err := cuentas.NewStore("")
	if err != nil {
		t.Fatalf("NewStore error: %v", err)
	}
	if _, err := store.AsegurarCuentaSemilla("plus@carmain.test", "secret123", "Plus", cuentas.PlanPlus, cuentas.CicloAnual); err != nil {
		t.Fatalf("seed plus error: %v", err)
	}

	r := nuevoRouterConCuentas("secreta", seguridad.NewRateLimiter(60, time.Minute), store)

	// 1. Registrar cuenta Gratis nueva vía HTTP
	tokGratis := registrarYToken(t, r, "secreta", "gratis@carmain.test")

	// 2. Vehículo 1 permitido, vehículo 2 bloqueado (403 QUOTA_EXCEEDED)
	wV1 := pedirConBearer(r, http.MethodPost, "/api/cuenta/vehiculos", "secreta", tokGratis, `{"vehiculoId":"car-1"}`)
	if wV1.Code != http.StatusOK {
		t.Fatalf("primer vehiculo esperado 200, got %d: %s", wV1.Code, wV1.Body.String())
	}
	wV2 := pedirConBearer(r, http.MethodPost, "/api/cuenta/vehiculos", "secreta", tokGratis, `{"vehiculoId":"car-2"}`)
	if wV2.Code != http.StatusForbidden {
		t.Fatalf("segundo vehiculo en Gratis esperado 403, got %d: %s", wV2.Code, wV2.Body.String())
	}
	if !strings.Contains(wV2.Body.String(), "QUOTA_EXCEEDED") {
		t.Errorf("esperaba code QUOTA_EXCEEDED, got %s", wV2.Body.String())
	}

	// 3. Tope de 1 sesión activa de taller en Gratis
	wS1 := pedirConBearer(r, http.MethodPost, "/api/sesion", "secreta", tokGratis, `{"vehiculoId":"car-1","duracionSegundos":3600}`)
	if wS1.Code != http.StatusCreated {
		t.Fatalf("primera sesión en Gratis esperada 201, got %d: %s", wS1.Code, wS1.Body.String())
	}
	wS2 := pedirConBearer(r, http.MethodPost, "/api/sesion", "secreta", tokGratis, `{"vehiculoId":"car-1","duracionSegundos":3600}`)
	if wS2.Code != http.StatusForbidden {
		t.Fatalf("segunda sesión activa en Gratis esperada 403, got %d: %s", wS2.Code, wS2.Body.String())
	}

	// Liberar vehículo en Gratis revoca la sesión activa de ese vehículo
	wLib := pedirConBearer(r, http.MethodDelete, "/api/cuenta/vehiculos/car-1", "secreta", tokGratis, "")
	if wLib.Code != http.StatusOK {
		t.Fatalf("liberar vehículo esperado 200, got %d: %s", wLib.Code, wLib.Body.String())
	}

	// 4. Login cuenta Plus y verificar tope de 10 vehículos
	wLogin := pedirJSON(r, http.MethodPost, "/api/auth/login", "secreta", `{"email":"plus@carmain.test","password":"secret123"}`)
	if wLogin.Code != http.StatusOK {
		t.Fatalf("login plus esperado 200, got %d: %s", wLogin.Code, wLogin.Body.String())
	}
	var respPlus struct {
		Token string `json:"token"`
	}
	_ = json.Unmarshal(wLogin.Body.Bytes(), &respPlus)

	for i := 1; i <= 10; i++ {
		id := fmt.Sprintf("p-%d", i)
		w := pedirConBearer(r, http.MethodPost, "/api/cuenta/vehiculos", "secreta", respPlus.Token, `{"vehiculoId":"`+id+`"}`)
		if w.Code != http.StatusOK {
			t.Fatalf("plus vehiculo %s esperado 200, got %d: %s", id, w.Code, w.Body.String())
		}
	}
	wPlus11 := pedirConBearer(r, http.MethodPost, "/api/cuenta/vehiculos", "secreta", respPlus.Token, `{"vehiculoId":"p-11"}`)
	if wPlus11.Code != http.StatusForbidden {
		t.Fatalf("11vo vehiculo en Plus esperado 403, got %d: %s", wPlus11.Code, wPlus11.Body.String())
	}

	// 5. GET /api/planes expone catálogo y límites sin exigir Bearer
	wPlanes := pedirJSON(r, http.MethodGet, "/api/planes", "secreta", "")
	if wPlanes.Code != http.StatusOK {
		t.Fatalf("GET /api/planes esperado 200, got %d: %s", wPlanes.Code, wPlanes.Body.String())
	}
	if !strings.Contains(wPlanes.Body.String(), `"maxVehiculos":10`) || !strings.Contains(wPlanes.Body.String(), `"mensualCop":5900`) {
		t.Errorf("GET /api/planes no refleja límites/precios esperados: %s", wPlanes.Body.String())
	}
	for i := 0; i < 2; i++ {
		w := pedirConBearer(r, http.MethodPost, "/api/sesion", "secreta", respPlus.Token, `{"vehiculoId":"p-1","duracionSegundos":3600}`)
		if w.Code != http.StatusCreated {
			t.Fatalf("plus sesion %d esperada 201, got %d: %s", i, w.Code, w.Body.String())
		}
	}

	// 5. S-26: duración > 7 días debe rechazarse con 400
	wDurExcesiva := pedirConBearer(r, http.MethodPost, "/api/sesion", "secreta", respPlus.Token, `{"vehiculoId":"p-1","duracionSegundos":9999999}`)
	if wDurExcesiva.Code != http.StatusBadRequest {
		t.Errorf("duracion > 7 dias esperada 400, got %d: %s", wDurExcesiva.Code, wDurExcesiva.Body.String())
	}

	// 6. S-29: DELETE /api/cuenta/sesiones revoca tokens Bearer y sesiones activas
	wRevGlobal := pedirConBearer(r, http.MethodDelete, "/api/cuenta/sesiones", "secreta", respPlus.Token, "")
	if wRevGlobal.Code != http.StatusOK {
		t.Fatalf("revocacion global esperada 200, got %d: %s", wRevGlobal.Code, wRevGlobal.Body.String())
	}
	if wPostRev := pedirConBearer(r, http.MethodGet, "/api/cuenta", "secreta", respPlus.Token, ""); wPostRev.Code != http.StatusUnauthorized {
		t.Errorf("token tras revocacion global esperado 401, got %d", wPostRev.Code)
	}
}

func TestSSESesionEventosEmiteRevocadaAlInstante(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	store, err := cuentas.NewStore("")
	if err != nil {
		t.Fatalf("NewStore error: %v", err)
	}
	r := nuevoRouterConCuentas("secreta", seguridad.NewRateLimiter(60, time.Minute), store)
	tok := registrarYToken(t, r, "secreta", "sse-rev@carmain.test")

	wCreate := pedirConBearer(r, http.MethodPost, "/api/sesion", "secreta", tok, `{"vehiculoId":"car-sse","duracionSegundos":3600}`)
	if wCreate.Code != http.StatusCreated {
		t.Fatalf("crear sesion esperado 201, got %d: %s", wCreate.Code, wCreate.Body.String())
	}
	var creada struct {
		Codigo     string `json:"codigo"`
		TokenLargo string `json:"tokenLargo"`
	}
	if err := json.Unmarshal(wCreate.Body.Bytes(), &creada); err != nil {
		t.Fatalf("unmarshal sesion: %v", err)
	}

	ts := httptest.NewServer(r)
	defer ts.Close()

	resp, err := http.Get(ts.URL + "/api/sesion/" + creada.TokenLargo + "/eventos")
	if err != nil {
		t.Fatalf("GET eventos error: %v", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		t.Fatalf("esperado 200 SSE, got %d", resp.StatusCode)
	}
	if ct := resp.Header.Get("Content-Type"); !strings.Contains(ct, "text/event-stream") {
		t.Fatalf("Content-Type SSE inesperado: %q", ct)
	}

	lineas := make(chan string, 16)
	go func() {
		sc := bufio.NewScanner(resp.Body)
		for sc.Scan() {
			lineas <- sc.Text()
		}
		close(lineas)
	}()

	// Esperar evento inicial 'event: activa'
	vistoActiva := false
	deadlineActiva := time.After(2 * time.Second)
	for !vistoActiva {
		select {
		case l, ok := <-lineas:
			if !ok {
				t.Fatal("stream SSE cerró antes de emitir 'activa'")
			}
			if strings.Contains(l, "event: activa") {
				vistoActiva = true
			}
		case <-deadlineActiva:
			t.Fatal("timeout esperando evento inicial 'activa'")
		}
	}

	// Revocar desde el endpoint autenticado del dueño
	wRev := pedirConBearer(r, http.MethodDelete, "/api/sesion/"+creada.Codigo, "secreta", tok, "")
	if wRev.Code != http.StatusOK {
		t.Fatalf("DELETE sesion esperado 200, got %d: %s", wRev.Code, wRev.Body.String())
	}

	// Debe emitir 'event: revocada' inmediatamente
	vistoRevocada := false
	deadlineRev := time.After(2 * time.Second)
	for !vistoRevocada {
		select {
		case l, ok := <-lineas:
			if !ok {
				t.Fatal("stream SSE cerró sin emitir 'event: revocada'")
			}
			if strings.Contains(l, "event: revocada") {
				vistoRevocada = true
			}
		case <-deadlineRev:
			t.Fatal("timeout esperando 'event: revocada' tras revocar en servidor")
		}
	}
}

func TestPlanYMotorizacionMotocicletaEnRouter(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	r, _, tok := routerConCuentaPagoYToken(t, "secreta", seguridad.NewRateLimiter(60, time.Minute), "moto-test@carmain.test", cuentas.PlanBasico)

	// Plan moto con CADENA funciona (fallback sin Gemini key)
	wMoto := pedirConBearer(r, http.MethodGet,
		"/api/plan?tipoVehiculo=motocicleta&marca=Yamaha&modelo=MT-07&anio=2023&drivetrain=CADENA&motorCodigo=CP2&transCodigo=6MT&cilindrada=0.689",
		"secreta", tok, "")
	if wMoto.Code != http.StatusOK {
		t.Fatalf("plan motocicleta esperado 200, got %d: %s", wMoto.Code, wMoto.Body.String())
	}
	if !strings.Contains(wMoto.Body.String(), "cadena-lubricacion") {
		t.Errorf("plan motocicleta CADENA debe incluir cadena-lubricacion: %s", wMoto.Body.String())
	}

	// tipoVehiculo inválido -> 400
	wInv := pedirConBearer(r, http.MethodGet,
		"/api/plan?tipoVehiculo=avion&marca=Yamaha&modelo=MT-07&anio=2023&drivetrain=CADENA&motorCodigo=CP2&transCodigo=6MT",
		"secreta", tok, "")
	if wInv.Code != http.StatusBadRequest {
		t.Errorf("tipoVehiculo inválido esperado 400, got %d", wInv.Code)
	}
}

// ─────────────────── Suscripciones Mercado Pago (flujo completo) ───────────────────

// firmaWebhookMP calcula el header x-signature como Mercado Pago.
func firmaWebhookMP(secreto, dataID, requestID, ts string, body []byte) string {
	manifesto := "id:" + dataID + ";request-id:" + requestID + ";ts:" + ts + ";" + string(body)
	mac := hmac.New(sha256.New, []byte(secreto))
	mac.Write([]byte(manifesto))
	return "ts=" + ts + ",v1=" + fmt.Sprintf("%x", mac.Sum(nil))
}

// TestSuscripcionesMercadoPago recorre el flujo completo contra un
// servidor MP falso: iniciar → webhook de cobro aprobado → activación
// idempotente → verificación → cancelación.
func TestSuscripcionesMercadoPago(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	const secretoWebhook = "secreto_webhook_test"
	const preapprovalID = "pre-abc-123"
	const pagoID = "pago-xyz-1"

	// Servidor MP falso: preapproval creado → pending; tras "pagar" el
	// estado pasa a authorized con próximo cobro. El external_reference
	// real (el cuentaID) se captura del POST y se devuelve en los GET.
	estadoPreapproval := "pending"
	externalRef := ""
	fechaProximo := time.Now().Add(30 * 24 * time.Hour).UTC().Format(time.RFC3339)

	mpFake := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == "POST" && r.URL.Path == "/preapproval":
			var body struct {
				ExternalReference string `json:"external_reference"`
			}
			_ = json.NewDecoder(r.Body).Decode(&body)
			externalRef = body.ExternalReference
			w.Header().Set("Content-Type", "application/json")
			fmt.Fprintf(w, `{"id":%q,"init_point":"https://checkout.mercadopago.com/fake","status":"pending","external_reference":%q,"next_payment_date":%q}`,
				preapprovalID, externalRef, fechaProximo)
		case r.Method == "GET" && strings.HasPrefix(r.URL.Path, "/preapproval/"):
			w.Header().Set("Content-Type", "application/json")
			fmt.Fprintf(w, `{"id":%q,"status":%q,"external_reference":%q,"next_payment_date":%q}`,
				preapprovalID, estadoPreapproval, externalRef, fechaProximo)
		case r.Method == "GET" && strings.HasPrefix(r.URL.Path, "/authorized_payments/"):
			w.Header().Set("Content-Type", "application/json")
			fmt.Fprintf(w, `{"id":%q,"preapproval_id":%q,"status":"approved","type":"recurring"}`,
				pagoID, preapprovalID)
		case r.Method == "PUT" && strings.HasPrefix(r.URL.Path, "/preapproval/"):
			estadoPreapproval = "cancelled"
			w.Header().Set("Content-Type", "application/json")
			fmt.Fprint(w, `{"id":`+fmt.Sprintf("%q", preapprovalID)+`,"status":"cancelled"}`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer mpFake.Close()

	t.Setenv("MP_BASE_URL", mpFake.URL)
	t.Setenv("MP_ACCESS_TOKEN", "TEST-token-falso")
	t.Setenv("MP_WEBHOOK_SECRET", secretoWebhook)

	store, _ := cuentas.NewStore("")
	r := nuevoRouterConCuentas("secreta", seguridad.NewRateLimiter(1000, time.Minute), store)
	tok := registrarYToken(t, r, "secreta", "pagador@test.dev")

	// 1. Iniciar suscripción → 201 con init_point del falso MP.
	wIniciar := pedirConBearer(r, http.MethodPost, "/api/cuenta/suscripcion/iniciar",
		"secreta", tok, `{"plan":"plus","ciclo":"mensual"}`)
	if wIniciar.Code != http.StatusCreated {
		t.Fatalf("iniciar esperado 201, got %d: %s", wIniciar.Code, wIniciar.Body.String())
	}
	var resIniciar struct {
		URL string `json:"url"`
	}
	if err := json.Unmarshal(wIniciar.Body.Bytes(), &resIniciar); err != nil || resIniciar.URL == "" {
		t.Fatalf("iniciar debe devolver url: %s", wIniciar.Body.String())
	}

	// 2. Plan inválido → 400 (el catálogo manda, no el cliente).
	wMalo := pedirConBearer(r, http.MethodPost, "/api/cuenta/suscripcion/iniciar",
		"secreta", tok, `{"plan":"gratis","ciclo":"mensual"}`)
	if wMalo.Code != http.StatusBadRequest {
		t.Fatalf("plan gratis esperado 400, got %d", wMalo.Code)
	}

	// 3. Webhook con firma inválida → 401 (público pero firmado).
	bodyWebhook := []byte(`{"type":"subscription_authorized_payment","action":"updated","data":{"id":"` + pagoID + `"}}`)
	reqMalo := httptest.NewRequest(http.MethodPost, "/api/webhooks/mercadopago", bytes.NewReader(bodyWebhook))
	reqMalo.Header.Set("Content-Type", "application/json")
	reqMalo.Header.Set("x-signature", "ts=1,v1=deadbeef")
	reqMalo.Header.Set("x-request-id", "req-1")
	wMalaFirma := httptest.NewRecorder()
	r.ServeHTTP(wMalaFirma, reqMalo)
	if wMalaFirma.Code != http.StatusUnauthorized {
		t.Fatalf("webhook sin firma válida esperado 401, got %d", wMalaFirma.Code)
	}

	// 4. Webhook válido de cobro aprobado → activa la suscripción.
	enviarWebhook := func(requestID string) *httptest.ResponseRecorder {
		firma := firmaWebhookMP(secretoWebhook, pagoID, requestID, "1704908010", bodyWebhook)
		req := httptest.NewRequest(http.MethodPost, "/api/webhooks/mercadopago", bytes.NewReader(bodyWebhook))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("x-signature", firma)
		req.Header.Set("x-request-id", requestID)
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		return w
	}

	wWebhook := enviarWebhook("req-1")
	if wWebhook.Code != http.StatusOK {
		t.Fatalf("webhook válido esperado 200, got %d: %s", wWebhook.Code, wWebhook.Body.String())
	}

	// El plan efectivo ya es plus (GET /api/cuenta).
	wCuenta := pedirConBearer(r, http.MethodGet, "/api/cuenta", "secreta", tok, "")
	if !strings.Contains(wCuenta.Body.String(), `"plus"`) {
		t.Fatalf("tras el webhook la cuenta debe ser plus: %s", wCuenta.Body.String())
	}

	// 5. Reintento del mismo webhook (MP reintenta cada 15 min) → 200
	// sin doble activación.
	wReintento := enviarWebhook("req-2")
	if wReintento.Code != http.StatusOK {
		t.Fatalf("reintento de webhook esperado 200, got %d", wReintento.Code)
	}
	wCuenta2 := pedirConBearer(r, http.MethodGet, "/api/cuenta", "secreta", tok, "")
	if !strings.Contains(wCuenta2.Body.String(), `"plus"`) {
		t.Fatalf("tras el reintento la cuenta sigue siendo plus: %s", wCuenta2.Body.String())
	}

	// 6. Suscripción activa → iniciar otra → 409.
	wDuplicada := pedirConBearer(r, http.MethodPost, "/api/cuenta/suscripcion/iniciar",
		"secreta", tok, `{"plan":"plus","ciclo":"mensual"}`)
	if wDuplicada.Code != http.StatusConflict {
		t.Fatalf("iniciar con suscripción activa esperado 409, got %d", wDuplicada.Code)
	}

	// 7. Verificar ("Ya pagué") consulta MP en vivo y devuelve la cuenta.
	wVerificar := pedirConBearer(r, http.MethodGet, "/api/cuenta/suscripcion", "secreta", tok, "")
	if wVerificar.Code != http.StatusOK || !strings.Contains(wVerificar.Body.String(), `"sincronizada":true`) {
		t.Fatalf("verificar esperado 200 sincronizada, got %d: %s", wVerificar.Code, wVerificar.Body.String())
	}

	// 8. Cancelar → MP recibe el PUT y la cuenta queda cancelada.
	wCancelar := pedirConBearer(r, http.MethodDelete, "/api/cuenta/suscripcion", "secreta", tok, "")
	if wCancelar.Code != http.StatusOK {
		t.Fatalf("cancelar esperado 200, got %d: %s", wCancelar.Code, wCancelar.Body.String())
	}
	if estadoPreapproval != "cancelled" {
		t.Fatal("cancelar debió propagarse al servidor MP falso")
	}
	wCuenta3 := pedirConBearer(r, http.MethodGet, "/api/cuenta", "secreta", tok, "")
	if strings.Contains(wCuenta3.Body.String(), `"suscripcion":{"estado":"activa"`) {
		t.Fatalf("tras cancelar la suscripción no debe seguir activa: %s", wCuenta3.Body.String())
	}
}

// TestSuscripcionesSinMercadoPagoConfigurado: sin MP_ACCESS_TOKEN los
// endpoints de suscripción responden 503, no revientan.
func TestSuscripcionesSinMercadoPagoConfigurado(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	t.Setenv("MP_ACCESS_TOKEN", "")
	r := nuevoRouter("secreta", seguridad.NewRateLimiter(60, time.Minute))
	tok := registrarYToken(t, r, "secreta", "sinmp@test.dev")

	w := pedirConBearer(r, http.MethodPost, "/api/cuenta/suscripcion/iniciar",
		"secreta", tok, `{"plan":"plus","ciclo":"mensual"}`)
	if w.Code != http.StatusServiceUnavailable {
		t.Fatalf("sin MP configurado esperado 503, got %d", w.Code)
	}
}

// ─────────────────── Suscripciones de tienda (Google Play / App Store) ───────────────────

// TestSuscripcionGooglePlay recorre el flujo completo contra un servidor
// falso de la Play Developer API (incluido el intercambio OAuth de la
// cuenta de servicio): verificar compra → activación → RTDN → past_due.
func TestSuscripcionGooglePlay(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")

	// Cuenta de servicio falsa con clave RSA real (el JWT se firma de verdad).
	claveRSA, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	pemClave := string(pem.EncodeToMemory(&pem.Block{
		Type:  "RSA PRIVATE KEY",
		Bytes: x509.MarshalPKCS1PrivateKey(claveRSA),
	}))
	saJSON, _ := json.Marshal(map[string]string{
		"client_email": "test@carmain.iam.gserviceaccount.com",
		"private_key":  pemClave,
		"token_uri":    "https://oauth2.googleapis.com/token",
	})

	// Estado configurable que devuelve el falso.
	estadoGPlay := "SUBSCRIPTION_STATE_ACTIVE"
	var cuentaIDGPlay string
	fechaExpira := time.Now().Add(30 * 24 * time.Hour).UTC().Format(time.RFC3339)

	fake := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/token":
			w.Header().Set("Content-Type", "application/json")
			fmt.Fprint(w, `{"access_token":"tok-falso","expires_in":3600}`)
		case r.Method == "GET" && strings.Contains(r.URL.Path, "/purchases/subscriptionsv2/tokens/"):
			w.Header().Set("Content-Type", "application/json")
			fmt.Fprintf(w, `{"subscriptionState":%q,"obfuscatedExternalAccountId":%q,"lineItems":[{"productId":"carmain.plus.mensual","expiryTime":%q}]}`,
				estadoGPlay, cuentaIDGPlay, fechaExpira)
		default:
			http.NotFound(w, r)
		}
	}))
	defer fake.Close()

	t.Setenv("GOOGLEPLAY_SERVICE_ACCOUNT", string(saJSON))
	t.Setenv("GOOGLEPLAY_PACKAGE_NAME", "com.carmain.app")
	t.Setenv("GOOGLEPLAY_BASE_URL", fake.URL)
	t.Setenv("GOOGLEPLAY_TOKEN_URL", fake.URL+"/token")
	t.Setenv("GOOGLEPLAY_BRIDGE_TOKEN", "secreto-puente")

	store, _ := cuentas.NewStore("")
	r := nuevoRouterConCuentas("secreta", seguridad.NewRateLimiter(1000, time.Minute), store)
	tok := registrarYToken(t, r, "secreta", "android@test.dev")

	// El cuentaID real para el obfuscatedExternalAccountId.
	cuentaIDGPlay = cuentaIDDeToken(t, store, tok)

	// 1. Verificar compra → activa la suscripción (plan plus).
	wVerificar := pedirConBearer(r, http.MethodPost, "/api/cuenta/suscripcion/google/verificar",
		"secreta", tok, `{"purchaseToken":"tok-compra-1","productoId":"carmain.plus.mensual"}`)
	if wVerificar.Code != http.StatusOK {
		t.Fatalf("verificar google esperado 200, got %d: %s", wVerificar.Code, wVerificar.Body.String())
	}
	if !strings.Contains(wVerificar.Body.String(), `"plus"`) {
		t.Fatalf("tras verificar google la cuenta debe ser plus: %s", wVerificar.Body.String())
	}

	// 2. Producto desconocido → 400.
	wProducto := pedirConBearer(r, http.MethodPost, "/api/cuenta/suscripcion/google/verificar",
		"secreta", tok, `{"purchaseToken":"tok-compra-1","productoId":"carmain.otro"}`)
	if wProducto.Code != http.StatusBadRequest {
		t.Fatalf("producto desconocido esperado 400, got %d", wProducto.Code)
	}

	// 3. RTDN con token del puente inválido → 401.
	reqMalo := httptest.NewRequest(http.MethodPost, "/api/webhooks/googleplay",
		bytes.NewReader([]byte(`{"version":"1.0","packageName":"com.carmain.app","subscriptionNotification":{"type":6,"purchaseToken":"tok-compra-1"}}`)))
	reqMalo.Header.Set("X-Bridge-Token", "incorrecto")
	wMalo := httptest.NewRecorder()
	r.ServeHTTP(wMalo, reqMalo)
	if wMalo.Code != http.StatusUnauthorized {
		t.Fatalf("RTDN sin token válido esperado 401, got %d", wMalo.Code)
	}

	// 4. RTDN válido: IN_GRACE_PERIOD (type 6) → past_due.
	estadoGPlay = "SUBSCRIPTION_STATE_IN_GRACE_PERIOD"
	reqRTDN := httptest.NewRequest(http.MethodPost, "/api/webhooks/googleplay",
		bytes.NewReader([]byte(`{"version":"1.0","packageName":"com.carmain.app","subscriptionNotification":{"type":6,"purchaseToken":"tok-compra-1"}}`)))
	reqRTDN.Header.Set("X-Bridge-Token", "secreto-puente")
	wRTDN := httptest.NewRecorder()
	r.ServeHTTP(wRTDN, reqRTDN)
	if wRTDN.Code != http.StatusOK {
		t.Fatalf("RTDN válido esperado 200, got %d: %s", wRTDN.Code, wRTDN.Body.String())
	}
	wCuenta := pedirConBearer(r, http.MethodGet, "/api/cuenta", "secreta", tok, "")
	if !strings.Contains(wCuenta.Body.String(), `"past_due"`) {
		t.Fatalf("tras RTDN de gracia la suscripción debe ser past_due: %s", wCuenta.Body.String())
	}
}

// cuentaIDDeToken resuelve el cuentaID de un token Bearer (para configurar
// los falsos de tienda con el ID real).
func cuentaIDDeToken(t *testing.T, store *cuentas.Store, token string) string {
	t.Helper()
	cuenta, ok := store.CuentaPorToken(token)
	if !ok {
		t.Fatal("no se pudo resolver la cuenta del token")
	}
	return cuenta.ID
}

func TestRecuperacionPasswordConResendHTTPYGestionCuenta(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	codigosEnviados := make(chan string, 4)
	resendFake := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		var payload struct {
			Subject string `json:"subject"`
		}
		_ = json.Unmarshal(raw, &payload)
		re := regexp.MustCompile(`\b(\d{6})\b`)
		if m := re.FindStringSubmatch(payload.Subject); len(m) == 2 {
			codigosEnviados <- m[1]
		}
		w.WriteHeader(http.StatusOK)
		fmt.Fprint(w, `{"id":"email-test-1"}`)
	}))
	defer resendFake.Close()

	t.Setenv("RESEND_API_KEY", "re_test_123")
	t.Setenv("RESEND_API_ENDPOINT", resendFake.URL)
	t.Setenv("MAIL_FROM", "CarMain Test <no-reply@carmain.test>")
	t.Setenv("ADMIN_EMAILS", "jefe@carmain.test")

	store, _ := cuentas.NewStore("")
	r := nuevoRouterConCuentas("secreta", seguridad.NewRateLimiter(1000, time.Minute), store)

	// 1. Registrar cuenta y verificar admin dinámico por ADMIN_EMAILS.
	tokAdmin := registrarYToken(t, r, "secreta", "jefe@carmain.test")
	wAdmin := pedirConBearer(r, http.MethodGet, "/api/cuenta", "secreta", tokAdmin, "")
	if wAdmin.Code != http.StatusOK || !strings.Contains(wAdmin.Body.String(), `"esAdmin":true`) {
		t.Fatalf("cuenta admin esperada con esAdmin:true, got %d %s", wAdmin.Code, wAdmin.Body.String())
	}

	// 2. Registrar cuenta normal.
	tokUser := registrarYToken(t, r, "secreta", "olvidadizo@carmain.test")

	// 3. Anti-enumeración: correo inexistente responde 200 igual.
	wNoExiste := pedirJSON(r, http.MethodPost, "/api/auth/recuperar/solicitar", "secreta",
		`{"email":"nadie@carmain.test"}`)
	if wNoExiste.Code != http.StatusOK {
		t.Fatalf("solicitud a correo inexistente debe responder 200, got %d", wNoExiste.Code)
	}

	// 4. Solicitar recuperación real → Resend recibe código OTP.
	wRec := pedirJSON(r, http.MethodPost, "/api/auth/recuperar/solicitar", "secreta",
		`{"email":"olvidadizo@carmain.test"}`)
	if wRec.Code != http.StatusOK {
		t.Fatalf("solicitar recuperación falló: %d %s", wRec.Code, wRec.Body.String())
	}
	var otpReset string
	select {
	case otpReset = <-codigosEnviados:
	case <-time.After(3 * time.Second):
		t.Fatal("Resend falso no recibió el código de recuperación")
	}

	// 5. Confirmar nueva contraseña → revoca tokUser y permite login nuevo.
	wConf := pedirJSON(r, http.MethodPost, "/api/auth/recuperar/confirmar", "secreta",
		fmt.Sprintf(`{"email":"olvidadizo@carmain.test","codigo":%q,"nuevaPassword":"NuevaClaveSegura1"}`, otpReset))
	if wConf.Code != http.StatusOK {
		t.Fatalf("confirmar reset falló: %d %s", wConf.Code, wConf.Body.String())
	}
	if wOld := pedirConBearer(r, http.MethodGet, "/api/cuenta", "secreta", tokUser, ""); wOld.Code != http.StatusUnauthorized {
		t.Fatalf("token antiguo debía expirar tras reset (401), got %d", wOld.Code)
	}
	wLogin := pedirJSON(r, http.MethodPost, "/api/auth/login", "secreta",
		`{"email":"olvidadizo@carmain.test","password":"NuevaClaveSegura1"}`)
	if wLogin.Code != http.StatusOK {
		t.Fatalf("login con nueva contraseña falló: %d %s", wLogin.Code, wLogin.Body.String())
	}
	var loginRes struct {
		Token string `json:"token"`
	}
	_ = json.Unmarshal(wLogin.Body.Bytes(), &loginRes)

	// 6. Actualizar nombre y cambiar contraseña autenticado.
	wPatch := pedirConBearer(r, http.MethodPatch, "/api/cuenta", "secreta", loginRes.Token, `{"nombre":"Carlos M"}`)
	if wPatch.Code != http.StatusOK || !strings.Contains(wPatch.Body.String(), `"Carlos M"`) {
		t.Fatalf("PATCH /api/cuenta falló: %d %s", wPatch.Code, wPatch.Body.String())
	}
	wPass := pedirConBearer(r, http.MethodPost, "/api/cuenta/password", "secreta", loginRes.Token,
		`{"passwordActual":"NuevaClaveSegura1","nuevaPassword":"ClaveSuperFinal2"}`)
	if wPass.Code != http.StatusOK {
		t.Fatalf("POST /api/cuenta/password falló: %d %s", wPass.Code, wPass.Body.String())
	}

	// 7. /api/cuenta/interes ya exige autenticación.
	if wInt := pedirJSON(r, http.MethodPost, "/api/cuenta/interes", "secreta", `{"plan":"plus"}`); wInt.Code != http.StatusUnauthorized {
		t.Fatalf("/api/cuenta/interes sin auth esperaba 401, got %d", wInt.Code)
	}

	// 8. Eliminar cuenta exige contraseña y revoca la sesión.
	wDel := pedirConBearer(r, http.MethodDelete, "/api/cuenta", "secreta", loginRes.Token, `{"password":"ClaveSuperFinal2"}`)
	if wDel.Code != http.StatusOK {
		t.Fatalf("DELETE /api/cuenta falló: %d %s", wDel.Code, wDel.Body.String())
	}
	if wAfter := pedirConBearer(r, http.MethodGet, "/api/cuenta", "secreta", loginRes.Token, ""); wAfter.Code != http.StatusUnauthorized {
		t.Fatalf("tras eliminar cuenta debía responder 401, got %d", wAfter.Code)
	}
}
