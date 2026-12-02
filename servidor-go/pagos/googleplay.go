// Package pagos — cliente de Google Play Billing (verificación server-side).
//
// Flujo: la app compra con Play Billing → envía el purchaseToken a
// /api/cuenta/suscripcion/google/verificar → este cliente consulta la Play
// Developer API (purchases.subscriptionsv2.get) → el servidor activa la
// suscripción. Los RTDN (Real-Time Developer Notifications) llegan vía
// Pub/Sub → Cloud Function → /api/webhooks/googleplay como pista; la API
// siempre es la verdad.
package pagos

import (
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"
)

const (
	googleAPIBase  = "https://androidpublisher.googleapis.com"
	googleTokenURL = "https://oauth2.googleapis.com/token"
	googleScope   = "https://www.googleapis.com/auth/androidpublisher"
	maxBytesGPlay  = 1 << 18
)

// Estados de subscriptionState en la Play Developer API.
const (
	GPlayActiva    = "SUBSCRIPTION_STATE_ACTIVE"
	GPlayGracia    = "SUBSCRIPTION_STATE_IN_GRACE_PERIOD"
	GPlayEnEspera  = "SUBSCRIPTION_STATE_ON_HOLD"
	GPlayCancelada = "SUBSCRIPTION_STATE_CANCELED" // cancelada pero vigente hasta expiry
	GPlayPendiente = "SUBSCRIPTION_STATE_PENDING"
	GPlayExpirada  = "SUBSCRIPTION_STATE_EXPIRED"
	GPlayPausada   = "SUBSCRIPTION_STATE_PAUSED"
)

// ClienteGooglePlay verifica suscripciones contra la Play Developer API.
type ClienteGooglePlay struct {
	cuentaServicio []byte // JSON de la cuenta de servicio (credenciales)
	packageName    string
	baseURL        string
	tokenURL       string
	httpClient     *http.Client

	mu          sync.Mutex
	accessToken string
	tokenExpira time.Time
}

// GooglePlayDesdeEnv construye el cliente desde GOOGLEPLAY_SERVICE_ACCOUNT
// (JSON) y GOOGLEPLAY_PACKAGE_NAME. nil si no está configurado: los
// endpoints de Google Play responden 503.
func GooglePlayDesdeEnv() *ClienteGooglePlay {
	sa := strings.TrimSpace(os.Getenv("GOOGLEPLAY_SERVICE_ACCOUNT"))
	pkg := strings.TrimSpace(os.Getenv("GOOGLEPLAY_PACKAGE_NAME"))
	if sa == "" || pkg == "" {
		return nil
	}
	base := strings.TrimSpace(os.Getenv("GOOGLEPLAY_BASE_URL"))
	if base == "" {
		base = googleAPIBase
	}
	tokenURL := strings.TrimSpace(os.Getenv("GOOGLEPLAY_TOKEN_URL"))
	if tokenURL == "" {
		tokenURL = googleTokenURL
	}
	return &ClienteGooglePlay{
		cuentaServicio: []byte(sa),
		packageName:    pkg,
		baseURL:        base,
		tokenURL:       tokenURL,
		httpClient:     &http.Client{Timeout: 12 * time.Second},
	}
}

// Configurado indica si el cliente puede operar.
func (c *ClienteGooglePlay) Configurado() bool {
	return c != nil && len(c.cuentaServicio) > 0 && c.packageName != ""
}

// SuscripcionGoogle es la vista verificada de una suscripción de Play.
type SuscripcionGoogle struct {
	Estado     string    // GPlay* constants
	Expira     time.Time // lineItems[0].expiryTime
	ProductoID string    // lineItems[0].productId
	CuentaID   string    // obfuscatedExternalAccountId (el cuentaID nuestro)
}

// VerificarSuscripcion consulta purchases.subscriptionsv2.get — la fuente
// de verdad del estado de la suscripción.
func (c *ClienteGooglePlay) VerificarSuscripcion(purchaseToken string) (*SuscripcionGoogle, error) {
	if !c.Configurado() {
		return nil, errors.New("cliente de Google Play no configurado")
	}
	token, err := c.token()
	if err != nil {
		return nil, err
	}

	url := fmt.Sprintf("%s/androidpublisher/v3/applications/%s/purchases/subscriptionsv2/tokens/%s",
		c.baseURL, c.packageName, purchaseToken)
	req, err := http.NewRequest(http.MethodGet, url, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", "Bearer "+token)

	resp, err := c.httpClient.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, maxBytesGPlay))
	if err != nil {
		return nil, err
	}
	if resp.StatusCode >= 400 {
		return nil, fmt.Errorf("googleplay subscriptionsv2 -> %d: %s", resp.StatusCode, truncar(string(raw), 300))
	}

	var body struct {
		SubscriptionState string `json:"subscriptionState"`
		ObfuscatedAccount string `json:"obfuscatedExternalAccountId"`
		LineItems         []struct {
			ProductID   string `json:"productId"`
			ExpiryTime  string `json:"expiryTime"`
		} `json:"lineItems"`
	}
	if err := json.Unmarshal(raw, &body); err != nil {
		return nil, fmt.Errorf("respuesta de googleplay no es JSON válido: %w", err)
	}

	sus := &SuscripcionGoogle{
		Estado:   body.SubscriptionState,
		CuentaID: body.ObfuscatedAccount,
	}
	if len(body.LineItems) > 0 {
		sus.ProductoID = body.LineItems[0].ProductID
		sus.Expira = ParsearFechaMP(body.LineItems[0].ExpiryTime) // RFC3339 igual que MP
	}
	return sus, nil
}

// NotificacionRTDN es el sobre que Play publica en Pub/Sub y la Cloud
// Function reenvía a nuestro webhook.
type NotificacionRTDN struct {
	Version      string `json:"version"`
	PackageName  string `json:"packageName"`
	EventTime    string `json:"eventTimeMillis"`
	Subscription *struct {
		Type           int    `json:"type"` // 1..13
		PurchaseToken  string `json:"purchaseToken"`
		SubscriptionID string `json:"subscriptionId"`
	} `json:"subscriptionNotification"`
}

// ─────────────────── OAuth2 con cuenta de servicio (JWT RS256) ───────────────────

type cuentaServicioGoogle struct {
	ClientEmail string `json:"client_email"`
	PrivateKey  string `json:"private_key"`
	TokenURI    string `json:"token_uri"`
}

// token obtiene (y cachea) un access token con el flujo JWT-bearer de
// OAuth2: firma RS256 del JWT con la clave privada de la cuenta de servicio.
func (c *ClienteGooglePlay) token() (string, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.accessToken != "" && time.Now().Add(time.Minute).Before(c.tokenExpira) {
		return c.accessToken, nil
	}

	var sa cuentaServicioGoogle
	if err := json.Unmarshal(c.cuentaServicio, &sa); err != nil {
		return "", fmt.Errorf("cuenta de servicio inválida: %w", err)
	}

	ahora := time.Now().Unix()
	header := base64urlBytes([]byte(`{"alg":"RS256","typ":"JWT"}`))
	claims, _ := json.Marshal(map[string]any{
		"iss":   sa.ClientEmail,
		"scope": googleScope,
		"aud":   sa.TokenURI,
		"exp":   ahora + 3600,
		"iat":   ahora,
	})
	porFirmar := string(header) + "." + string(base64urlBytes(claims))

	clavePrivada, err := parsearClavePEM(sa.PrivateKey)
	if err != nil {
		return "", err
	}
	sum := sha256.Sum256([]byte(porFirmar))
	firma, err := rsa.SignPKCS1v15(rand.Reader, clavePrivada, crypto.SHA256, sum[:])
	if err != nil {
		return "", err
	}
	jwt := porFirmar + "." + string(base64urlBytes(firma))

	// Intercambio del JWT por access token.
	form := "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=" + jwt
	resp, err := c.httpClient.Post(c.tokenURL, "application/x-www-form-urlencoded", strings.NewReader(form))
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 16<<10))
	if err != nil {
		return "", err
	}
	if resp.StatusCode >= 400 {
		return "", fmt.Errorf("oauth google -> %d: %s", resp.StatusCode, truncar(string(raw), 300))
	}
	var tok struct {
		AccessToken string `json:"access_token"`
		ExpiresIn   int    `json:"expires_in"`
	}
	if err := json.Unmarshal(raw, &tok); err != nil || tok.AccessToken == "" {
		return "", fmt.Errorf("respuesta oauth sin access_token: %s", truncar(string(raw), 200))
	}
	c.accessToken = tok.AccessToken
	c.tokenExpira = time.Now().Add(time.Duration(tok.ExpiresIn) * time.Second)
	return c.accessToken, nil
}

// parsearClavePEM decodifica la clave privada RSA en formato PEM de la
// cuenta de servicio (PKCS#8 o PKCS#1).
func parsearClavePEM(pemStr string) (*rsa.PrivateKey, error) {
	bloque, _ := pem.Decode([]byte(pemStr))
	if bloque == nil {
		return nil, errors.New("clave privada de la cuenta de servicio no es PEM válido")
	}
	if clave, err := x509.ParsePKCS8PrivateKey(bloque.Bytes); err == nil {
		if rsaClave, ok := clave.(*rsa.PrivateKey); ok {
			return rsaClave, nil
		}
	}
	return x509.ParsePKCS1PrivateKey(bloque.Bytes)
}

func base64urlBytes(b []byte) []byte {
	enc := make([]byte, base64.RawURLEncoding.EncodedLen(len(b)))
	base64.RawURLEncoding.Encode(enc, b)
	return enc
}
