package webapp_test

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/carmain/servidor-go/webapp"
	"github.com/gin-gonic/gin"
)

func TestWebAppHandler(t *testing.T) {
	gin.SetMode(gin.TestMode)
	r := gin.New()

	handler := webapp.Handler()
	r.GET("/app", func(c *gin.Context) {
		c.Redirect(http.StatusMovedPermanently, "/app/")
	})
	r.GET("/app/*path", handler)

	t.Run("sirve index.html en /app/ con CSP para Wasm", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, "/app/", nil)
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)

		if w.Code != http.StatusOK {
			t.Fatalf("se esperaba 200, got %d", w.Code)
		}
		if !strings.Contains(w.Body.String(), "<title>CarMain</title>") {
			t.Errorf("index.html no contiene título CarMain")
		}
		if !strings.Contains(w.Body.String(), `<base href="/app/">`) {
			t.Errorf("index.html debe conservar <base href=\"/app/\">")
		}
		csp := w.Header().Get("Content-Security-Policy")
		if !strings.Contains(csp, "'wasm-unsafe-eval'") || !strings.Contains(csp, "worker-src 'self' blob:") {
			t.Errorf("CSP inesperada: %q", csp)
		}
		if cc := w.Header().Get("Cache-Control"); !strings.Contains(cc, "no-cache") {
			t.Errorf("Cache-Control esperado no-cache, got %q", cc)
		}
	})

	t.Run("sirve sqlite3.wasm con MIME application/wasm y drift_worker.js", func(t *testing.T) {
		reqWasm := httptest.NewRequest(http.MethodGet, "/app/sqlite3.wasm", nil)
		wWasm := httptest.NewRecorder()
		r.ServeHTTP(wWasm, reqWasm)
		if wWasm.Code != http.StatusOK || wWasm.Header().Get("Content-Type") != "application/wasm" {
			t.Errorf("sqlite3.wasm esperado 200 application/wasm, got %d %q", wWasm.Code, wWasm.Header().Get("Content-Type"))
		}

		reqWorker := httptest.NewRequest(http.MethodGet, "/app/drift_worker.js", nil)
		wWorker := httptest.NewRecorder()
		r.ServeHTTP(wWorker, reqWorker)
		if wWorker.Code != http.StatusOK || !strings.Contains(wWorker.Header().Get("Content-Type"), "javascript") {
			t.Errorf("drift_worker.js esperado 200 javascript, got %d %q", wWorker.Code, wWorker.Header().Get("Content-Type"))
		}
	})

	t.Run("fallback SPA para rutas virtuales y 404 para assets inexistentes", func(t *testing.T) {
		reqSpa := httptest.NewRequest(http.MethodGet, "/app/vehiculo/123", nil)
		wSpa := httptest.NewRecorder()
		r.ServeHTTP(wSpa, reqSpa)
		if wSpa.Code != http.StatusOK || !strings.Contains(wSpa.Body.String(), "<title>CarMain</title>") {
			t.Errorf("fallback SPA esperado 200 con index.html, got %d", wSpa.Code)
		}

		reqMiss := httptest.NewRequest(http.MethodGet, "/app/no-existe.js", nil)
		wMiss := httptest.NewRecorder()
		r.ServeHTTP(wMiss, reqMiss)
		if wMiss.Code != http.StatusNotFound {
			t.Errorf("archivo con extensión inexistente esperado 404, got %d", wMiss.Code)
		}
	})
}
