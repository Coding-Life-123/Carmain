package cuentas

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"math/big"
	"net/http"
	"os"
	"strings"
	"time"
)

const resendDefaultEndpoint = "https://api.resend.com/emails"

// Mailer abstrae el envío de correos transaccionales (recuperación de
// contraseña y verificación de correo) para poder usar Resend en producción
// y un driver en memoria/consola en desarrollo y tests.
type Mailer interface {
	Nombre() string
	EnviarCodigoRecuperacion(ctx context.Context, email, nombre, codigo string, expiraMin int) error
	EnviarCodigoVerificacion(ctx context.Context, email, nombre, codigo string, expiraMin int) error
}

// ResendMailer envía correos mediante la API HTTP de Resend (puerto 443).
type ResendMailer struct {
	APIKey     string
	From       string
	Endpoint   string
	HTTPClient *http.Client
}

// NewResendMailer construye un cliente de Resend con valores por defecto seguros.
func NewResendMailer(apiKey, from string) *ResendMailer {
	fromLimpio := strings.TrimSpace(from)
	if fromLimpio == "" {
		fromLimpio = "CarMain <onboarding@resend.dev>"
	}
	endpoint := strings.TrimSpace(os.Getenv("RESEND_API_ENDPOINT"))
	if endpoint == "" {
		endpoint = resendDefaultEndpoint
	}
	return &ResendMailer{
		APIKey:   strings.TrimSpace(apiKey),
		From:     fromLimpio,
		Endpoint: endpoint,
		HTTPClient: &http.Client{
			Timeout: 10 * time.Second,
		},
	}
}

func (m *ResendMailer) Nombre() string { return "resend" }

func (m *ResendMailer) EnviarCodigoRecuperacion(
	ctx context.Context,
	email, nombre, codigo string,
	expiraMin int,
) error {
	saludo := saludoCorreo(nombre)
	asunto := fmt.Sprintf("Tu código de recuperación de CarMain: %s", codigo)
	texto := fmt.Sprintf(
		"%s\n\nRecibimos una solicitud para restablecer la contraseña de tu cuenta en CarMain.\n\n"+
			"Tu código de verificación es: %s\n"+
			"Caduca en %d minutos.\n\n"+
			"Si no solicitaste este cambio, puedes ignorar este mensaje: tu contraseña actual seguirá intacta.\n",
		saludo, codigo, expiraMin,
	)
	html := fmt.Sprintf(
		`<div style="font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;max-width:480px;margin:0 auto;padding:24px;color:#111827">`+
			`<h2 style="margin:0 0 12px;color:#0F172A">Recuperación de contraseña · CarMain</h2>`+
			`<p style="margin:0 0 16px;line-height:1.5">%s Recibimos una solicitud para restablecer tu contraseña.</p>`+
			`<div style="background:#F3F4F6;border-radius:12px;padding:18px;text-align:center;margin:16px 0">`+
			`<span style="font-size:28px;font-weight:700;letter-spacing:6px;color:#1D4ED8">%s</span>`+
			`</div>`+
			`<p style="margin:0 0 12px;font-size:14px;color:#4B5563">Este código caduca en <strong>%d minutos</strong> y solo puede usarse una vez.</p>`+
			`<p style="margin:0;font-size:13px;color:#6B7280">Si no solicitaste este cambio, ignora este correo.</p>`+
			`</div>`,
		htmlEscapeBasico(saludo), htmlEscapeBasico(codigo), expiraMin,
	)
	return m.enviar(ctx, email, asunto, texto, html)
}

func (m *ResendMailer) EnviarCodigoVerificacion(
	ctx context.Context,
	email, nombre, codigo string,
	expiraMin int,
) error {
	saludo := saludoCorreo(nombre)
	asunto := fmt.Sprintf("Verifica tu correo en CarMain: %s", codigo)
	texto := fmt.Sprintf(
		"%s\n\nUsa este código para verificar tu correo electrónico en CarMain y poder recuperar tu cuenta si algún día olvidas tu contraseña.\n\n"+
			"Código de verificación: %s\n"+
			"Caduca en %d minutos.\n",
		saludo, codigo, expiraMin,
	)
	html := fmt.Sprintf(
		`<div style="font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;max-width:480px;margin:0 auto;padding:24px;color:#111827">`+
			`<h2 style="margin:0 0 12px;color:#0F172A">Verifica tu correo · CarMain</h2>`+
			`<p style="margin:0 0 16px;line-height:1.5">%s Ingresa este código en la app para confirmar tu correo electrónico.</p>`+
			`<div style="background:#F3F4F6;border-radius:12px;padding:18px;text-align:center;margin:16px 0">`+
			`<span style="font-size:28px;font-weight:700;letter-spacing:6px;color:#059669">%s</span>`+
			`</div>`+
			`<p style="margin:0 0 12px;font-size:14px;color:#4B5563">Caduca en <strong>%d minutos</strong>.</p>`+
			`<p style="margin:0;font-size:13px;color:#6B7280">Si no creaste una cuenta en CarMain, ignora este mensaje.</p>`+
			`</div>`,
		htmlEscapeBasico(saludo), htmlEscapeBasico(codigo), expiraMin,
	)
	return m.enviar(ctx, email, asunto, texto, html)
}

func (m *ResendMailer) enviar(ctx context.Context, to, subject, text, html string) error {
	if strings.TrimSpace(m.APIKey) == "" {
		return errors.New("RESEND_API_KEY no configurada")
	}
	endpoint := m.Endpoint
	if endpoint == "" {
		endpoint = resendDefaultEndpoint
	}
	client := m.HTTPClient
	if client == nil {
		client = &http.Client{Timeout: 10 * time.Second}
	}

	payload := map[string]any{
		"from":    m.From,
		"to":      []string{to},
		"subject": subject,
		"text":    text,
		"html":    html,
	}
	body, err := json.Marshal(payload)
	if err != nil {
		return err
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+m.APIKey)
	req.Header.Set("Content-Type", "application/json")

	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()

	respBody, _ := io.ReadAll(io.LimitReader(resp.Body, 4<<10))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("resend status=%d body=%s", resp.StatusCode, strings.TrimSpace(string(respBody)))
	}
	return nil
}

// DevMailer imprime los códigos OTP solo en entornos de desarrollo donde
// ALLOW_DEV_MAILER=true está habilitado explícitamente.
type DevMailer struct{}

func (DevMailer) Nombre() string { return "dev-log" }

func (DevMailer) EnviarCodigoRecuperacion(_ context.Context, email, _ string, codigo string, expiraMin int) error {
	log.Printf("[dev-mailer] RECUPERACION para=%s codigo=%s expira=%dm", email, codigo, expiraMin)
	return nil
}

func (DevMailer) EnviarCodigoVerificacion(_ context.Context, email, _ string, codigo string, expiraMin int) error {
	log.Printf("[dev-mailer] VERIFICACION para=%s codigo=%s expira=%dm", email, codigo, expiraMin)
	return nil
}

// MailerDesdeEnv construye el driver de correo según las variables de entorno:
// RESEND_API_KEY (+ MAIL_FROM opcional) para producción, o DevMailer si
// ALLOW_DEV_MAILER=true. Retorna nil si no hay correo configurado.
func MailerDesdeEnv() Mailer {
	if key := strings.TrimSpace(os.Getenv("RESEND_API_KEY")); key != "" {
		return NewResendMailer(key, os.Getenv("MAIL_FROM"))
	}
	if strings.EqualFold(strings.TrimSpace(os.Getenv("ALLOW_DEV_MAILER")), "true") {
		return DevMailer{}
	}
	return nil
}

// GenerarCodigoOTP6 genera un código numérico criptográfico de 6 dígitos (000000–999999).
func GenerarCodigoOTP6() (string, error) {
	n, err := rand.Int(rand.Reader, big.NewInt(1000000))
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("%06d", n.Int64()), nil
}

func saludoCorreo(nombre string) string {
	n := strings.TrimSpace(nombre)
	if n == "" {
		return "Hola,"
	}
	return "Hola " + n + ","
}

func htmlEscapeBasico(s string) string {
	r := strings.NewReplacer(
		"&", "&amp;",
		"<", "&lt;",
		">", "&gt;",
		`"`, "&#34;",
		"'", "&#39;",
	)
	return r.Replace(s)
}
