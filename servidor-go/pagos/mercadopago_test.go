package pagos

import (
	"crypto/hmac"
	"crypto/sha256"
	"fmt"
	"testing"
)

// firmaValida calcula el header x-signature como lo hace Mercado Pago:
// HMAC SHA-256 del manifiesto "id:<data.id>;request-id:<x-request-id>;ts:<ts>;"
// + body crudo, con la clave secreta de la aplicación.
func firmaValida(secreto, dataID, requestID, ts string, body []byte) string {
	manifesto := "id:" + dataID + ";request-id:" + requestID + ";ts:" + ts + ";" + string(body)
	mac := hmac.New(sha256.New, []byte(secreto))
	mac.Write([]byte(manifesto))
	return "ts=" + ts + ",v1=" + fmt.Sprintf("%x", mac.Sum(nil))
}

func TestValidarFirmaWebhook(t *testing.T) {
	const secreto = "test_secret_123"
	c := &ClienteMercadoPago{
		accessToken:    "TEST-token",
		secretoWebhook: secreto,
		baseURL:        "http://localhost:0",
	}

	body := []byte(`{"type":"subscription_authorized_payment","action":"updated","data":{"id":"pago-123"}}`)
	const dataID = "pago-123"
	const requestID = "req-abc"
	const ts = "1704908010"

	// Firma correcta → válida.
	firma := firmaValida(secreto, dataID, requestID, ts, body)
	if !c.ValidarFirmaWebhook(firma, requestID, dataID, body) {
		t.Fatal("firma válida fue rechazada")
	}

	// Body alterado (atacante modifica el monto en tránsito) → rechazada.
	if c.ValidarFirmaWebhook(firma, requestID, dataID, []byte(`{"type":"hack"}`)) {
		t.Fatal("firma con body alterado fue aceptada")
	}

	// Clave incorrecta → rechazada.
	otra := &ClienteMercadoPago{accessToken: "x", secretoWebhook: "otra_clave", baseURL: "http://localhost:0"}
	if otra.ValidarFirmaWebhook(firma, requestID, dataID, body) {
		t.Fatal("firma con clave incorrecta fue aceptada")
	}

	// Header malformado → rechazada.
	if c.ValidarFirmaWebhook("garbage", requestID, dataID, body) {
		t.Fatal("header malformado fue aceptado")
	}
	if c.ValidarFirmaWebhook("", requestID, dataID, body) {
		t.Fatal("header vacío fue aceptado")
	}

	// Sin secreto configurado → rechazada (fail closed).
	vacio := &ClienteMercadoPago{accessToken: "x"}
	if vacio.ValidarFirmaWebhook(firma, requestID, dataID, body) {
		t.Fatal("sin secreto de webhook no debe validar nada")
	}
}

func TestParsearFechaMP(t *testing.T) {
	casos := []struct {
		entrada string
		valida  bool
	}{
		{"2026-12-01T11:12:25.892-04:00", true},
		{"2026-12-01T11:12:25Z", true},
		{"2026-12-01", true},
		{"", false},
		{"fecha-invalida", false},
	}
	for _, caso := range casos {
		f := ParsearFechaMP(caso.entrada)
		if caso.valida && f.IsZero() {
			t.Fatalf("%q debería parsear, got zero", caso.entrada)
		}
		if !caso.valida && !f.IsZero() {
			t.Fatalf("%q no debería parsear, got %v", caso.entrada, f)
		}
	}
}
