package webmecanico

import (
	"embed"
	"io/fs"
	"mime"
	"net/http"
	"path/filepath"
	"strings"

	"github.com/gin-gonic/gin"
)

//go:embed dist/*
var distFS embed.FS

const cspWebMecanico = "default-src 'self'; " +
	"script-src 'self'; " +
	"style-src 'self' 'unsafe-inline' https://fonts.googleapis.com; " +
	"font-src 'self' https://fonts.gstatic.com; " +
	"img-src 'self' data:; " +
	"connect-src 'self'; " +
	"object-src 'none'; " +
	"base-uri 'none'; " +
	"frame-ancestors 'none'"

// Handler sirve los archivos estáticos de la SPA web-mecanico con CSP estricta.
func Handler() gin.HandlerFunc {
	subFS, err := fs.Sub(distFS, "dist")
	if err != nil {
		panic("error iniciando filesystem embebido de web-mecanico: " + err.Error())
	}

	indexHTML, err := fs.ReadFile(subFS, "index.html")
	if err != nil {
		panic("no se encontro index.html en dist embebido: " + err.Error())
	}

	return func(c *gin.Context) {
		c.Header("Content-Security-Policy", cspWebMecanico)

		reqPath := c.Param("path")
		reqPath = strings.TrimPrefix(reqPath, "/")

		if reqPath == "" || reqPath == "index.html" {
			servirIndex(c, indexHTML)
			return
		}

		data, err := fs.ReadFile(subFS, reqPath)
		if err != nil {
			servirIndex(c, indexHTML)
			return
		}

		if strings.HasPrefix(reqPath, "assets/") {
			c.Header("Cache-Control", "public, max-age=31536000, immutable")
		} else {
			c.Header("Cache-Control", "no-cache")
		}

		ext := filepath.Ext(reqPath)
		mimeType := mime.TypeByExtension(ext)
		if mimeType == "" {
			mimeType = "application/octet-stream"
		}

		c.Data(http.StatusOK, mimeType, data)
	}
}

func servirIndex(c *gin.Context, indexHTML []byte) {
	c.Header("Cache-Control", "no-cache, no-store, must-revalidate")
	c.Data(http.StatusOK, "text/html; charset=utf-8", indexHTML)
}
