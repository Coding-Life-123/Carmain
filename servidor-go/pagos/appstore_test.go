package pagos

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/asn1"
	"encoding/json"
	"math/big"
	"strconv"
	"strings"
	"testing"
	"time"
)

// cadenaDePrueba genera una cadena de certificados ECDSA (raíz →
// intermedio → hoja con el OID de IAP) y una transacción JWS firmada con
// ella — el equivalente local de lo que produce Apple, para validar la
// LÓGICA de verificación.
type cadenaDePrueba struct {
	raiz         *x509.CertPool
	hojaDER      []byte
	intermedioDER []byte
	hojaClave    *ecdsa.PrivateKey
}

func generarCadenaDePrueba(t *testing.T) *cadenaDePrueba {
	t.Helper()

	raizClave, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	interClave, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	hojaClave, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}

	ahora := time.Now()
	raizTmpl := &x509.Certificate{
		SerialNumber:          big.NewInt(1),
		Subject:               pkix.Name{CommonName: "Raíz de Test"},
		NotBefore:             ahora.Add(-time.Hour),
		NotAfter:              ahora.Add(time.Hour),
		IsCA:                  true,
		BasicConstraintsValid: true,
		KeyUsage:              x509.KeyUsageCertSign,
	}
	raizDER, err := x509.CreateCertificate(rand.Reader, raizTmpl, raizTmpl, &raizClave.PublicKey, raizClave)
	if err != nil {
		t.Fatal(err)
	}
	raizCert, err := x509.ParseCertificate(raizDER)
	if err != nil {
		t.Fatal(err)
	}

	// Intermedio firmado por la raíz (como la cadena de Apple).
	interTmpl := &x509.Certificate{
		SerialNumber:          big.NewInt(2),
		Subject:               pkix.Name{CommonName: "Intermedio de Test"},
		NotBefore:             ahora.Add(-time.Hour),
		NotAfter:              ahora.Add(time.Hour),
		IsCA:                  true,
		BasicConstraintsValid: true,
		KeyUsage:              x509.KeyUsageCertSign,
	}
	interDER, err := x509.CreateCertificate(rand.Reader, interTmpl, raizCert, &interClave.PublicKey, raizClave)
	if err != nil {
		t.Fatal(err)
	}
	interCert, err := x509.ParseCertificate(interDER)
	if err != nil {
		t.Fatal(err)
	}

	// Hoja firmada por el intermedio, con el OID de In-App Purchase.
	oidIAP, err := parsearOID(oidIAPApple)
	if err != nil {
		t.Fatal(err)
	}
	hojaTmpl := &x509.Certificate{
		SerialNumber: big.NewInt(3),
		Subject:      pkix.Name{CommonName: "Hoja IAP de Test"},
		NotBefore:    ahora.Add(-time.Hour),
		NotAfter:     ahora.Add(time.Hour),
		ExtraExtensions: []pkix.Extension{
			{Id: oidIAP, Value: []byte{0x05, 0x00}}, // DER NULL
		},
	}
	hojaDER, err := x509.CreateCertificate(rand.Reader, hojaTmpl, interCert, &hojaClave.PublicKey, interClave)
	if err != nil {
		t.Fatal(err)
	}

	pool := x509.NewCertPool()
	pool.AddCert(raizCert)
	return &cadenaDePrueba{
		raiz:          pool,
		hojaDER:       hojaDER,
		intermedioDER: interDER,
		hojaClave:     hojaClave,
	}
}

// parsearOID convierte "1.2.840..." en asn1.ObjectIdentifier.
func parsearOID(s string) (asn1.ObjectIdentifier, error) {
	var oid asn1.ObjectIdentifier
	for _, seg := range strings.Split(s, ".") {
		n, err := strconv.Atoi(seg)
		if err != nil {
			return nil, err
		}
		oid = append(oid, n)
	}
	return oid, nil
}

// firmarJWS construye un JWS ES256 con x5c [hoja, intermedio] firmado con
// la hoja — la misma forma que usa Apple.
func (c *cadenaDePrueba) firmarJWS(t *testing.T, payload []byte) string {
	t.Helper()
	header := map[string]any{
		"alg": "ES256",
		"x5c": []string{
			base64.StdEncoding.EncodeToString(c.hojaDER),
			base64.StdEncoding.EncodeToString(c.intermedioDER),
		},
	}
	headerJSON, _ := json.Marshal(header)
	h := base64.RawURLEncoding.EncodeToString(headerJSON)
	p := base64.RawURLEncoding.EncodeToString(payload)
	sum := sha256.Sum256([]byte(h + "." + p))
	firma, err := ecdsa.SignASN1(rand.Reader, c.hojaClave, sum[:])
	if err != nil {
		t.Fatal(err)
	}
	return h + "." + p + "." + base64.RawURLEncoding.EncodeToString(firma)
}

func TestValidarJWSApple(t *testing.T) {
	cadena := generarCadenaDePrueba(t)
	original := appleRootPool
	ReemplazarRootsParaTests(cadena.raiz)
	defer ReemplazarRootsParaTests(original)

	payload := []byte(`{"originalTransactionId":"tx-1","appAccountToken":"cuenta-uuid","productId":"carmain.plus.mensual","expiresDate":1893456000000}`)

	// JWS bien firmado → valida y retorna el payload.
	jws := cadena.firmarJWS(t, payload)
	decodificado, err := ValidarJWSApple(jws)
	if err != nil {
		t.Fatalf("JWS válido fue rechazado: %v", err)
	}
	if string(decodificado) != string(payload) {
		t.Fatalf("payload decodificado no coincide: %s", decodificado)
	}

	// Payload alterado → la firma no verifica.
	partes := split3(jws)
	if partes == nil {
		t.Fatal("split de prueba falló")
	}
	alterado := partes[0] + "." +
		base64.RawURLEncoding.EncodeToString([]byte(`{"hack":true}`)) + "." +
		partes[2]
	if _, err := ValidarJWSApple(alterado); err == nil {
		t.Fatal("JWS con payload alterado fue aceptado")
	}

	// Cadena contra la raíz REAL de Apple → rechazada (es de test).
	ReemplazarRootsParaTests(original)
	if _, err := ValidarJWSApple(jws); err == nil {
		t.Fatal("una cadena de test no debe validar contra la raíz real de Apple")
	}
	ReemplazarRootsParaTests(cadena.raiz)

	// Basura → rechazada.
	if _, err := ValidarJWSApple("no-es-un-jws"); err == nil {
		t.Fatal("basura fue aceptada")
	}
}

func TestValidarTransaccionApple(t *testing.T) {
	cadena := generarCadenaDePrueba(t)
	original := appleRootPool
	ReemplazarRootsParaTests(cadena.raiz)
	defer ReemplazarRootsParaTests(original)

	futuro := time.Now().Add(30 * 24 * time.Hour).UnixMilli()
	payload, _ := json.Marshal(map[string]any{
		"originalTransactionId": "tx-abc",
		"appAccountToken":       "cuenta-uuid",
		"productId":             "carmain.plus.mensual",
		"expiresDate":           futuro,
	})
	tx, err := ValidarTransaccionApple(cadena.firmarJWS(t, payload))
	if err != nil {
		t.Fatalf("transacción válida rechazada: %v", err)
	}
	if !tx.Vigente(time.Now()) {
		t.Fatal("transacción con expiresDate futuro debe estar vigente")
	}
	if tx.Vigente(time.Now().Add(60 * 24 * time.Hour)) {
		t.Fatal("transacción vencida no debe estar vigente")
	}
}

func split3(s string) []string {
	var partes []string
	desde := 0
	for i := 0; i <= len(s); i++ {
		if i == len(s) || s[i] == '.' {
			partes = append(partes, s[desde:i])
			desde = i + 1
		}
	}
	if len(partes) != 3 {
		return nil
	}
	return partes
}
