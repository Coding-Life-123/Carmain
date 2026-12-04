package webapp

import (
	"embed"
	"io/fs"
	"mime"
	"net/http"
	"path/filepath"
	"strings"

	"github.com/gin-gonic/gin"
)

//go:embed dist
var distFS embed.FS

// CSP adaptada a Flutter Web (CanvasKit + sqlite3.wasm + logos externos de marcas)
// manteniendo script-src sin 'unsafe-inline' ni 'unsafe-eval' y base-uri 'self'
// para soportar <base href="/app/">.
const cspWebApp = "default-src 'self'; " +
	"script-src 'self' 'wasm-unsafe-eval'; " +
	"style-src 'self' 'unsafe-inline'; " +
	"font-src 'self' data:; " +
	"img-src 'self' data: blob: https://raw.githubusercontent.com https://www.google.com; " +
	"connect-src 'self' https://raw.githubusercontent.com https://www.google.com; " +
	"worker-src 'self' blob:; " +
	"object-src 'none'; " +
	"base-uri 'self'; " +
	"frame-ancestors 'none'"

// Handler sirve la PWA Flutter Web embebida bajo /app/ con CSP y MIME estrictos.
func Handler() gin.HandlerFunc {
	subFS, err := fs.Sub(distFS, "dist")
	if err != nil {
		panic("error iniciando filesystem embebido de webapp: " + err.Error())
	}

	indexHTML, err := fs.ReadFile(subFS, "index.html")
	if err != nil {
		panic("no se encontró index.html en webapp/dist embebido: " + err.Error())
	}

	return func(c *gin.Context) {
		c.Header("Content-Security-Policy", cspWebApp)

		reqPath := strings.TrimPrefix(c.Param("path"), "/")
		if reqPath == "" || reqPath == "index.html" {
			servirIndex(c, indexHTML)
			return
		}

		data, err := fs.ReadFile(subFS, reqPath)
		if err != nil {
			// Solo hacer fallback a index.html para rutas SPA sin extensión de archivo.
			if !strings.Contains(filepath.Base(reqPath), ".") {
				servirIndex(c, indexHTML)
				return
			}
			c.Status(http.StatusNotFound)
			return
		}

		switch {
		case reqPath == "flutter_bootstrap.js" ||
			reqPath == "flutter_service_worker.js" ||
			reqPath == "manifest.json" ||
			reqPath == "version.json":
			c.Header("Cache-Control", "no-cache, no-store, must-revalidate")
		case strings.HasPrefix(reqPath, "assets/"):
			c.Header("Cache-Control", "public, max-age=86400")
		default:
			c.Header("Cache-Control", "public, max-age=3600")
		}

		c.Data(http.StatusOK, detectarMime(reqPath), data)
	}
}

func servirIndex(c *gin.Context, indexHTML []byte) {
	c.Header("Cache-Control", "no-cache, no-store, must-revalidate")
	c.Data(http.StatusOK, "text/html; charset=utf-8", indexHTML)
}

func detectarMime(reqPath string) string {
	ext := strings.ToLower(filepath.Ext(reqPath))
	switch ext {
	case ".wasm":
		return "application/wasm"
	case ".js", ".mjs":
		return "application/javascript; charset=utf-8"
	case ".json":
		return "application/json; charset=utf-8"
	case ".html":
		return "text/html; charset=utf-8"
	case ".css":
		return "text/css; charset=utf-8"
	case ".png":
		return "image/png"
	case ".svg":
		return "image/svg+xml"
	case ".otf":
		return "font/otf"
	case ".ttf":
		return "font/ttf"
	case ".woff2":
		return "font/woff2"
	}
	if m := mime.TypeByExtension(ext); m != "" {
		return m
	}
	return "application/octet-stream"
}
