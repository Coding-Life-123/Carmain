package biblioteca

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"
)

const (
	maxGeminiSuccessBytes = 2 << 20 // 2 MB
	maxGeminiErrorBytes   = 4096
)

type geminiHTTPStatusError struct {
	statusCode int
	detalle    string
}

func (e *geminiHTTPStatusError) Error() string {
	return fmt.Sprintf("Gemini respondió %d: %s", e.statusCode, e.detalle)
}

type geminiRequest struct {
	Contents []geminiContent `json:"contents"`
	Tools    []geminiTool    `json:"tools,omitempty"`
}

type geminiContent struct {
	Role  string       `json:"role"`
	Parts []geminiPart `json:"parts"`
}

type geminiPart struct {
	Text string `json:"text"`
}

type geminiTool struct {
	GoogleSearch map[string]any `json:"google_search,omitempty"`
}

type geminiResponse struct {
	Candidates []struct {
		Content struct {
			Parts []struct {
				Text string `json:"text"`
			} `json:"parts"`
		} `json:"content"`
	} `json:"candidates"`
}

var (
	ruletaMu    sync.Mutex
	indiceClave int

	geminiBaseURL  string
	httpClientMock *http.Client
)

func geminiApiKeys() []string {
	var keys []string
	for i := 1; i <= 20; i++ {
		k := strings.TrimSpace(os.Getenv(fmt.Sprintf("API_KEY%d", i)))
		if k == "" {
			k = strings.TrimSpace(os.Getenv(fmt.Sprintf("GEMINI_API_KEY%d", i)))
		}
		if k == "" {
			k = strings.TrimSpace(os.Getenv(fmt.Sprintf("API_KEY_%d", i)))
		}
		if k == "" {
			k = strings.TrimSpace(os.Getenv(fmt.Sprintf("GEMINI_API_KEY_%d", i)))
		}
		if k != "" {
			keys = append(keys, k)
		}
	}

	if raw := strings.TrimSpace(os.Getenv("GEMINI_API_KEYS")); raw != "" {
		for _, part := range strings.Split(raw, ",") {
			part = strings.TrimSpace(part)
			if part != "" {
				keys = append(keys, part)
			}
		}
	}

	if single := strings.TrimSpace(os.Getenv("GEMINI_API_KEY")); single != "" {
		yaExiste := false
		for _, exist := range keys {
			if exist == single {
				yaExiste = true
				break
			}
		}
		if !yaExiste {
			keys = append(keys, single)
		}
	}

	return keys
}

// GeminiCantidadClaves retorna cuántas claves Gemini están configuradas.
func GeminiCantidadClaves() int {
	return len(geminiApiKeys())
}

func geminiApiKey() string {
	keys := geminiApiKeys()
	if len(keys) == 0 {
		return ""
	}
	ruletaMu.Lock()
	defer ruletaMu.Unlock()
	return keys[indiceClave%len(keys)]
}

func geminiModelo() string {
	m := os.Getenv("GEMINI_MODEL")
	if m == "" {
		m = "gemini-2.5-flash"
	}
	return m
}

func ejecutarLlamadaGeminiCtx(ctx context.Context, prompt, apiKey string) (string, error) {
	reqBody := geminiRequest{
		Contents: []geminiContent{{
			Role:  "user",
			Parts: []geminiPart{{Text: prompt}},
		}},
		Tools: []geminiTool{{GoogleSearch: map[string]any{}}},
	}

	bodyJSON, err := json.Marshal(reqBody)
	if err != nil {
		return "", fmt.Errorf("error marshalling request: %w", err)
	}

	endpoint := geminiBaseURL
	if endpoint == "" {
		endpoint = fmt.Sprintf(
			"https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent",
			geminiModelo())
	}

	req, err := http.NewRequestWithContext(ctx, "POST", endpoint, bytes.NewReader(bodyJSON))
	if err != nil {
		return "", fmt.Errorf("error creando request: %w", err)
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("x-goog-api-key", apiKey)

	client := httpClientMock
	if client == nil {
		client = &http.Client{Timeout: 60 * time.Second}
	}

	resp, err := client.Do(req)
	if err != nil {
		return "", fmt.Errorf("error en llamada HTTP: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, maxGeminiErrorBytes))
		return "", &geminiHTTPStatusError{
			statusCode: resp.StatusCode,
			detalle:    strings.TrimSpace(string(body)),
		}
	}

	var apiResp geminiResponse
	limited := io.LimitReader(resp.Body, maxGeminiSuccessBytes)
	if err := json.NewDecoder(limited).Decode(&apiResp); err != nil {
		return "", fmt.Errorf("error decodeando respuesta: %w", err)
	}

	var sb strings.Builder
	for _, cand := range apiResp.Candidates {
		for _, part := range cand.Content.Parts {
			sb.WriteString(part.Text)
		}
	}
	texto := strings.TrimSpace(sb.String())
	if texto == "" {
		return "", errors.New("respuesta de Gemini sin contenido")
	}

	return texto, nil
}

func llamarGemini(prompt string) (string, error) {
	return llamarGeminiCtx(context.Background(), prompt)
}

func llamarGeminiCtx(ctx context.Context, prompt string) (string, error) {
	keys := geminiApiKeys()
	if len(keys) == 0 {
		return "", errors.New("GEMINI_API_KEY no configurada")
	}

	ruletaMu.Lock()
	idxInicio := indiceClave % len(keys)
	ruletaMu.Unlock()

	var ultimoErr error
	for i := 0; i < len(keys); i++ {
		if ctx.Err() != nil {
			return "", ctx.Err()
		}

		idxActual := (idxInicio + i) % len(keys)
		clave := keys[idxActual]
		numClave := idxActual + 1

		log.Printf("[gemini] llamando API con API_KEY#%d...", numClave)
		texto, err := ejecutarLlamadaGeminiCtx(ctx, prompt, clave)
		if err == nil {
			ruletaMu.Lock()
			indiceClave = idxActual
			ruletaMu.Unlock()
			if i > 0 {
				log.Printf("[gemini] llamada exitosa tras rotar a API_KEY#%d", numClave)
			}
			return texto, nil
		}

		ultimoErr = err
		if errors.Is(err, context.Canceled) || errors.Is(err, context.DeadlineExceeded) {
			return "", err
		}

		// No rotar todas las claves si el propio request fue rechazado por formato (400 Bad Request).
		var httpErr *geminiHTTPStatusError
		if errors.As(err, &httpErr) && httpErr.statusCode == http.StatusBadRequest {
			log.Printf("[gemini] rechazo 400 con API_KEY#%d; abortando rotación", numClave)
			return "", err
		}

		log.Printf("[gemini] fallo con API_KEY#%d (%v) — rotando", numClave, err)

		ruletaMu.Lock()
		indiceClave = (idxActual + 1) % len(keys)
		ruletaMu.Unlock()
	}

	return "", fmt.Errorf("todas las API keys de Gemini fallaron (%d probadas, último error: %w)", len(keys), ultimoErr)
}

func extraerJSON(texto string) string {
	texto = strings.TrimSpace(texto)

	if i := strings.Index(texto, "```"); i >= 0 {
		resto := texto[i+3:]
		if len(resto) >= 4 && strings.EqualFold(resto[:4], "json") {
			resto = resto[4:]
		}
		if j := strings.Index(resto, "```"); j >= 0 {
			if bloque := strings.TrimSpace(resto[:j]); bloque != "" {
				return bloque
			}
		}
	}

	if i := strings.Index(texto, "{"); i >= 0 {
		profundidad := 0
		enCadena := false
		escape := false
		for j := i; j < len(texto); j++ {
			c := texto[j]
			switch {
			case enCadena:
				if escape {
					escape = false
				} else if c == '\\' {
					escape = true
				} else if c == '"' {
					enCadena = false
				}
			case c == '"':
				enCadena = true
			case c == '{':
				profundidad++
			case c == '}':
				profundidad--
				if profundidad == 0 {
					return texto[i : j+1]
				}
			}
		}
	}

	return texto
}
