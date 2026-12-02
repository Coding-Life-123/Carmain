// Package pagos integra Mercado Pago Suscripciones (Colombia): creación
// de suscripciones con cobros recurrentes automáticos, consulta de estado
// y validación de webhooks firmados.
//
// Modelo de confianza: los datos de tarjeta van del navegador del usuario
// directo a Mercado Pago (checkout hospedado vía init_point) — jamás
// pasan por este servidor. Aquí solo viajan el access token (server-side)
// y la clave de webhooks.
package pagos

import (
	"bytes"
	"crypto/hmac"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"time"
)

const (
	baseURLProduccion = "https://api.mercadopago.com"
	maxBytesRespuesta = 1 << 18 // 256 KB: las respuestas de preapproval son pequeñas
)

// ClienteMercadoPago habla con la API de suscripciones de Mercado Pago.
type ClienteMercadoPago struct {
	accessToken    string
	secretoWebhook string // clave secreta de la aplicación (validación x-signature)
	baseURL        string
	httpClient     *http.Client
}

// DesdeEnv construye el cliente desde MP_ACCESS_TOKEN y MP_WEBHOOK_SECRET.
// Retorna nil si no hay access token configurado: los endpoints de pago
// responden 503 (pagos no configurados en este servidor).
func DesdeEnv() *ClienteMercadoPago {
	token := strings.TrimSpace(os.Getenv("MP_ACCESS_TOKEN"))
	if token == "" {
		return nil
	}
	secreto := strings.TrimSpace(os.Getenv("MP_WEBHOOK_SECRET"))
	base := strings.TrimSpace(os.Getenv("MP_BASE_URL"))
	if base == "" {
		base = baseURLProduccion
	}
	return &ClienteMercadoPago{
		accessToken:    token,
		secretoWebhook: secreto,
		baseURL:        base,
		httpClient:     &http.Client{Timeout: 12 * time.Second},
	}
}

// Configurado indica si el cliente puede operar.
func (c *ClienteMercadoPago) Configurado() bool {
	return c != nil && c.accessToken != ""
}

// ─────────────────────────── Tipos MP ───────────────────────────

// SuscripcionMP es la vista de un preapproval de Mercado Pago.
type SuscripcionMP struct {
	ID                string    `json:"id"`
	Status            string    `json:"status"` // pending | authorized | cancelled
	InitPoint         string    `json:"init_point"`
	ExternalReference string    `json:"external_reference"`
	PayerEmail        string    `json:"payer_email"`
	NextPaymentDate   time.Time `json:"-"`
	RawNextPayment    string    `json:"next_payment_date"`
}

// PagoAutorizadoMP es la vista de un cobro recurrente (authorized_payment).
type PagoAutorizadoMP struct {
	ID           string    `json:"id"`
	PreapprovalID string   `json:"preapproval_id"`
	Status       string    `json:"status"` // approved | rejected | recurred | ...
	Type         string    `json:"type"`
}

// CrearSuscripcionParams son los parámetros para crear la suscripción.
type CrearSuscripcionParams struct {
	Reason            string
	ExternalReference string // cuentaID del dueño
	PayerEmail        string
	Monto             float64 // COP, unidades mayores (14900 = $14.900)
	Frequency         int     // meses entre cobros
	BackURL           string
}

// ─────────────────────────── Operaciones ───────────────────────────

// CrearSuscripcion crea el preapproval en estado "pending" y retorna el
// init_point donde el usuario paga el primer cobro (y vincula su tarjeta
// para los cobros automáticos).
func (c *ClienteMercadoPago) CrearSuscripcion(p CrearSuscripcionParams) (*SuscripcionMP, error) {
	body := map[string]any{
		"reason":            p.Reason,
		"external_reference": p.ExternalReference,
		"payer_email":        p.PayerEmail,
		"back_url":           p.BackURL,
		"status":             "pending",
		"auto_recurring": map[string]any{
			"frequency":          p.Frequency,
			"frequency_type":     "months",
			"transaction_amount": p.Monto,
			"currency_id":        "COP",
		},
	}
	var res SuscripcionMP
	if err := c.do("POST", "/preapproval", body, &res); err != nil {
		return nil, err
	}
	if res.ID == "" || res.InitPoint == "" {
		return nil, fmt.Errorf("respuesta de preapproval sin id/init_point: %+v", res)
	}
	return &res, nil
}

// ObtenerPreapproval consulta el estado actual de la suscripción en MP.
func (c *ClienteMercadoPago) ObtenerPreapproval(id string) (*SuscripcionMP, error) {
	var res SuscripcionMP
	if err := c.do("GET", "/preapproval/"+id, nil, &res); err != nil {
		return nil, err
	}
	return &res, nil
}

// ObtenerPagoAutorizado consulta un cobro recurrente por su id.
func (c *ClienteMercadoPago) ObtenerPagoAutorizado(id string) (*PagoAutorizadoMP, error) {
	var res PagoAutorizadoMP
	if err := c.do("GET", "/authorized_payments/"+id, nil, &res); err != nil {
		return nil, err
	}
	return &res, nil
}

// CancelarSuscripcion cancela la suscripción en Mercado Pago.
func (c *ClienteMercadoPago) CancelarSuscripcion(id string) error {
	return c.do("PUT", "/preapproval/"+id, map[string]any{"status": "cancelled"}, nil)
}

// ─────────────────────────── Webhooks ───────────────────────────

// NotificacionWebhook es el cuerpo que envía Mercado Pago a la URL de
// webhooks: {type, action, data.id}.
type NotificacionWebhook struct {
	Type   string `json:"type"`
	Action string `json:"action"`
	Data   struct {
		ID string `json:"id"`
	} `json:"data"`
}

// ValidarFirmaWebhook verifica el header x-signature de Mercado Pago
// (formato "ts=<unix>,v1=<hex>") contra el manifiesto oficial: HMAC
// SHA-256 de "id:<data.id>;request-id:<x-request-id>;ts:<ts>;" + body
// crudo, con la clave secreta de la aplicación. Comparación constant-time.
func (c *ClienteMercadoPago) ValidarFirmaWebhook(
	xSignature, xRequestID, dataID string,
	body []byte,
) bool {
	if c == nil || c.secretoWebhook == "" {
		return false
	}
	ts, v1, ok := parsearFirma(xSignature)
	if !ok || ts == "" || v1 == "" {
		return false
	}
	manifesto := "id:" + dataID + ";request-id:" + xRequestID + ";ts:" + ts + ";" + string(body)
	mac := hmac.New(sha256.New, []byte(c.secretoWebhook))
	mac.Write([]byte(manifesto))
	esperado := fmt.Sprintf("%x", mac.Sum(nil))
	return subtle.ConstantTimeCompare([]byte(esperado), []byte(strings.ToLower(v1))) == 1
}

// parsearFirma extrae ts y v1 del header x-signature.
func parsearFirma(header string) (ts, v1 string, ok bool) {
	for _, parte := range strings.Split(header, ",") {
		kv := strings.SplitN(strings.TrimSpace(parte), "=", 2)
		if len(kv) != 2 {
			continue
		}
		switch kv[0] {
		case "ts":
			ts = kv[1]
		case "v1":
			v1 = kv[1]
		}
	}
	return ts, v1, ts != "" && v1 != ""
}

// ParsearFechaMP tolera los formatos de fecha de Mercado Pago
// (RFC3339 con offset, con milisegundos, o fecha simple).
func ParsearFechaMP(s string) time.Time {
	if s == "" {
		return time.Time{}
	}
	for _, layout := range []string{time.RFC3339, "2006-01-02T15:04:05.000-07:00", "2006-01-02"} {
		if t, err := time.Parse(layout, s); err == nil {
			return t
		}
	}
	return time.Time{}
}

// ─────────────────────────── HTTP ───────────────────────────

func (c *ClienteMercadoPago) do(metodo, ruta string, body any, destino any) error {
	if !c.Configurado() {
		return errors.New("cliente de Mercado Pago no configurado")
	}
	var reader io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			return err
		}
		reader = bytes.NewReader(raw)
	}
	req, err := http.NewRequest(metodo, c.baseURL+ruta, reader)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+c.accessToken)
	req.Header.Set("Content-Type", "application/json")

	resp, err := c.httpClient.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()

	// LimitReader: nunca confiar en el tamaño de la respuesta remota.
	limited := io.LimitReader(resp.Body, maxBytesRespuesta)
	raw, err := io.ReadAll(limited)
	if err != nil {
		return err
	}
	if resp.StatusCode >= 400 {
		// El cuerpo de error de MP trae mensaje útil para el log (no al usuario).
		return fmt.Errorf("mercadopago %s %s -> %d: %s",
			metodo, ruta, resp.StatusCode, truncar(string(raw), 300))
	}
	if destino == nil {
		return nil
	}
	if err := json.Unmarshal(raw, destino); err != nil {
		return fmt.Errorf("respuesta de mercadopago no es JSON válido: %w", err)
	}
	return nil
}

func truncar(s string, n int) string {
	if len(s) > n {
		return s[:n] + "…"
	}
	return s
}
