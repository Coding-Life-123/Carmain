// Package pagos — validación de App Store (Apple In-App Purchase).
//
// StoreKit 2 y las App Store Server Notifications V2 firman sus payloads
// como JWS (ES256) con una cadena x5c que debe verificarse contra el
// Apple Root CA. Este archivo implementa esa validación con stdlib y la
// raíz embebida — sin tocar endpoints legacy de receipts.
package pagos

import (
	"crypto/ecdsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"math/big"
	"time"
)

// appleRootCAG3 es el certificado raíz de Apple (público, estable desde
// 2014 hasta 2039) contra el que se valida toda la cadena x5c.
// https://www.apple.com/certificateauthority/AppleRootCA-G3.cer
const appleRootCAG3PEM = `-----BEGIN CERTIFICATE-----
MIICQzCCAcmgAwIBAgIILcX8iNLFS5UwCgYIKoZIzj0EAwMwZzEbMBkGA1UEAwwS
QXBwbGUgUm9vdCBDQSAtIEczMSYwJAYDVQQLDB1BcHBsZSBDZXJ0aWZpY2F0aW9u
IEF1dGhvcml0eTETMBEGA1UECgwKQXBwbGUgSW5jLjELMAkGA1UEBhMCVVMwHhcN
MTQwNDMwMTgxOTA2WhcNMzkwNDMwMTgxOTA2WjBnMRswGQYDVQQDDBJBcHBsZSBS
b290IENBIC0gRzMxJjAkBgNVBAsMHUFwcGxlIENlcnRpZmljYXRpb24gQXV0aG9y
aXR5MRMwEQYDVQQKDApBcHBsZSBJbmMuMQswCQYDVQQGEwJVUzB2MBAGByqGSM49
AgEGBSuBBAAiA2IABJjpLz1AcqTtkyJygRMc3RCV8cWjTnHcFBbZDuWmBSp3ZHtf
TjjTuxxEtX/1H7YyYl3J6YRbTzBPEVoA/VhYDKX1DyxNB0cTddqXl5dvMVztK517
IDvYuVTZXpmkOlEKMaNCMEAwHQYDVR0OBBYEFLuw3qFYM4iapIqZ3r6966/ayySr
MA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMAoGCCqGSM49BAMDA2gA
MGUCMQCD6cHEFl4aXTQY2e3v9GwOAEZLuN+yRhHFD/3meoyhpmvOwgPUnPWTxnS4
at+qIxUCMG1mihDK1A3UT82NQz60imOlM27jbdoXt2QfyFMm+YhidDkLF1vLUagM
6BgD56KyKA==
-----END CERTIFICATE-----`

// oidIAPApple es el OID del certificado hoja que Apple emite para
// transacciones In-App Purchase (1.2.840.113635.100.6.11.1).
const oidIAPApple = "1.2.840.113635.100.6.11.1"

// appleRootPool es el pool de raíces de confianza (Apple Root CA G3).
var appleRootPool = func() *x509.CertPool {
	bloque, _ := pem.Decode([]byte(appleRootCAG3PEM))
	if bloque == nil {
		panic("apple root CA embebida es inválida")
	}
	cert, err := x509.ParseCertificate(bloque.Bytes)
	if err != nil {
		panic("apple root CA embebida no parsea: " + err.Error())
	}
	pool := x509.NewCertPool()
	pool.AddCert(cert)
	return pool
}()

// ReemplazarRootsParaTests sustituye el pool de raíces de confianza —
// SOLO para tests: permite validar cadenas JWS generadas por el propio
// test en vez de la raíz real de Apple (que por diseño no se puede
// falsificar). Nunca llamar en producción.
func ReemplazarRootsParaTests(pool *x509.CertPool) {
	appleRootPool = pool
}

// ValidarJWSApple valida un JWS firmado por Apple (signedPayload de ASSN
// V2 o signedTransactionInfo de StoreKit 2): cadena x5c contra la raíz
// embebida, vigencia del certificado hoja, OID de IAP en la hoja y firma
// ES256 del payload. Retorna el payload decodificado (JSON crudo).
func ValidarJWSApple(signedPayload string) ([]byte, error) {
	partes := dividirJWS(signedPayload)
	if partes == nil {
		return nil, errors.New("JWS de Apple malformado")
	}
	headerRaw, err := base64.RawURLEncoding.DecodeString(partes[0])
	if err != nil {
		return nil, fmt.Errorf("header JWS inválido: %w", err)
	}
	var header struct {
		Alg string   `json:"alg"`
		X5c []string `json:"x5c"`
	}
	if err := json.Unmarshal(headerRaw, &header); err != nil {
		return nil, fmt.Errorf("header JWS no es JSON: %w", err)
	}
	if header.Alg != "ES256" {
		return nil, fmt.Errorf("algoritmo JWS inesperado: %s", header.Alg)
	}
	if len(header.X5c) < 2 {
		return nil, errors.New("JWS sin cadena x5c (hoja + intermedio)")
	}

	// Cadena: hoja + intermedios (la raíz puede venir o no — la nuestra es
	// la embebida). Verificar hoja contra la raíz de Apple usando los
	// intermedios del x5c.
	var hoja *x509.Certificate
	intermedios := x509.NewCertPool()
	for i, derB64 := range header.X5c {
		der, err := base64.StdEncoding.DecodeString(derB64)
		if err != nil {
			return nil, fmt.Errorf("certificado x5c[%d] inválido: %w", i, err)
		}
		cert, err := x509.ParseCertificate(der)
		if err != nil {
			return nil, fmt.Errorf("certificado x5c[%d] no parsea: %w", i, err)
		}
		if i == 0 {
			hoja = cert
		} else {
			intermedios.AddCert(cert)
		}
	}
	if _, err := hoja.Verify(x509.VerifyOptions{
		Roots:         appleRootPool,
		Intermediates: intermedios,
		CurrentTime:   time.Now(),
	}); err != nil {
		return nil, fmt.Errorf("cadena x5c no verifica contra Apple Root CA: %w", err)
	}

	// La hoja debe ser un certificado de In-App Purchase de Apple.
	tieneOID := false
	for _, ext := range hoja.Extensions {
		if ext.Id.String() == oidIAPApple {
			tieneOID = true
			break
		}
	}
	if !tieneOID {
		return nil, errors.New("el certificado hoja no es de In-App Purchase de Apple")
	}

	// Firma ES256 del payload con la clave pública de la hoja.
	payload, err := base64.RawURLEncoding.DecodeString(partes[1])
	if err != nil {
		return nil, fmt.Errorf("payload JWS inválido: %w", err)
	}
	firma, err := base64.RawURLEncoding.DecodeString(partes[2])
	if err != nil {
		return nil, fmt.Errorf("firma JWS inválida: %w", err)
	}
	clave, ok := hoja.PublicKey.(*ecdsa.PublicKey)
	if !ok {
		return nil, errors.New("clave pública de la hoja no es ECDSA")
	}
	sum := sha256.Sum256([]byte(partes[0] + "." + partes[1]))
	if !ecdsa.VerifyASN1(clave, sum[:], firma) {
		return nil, errors.New("firma ES256 del JWS no verifica")
	}
	return payload, nil
}

// dividirJWS separa header.payload.signature (base64url, sin padding).
func dividirJWS(s string) []string {
	partes := []string{"", "", ""}
	idx := 0
	desde := 0
	for i := 0; i <= len(s) && idx < 3; i++ {
		if i == len(s) || s[i] == '.' {
			partes[idx] = s[desde:i]
			idx++
			desde = i + 1
		}
	}
	if idx != 3 || desde != len(s)+1 {
		return nil
	}
	for _, p := range partes {
		if p == "" {
			return nil
		}
	}
	return partes
}

// NotificacionAppStore es el payload de una App Store Server
// Notification V2 (tras validar el signedPayload).
type NotificacionAppStore struct {
	NotificationType string `json:"notificationType"`
	Subtype          string `json:"subtype"`
	Data             struct {
		SignedTransactionInfo string `json:"signedTransactionInfo"`
	} `json:"data"`
}

// TransaccionApple es el payload de una transacción de StoreKit 2 (el
// serverVerificationData que la app envía, o el signedTransactionInfo
// embebido en una notificación).
type TransaccionApple struct {
	OriginalTransactionID string `json:"originalTransactionId"`
	AppAccountToken       string `json:"appAccountToken"` // = cuentaID nuestro (UUID)
	ProductID             string `json:"productId"`
	ExpiresDate           int64  `json:"expiresDate"`     // ms epoch
	RevocationDate        int64  `json:"revocationDate"` // ms epoch, 0 si no revocada
}

// Vigente indica si la transacción corre ahora (pagada y no revocada).
func (t TransaccionApple) Vigente(ahora time.Time) bool {
	return t.ExpiresDate > 0 &&
		ahora.UnixMilli() < t.ExpiresDate &&
		t.RevocationDate == 0
}

// ValidarTransaccionApple valida el JWS de una transacción de StoreKit 2.
func ValidarTransaccionApple(signedTransaction string) (*TransaccionApple, error) {
	payload, err := ValidarJWSApple(signedTransaction)
	if err != nil {
		return nil, err
	}
	var tx TransaccionApple
	if err := json.Unmarshal(payload, &tx); err != nil {
		return nil, fmt.Errorf("payload de transacción no es JSON válido: %w", err)
	}
	if tx.OriginalTransactionID == "" || tx.ProductID == "" {
		return nil, errors.New("transacción sin originalTransactionId/productId")
	}
	return &tx, nil
}

// ValidarNotificacionAppStore valida el signedPayload de una ASSN V2.
func ValidarNotificacionAppStore(signedPayload string) (*NotificacionAppStore, error) {
	payload, err := ValidarJWSApple(signedPayload)
	if err != nil {
		return nil, err
	}
	var notif NotificacionAppStore
	if err := json.Unmarshal(payload, &notif); err != nil {
		return nil, fmt.Errorf("payload de notificación no es JSON válido: %w", err)
	}
	return &notif, nil
}

var _ = big.NewInt // reservar import si la validación evoluciona a JWK
