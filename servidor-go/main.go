package main

import (
	"context"
	"errors"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/carmain/servidor-go/biblioteca"
	"github.com/carmain/servidor-go/cuentas"
	"github.com/carmain/servidor-go/pagos"
	"github.com/carmain/servidor-go/shared"
	"github.com/gin-gonic/gin"
	"github.com/joho/godotenv"
)

func main() {
	if err := godotenv.Load(); err != nil {
		log.Println("[main] no se pudo cargar .env, usando variables de entorno del sistema")
	}

	if strings.TrimSpace(os.Getenv("GIN_MODE")) == "" {
		gin.SetMode(gin.ReleaseMode)
	}

	apiKey := strings.TrimSpace(os.Getenv("API_KEY"))
	if apiKey == "" && os.Getenv("ALLOW_INSECURE_NO_API_KEY") != "true" {
		log.Fatal("[main] API_KEY obligatoria (configúrala en .env o fija ALLOW_INSECURE_NO_API_KEY=true solo en LAN dev)")
	}

	rutaCuentas := strings.TrimSpace(os.Getenv("CUENTAS_DB_PATH"))
	if rutaCuentas == "" {
		rutaCuentas = "data/cuentas.json"
	}
	store, err := cuentas.NewStore(rutaCuentas)
	if err != nil {
		log.Fatalf("[main] error inicializando almacén de cuentas (%s): %v", rutaCuentas, err)
	}

	r := nuevoRouterConCuentas(apiKey, rateLimitProduccion(), store)

	bindAddr := strings.TrimSpace(os.Getenv("BIND_ADDR"))
	if bindAddr == "" {
		bindAddr = "127.0.0.1"
	}
	port := strings.TrimSpace(os.Getenv("PORT"))
	if port == "" {
		port = "8080"
	}
	addr := bindAddr + ":" + port

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	srv := &http.Server{
		Addr:              addr,
		Handler:           r,
		BaseContext:       func(_ net.Listener) context.Context { return ctx },
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      90 * time.Second,
		IdleTimeout:       60 * time.Second,
		MaxHeaderBytes:    1 << 16,
	}

	// Telemetría mínima (S-03): resumen periódico en el log para detectar
	// anomalías (pico de sesiones activas, crecimiento inesperado de cuentas).
	go func() {
		ticker := time.NewTicker(6 * time.Hour)
		defer ticker.Stop()
		for range ticker.C {
			log.Printf("[telemetria] sesiones_taller_activas=%d cuentas=%d",
				shared.Sesiones.ContarActivas(), store.ContarCuentas())
		}
	}()

	// Reconciliación diaria de suscripciones de pago: degrada las past_due
	// cuya gracia venció y re-consulta Mercado Pago por las suscripciones
	// activas cuyo período pasó (red de seguridad si un webhook se perdió).
	go func() {
		clienteMP := pagos.DesdeEnv()
		ticker := time.NewTicker(24 * time.Hour)
		defer ticker.Stop()
		for range ticker.C {
			expiradas := store.ExpirarSuscripciones(time.Now().UTC())
			if expiradas > 0 {
				log.Printf("[pagos] %d suscripción(es) expiraron tras la gracia past_due", expiradas)
			}
			if clienteMP == nil {
				continue
			}
			for _, cuentaID := range store.SuscripcionesParaReconciliar(time.Now().UTC()) {
				preapprovalID, err := store.PreapprovalDeCuenta(cuentaID)
				if err != nil {
					continue
				}
				sus, err := clienteMP.ObtenerPreapproval(preapprovalID)
				if err != nil {
					log.Printf("[pagos] reconciliación: error consultando %s: %v", preapprovalID, err)
					continue
				}
				switch sus.Status {
				case "authorized":
					if _, err := store.ActivarSuscripcion(cuentaID, "", pagos.ParsearFechaMP(sus.RawNextPayment)); err == nil {
						log.Printf("[pagos] reconciliación: suscripción de %s renovada", cuentaID)
					}
				case "cancelled":
					_ = store.CancelarSuscripcion(cuentaID)
				}
			}
		}
	}()

	go func() {
		log.Printf("[main] servidor escuchando en %s (auth API_KEY: %v, claves Gemini: %d)",
			addr, apiKey != "", biblioteca.GeminiCantidadClaves())
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatalf("[main] error al iniciar servidor: %v", err)
		}
	}()

	<-ctx.Done()
	log.Println("[main] apagando servidor ordenadamente...")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = srv.Shutdown(shutdownCtx)
}
