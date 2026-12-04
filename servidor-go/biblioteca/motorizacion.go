package biblioteca

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/carmain/servidor-go/shared"
	"github.com/gin-gonic/gin"
)

type entryMotorizacion struct {
	resp      *shared.RespuestaMotorizacion
	ultimoUso time.Time
}

var cacheMotorizaciones = struct {
	mu   sync.Mutex
	data map[string]*entryMotorizacion
}{data: make(map[string]*entryMotorizacion)}

var motorizacionCoalescer = NewCoalescer[*shared.RespuestaMotorizacion]()

func (h *Handler) MotorizacionHandler(c *gin.Context) {
	tipoVehiculo := normalizarTipoVehiculo(c.Query("tipoVehiculo"))
	if tipoVehiculo == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "tipoVehiculo inválido"})
		return
	}
	marca := c.Query("marca")
	modelo := c.Query("modelo")
	anioStr := c.Query("anio")
	trim := c.Query("trim")

	if marca == "" || modelo == "" || anioStr == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"error": "parámetros requeridos: marca, modelo, anio",
		})
		return
	}

	anio, err := strconv.Atoi(anioStr)
	if err != nil || anio < 1900 || anio > time.Now().Year()+2 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "anio inválido"})
		return
	}

	cuentaID, permitido := h.verificarAccesoIA(c)
	if !permitido {
		return
	}

	clave := fmt.Sprintf("%s|%s|%s|%d|%s", tipoVehiculo, marca, modelo, anio, trim)

	// 1. Buscar en cache
	cacheMotorizaciones.mu.Lock()
	ent, ok := cacheMotorizaciones.data[clave]
	if ok {
		ent.ultimoUso = time.Now()
		hit := *ent.resp
		cacheMotorizaciones.mu.Unlock()
		log.Printf("[motorizacion] servido desde cache")
		hit.DesdeCache = true
		c.JSON(http.StatusOK, hit)
		return
	}
	cacheMotorizaciones.mu.Unlock()

	if !h.verificarCupoIAMiss(c, cuentaID) {
		return
	}

	// 2. Investigar con singleflight + context
	ctx := c.Request.Context()
	resp, _ := motorizacionCoalescer.Do(clave, func() (*shared.RespuestaMotorizacion, error) {
		r := investigarMotorizacionParaCtx(ctx, tipoVehiculo, marca, modelo, anio, trim)
		r.DesdeCache = false
		if len(r.Motores) > 0 || len(r.Transmisiones) > 0 {
			cacheMotorizaciones.mu.Lock()
			cacheMotorizaciones.data[clave] = &entryMotorizacion{resp: r, ultimoUso: time.Now()}
			if len(cacheMotorizaciones.data) > maxCacheEntries {
				var oldK string
				var oldT time.Time
				first := true
				for k, v := range cacheMotorizaciones.data {
					if first || v.ultimoUso.Before(oldT) {
						oldK = k
						oldT = v.ultimoUso
						first = false
					}
				}
				if oldK != "" {
					delete(cacheMotorizaciones.data, oldK)
				}
			}
			cacheMotorizaciones.mu.Unlock()
		}
		return r, nil
	})
	h.registrarUsoIAMiss(cuentaID)

	c.JSON(http.StatusOK, resp)
}

func investigarMotorizacion(marca, modelo string, anio int, trim string) *shared.RespuestaMotorizacion {
	return investigarMotorizacionParaCtx(context.Background(), "automovil", marca, modelo, anio, trim)
}

func investigarMotorizacionCtx(ctx context.Context, marca, modelo string, anio int, trim string) *shared.RespuestaMotorizacion {
	return investigarMotorizacionParaCtx(ctx, "automovil", marca, modelo, anio, trim)
}

func investigarMotorizacionParaCtx(ctx context.Context, tipoVehiculo, marca, modelo string, anio int, trim string) *shared.RespuestaMotorizacion {
	vacia := &shared.RespuestaMotorizacion{
		Motores:       []shared.OpcionMotor{},
		Transmisiones: []shared.OpcionTransmision{},
	}

	if geminiApiKey() == "" {
		log.Println("[motorizacion] GEMINI_API_KEY no configurada — sin sugerencias")
		return vacia
	}

	texto, err := llamarGeminiCtx(ctx, construirPromptMotorizacionPara(tipoVehiculo, marca, modelo, anio, trim))
	if err != nil {
		log.Printf("[motorizacion] error llamando a Gemini: %v", err)
		return vacia
	}

	return parsearRespuestaMotorizacion(texto)
}

// parsearRespuestaMotorizacion extrae la respuesta del texto de Gemini
// con parseo tolerante POR ÍTEM (los mismos helpers que /api/componente):
// un motor con campos ilegibles — p. ej. "cilindros": "4" en string — se
// corrige o descarta solo. Un Unmarshal directo del struct tipado
// tumbaría TODA la respuesta por un solo campo en formato inesperado.
//
// Separado de investigarMotorizacion para poder testear el parseo sin
// llamar a la API.
func parsearRespuestaMotorizacion(texto string) *shared.RespuestaMotorizacion {
	vacia := &shared.RespuestaMotorizacion{
		Motores:       []shared.OpcionMotor{},
		Transmisiones: []shared.OpcionTransmision{},
	}

	var crudo struct {
		Motores       []any  `json:"motores"`
		Transmisiones []any  `json:"transmisiones"`
		Drivetrain    string `json:"drivetrain"`
	}
	if err := json.Unmarshal([]byte(extraerJSON(texto)), &crudo); err != nil {
		log.Printf("[motorizacion] error parseando respuesta de Gemini: %v", err)
		return vacia
	}

	drivetrainNorm := normalizarDrivetrain(crudo.Drivetrain)
	switch drivetrainNorm {
	case "FWD", "RWD", "AWD", "4WD", "CADENA", "CORREA", "CARDAN":
	default:
		drivetrainNorm = ""
	}

	resp := &shared.RespuestaMotorizacion{
		Motores:       []shared.OpcionMotor{},
		Transmisiones: []shared.OpcionTransmision{},
		Drivetrain:    drivetrainNorm,
	}
	for _, m := range crudo.Motores {
		mapa, ok := m.(map[string]any)
		if !ok {
			continue // ítem basura — no tumba el resto
		}
		op := parsearOpcionMotor(mapa)
		if op.Codigo != "" {
			resp.Motores = append(resp.Motores, op)
		}
	}
	for _, t := range crudo.Transmisiones {
		mapa, ok := t.(map[string]any)
		if !ok {
			continue
		}
		op := parsearOpcionTransmision(mapa)
		if op.Codigo != "" {
			resp.Transmisiones = append(resp.Transmisiones, op)
		}
	}
	return resp
}

// construirPromptMotorizacion pide a Gemini las motorizaciones de fábrica
// de un modelo/año, con búsqueda web para verificar datos reales.
//
// IMPORTANTE: "combustible" y "tipo" son un contrato con la app móvil
// (enums TipoCombustible y TipoTransmision en app/lib/models/enums.dart) —
// valores fuera de esos conjuntos se ignoran en el cliente.
func construirPromptMotorizacion(marca, modelo string, anio int, trim string) string {
	return construirPromptMotorizacionPara("automovil", marca, modelo, anio, trim)
}

func construirPromptMotorizacionPara(tipoVehiculo, marca, modelo string, anio int, trim string) string {
	trimTexto := sanitizarCampoPrompt(trim, 64)
	if trimTexto == "" {
		trimTexto = "(no especificado)"
	}
	marcaLimpia := sanitizarCampoPrompt(marca, 64)
	modeloLimpio := sanitizarCampoPrompt(modelo, 64)

	if strings.EqualFold(tipoVehiculo, "motocicleta") {
		return fmt.Sprintf(`Eres un experto en motocicletas con acceso a búsqueda web. Investiga las motorizaciones de fábrica ofrecidas para esta motocicleta:

- Tipo de vehículo: Motocicleta
- Marca: %s
- Modelo: %s
- Año: %d
- Trim / Versión: %s

Usa la búsqueda web para verificar los datos reales de ese modelo/año específico (motor, cilindrada exacta en litros —ej. 0.689 para 689 cc—, transmisión y transmisión secundaria).

Devuelve EXCLUSIVAMENTE un JSON válido (sin markdown, sin texto adicional) con esta estructura:

{
  "drivetrain": "CADENA | CORREA | CARDAN",
  "motores": [
    {
      "codigo": "código o designación de motor de fábrica (ej. CP2)",
      "descripcion": "descripción corta (ej. 689 cc bicilíndrico en paralelo DOHC)",
      "combustible": "gasolina | electrico",
      "cilindrada": 0.689,
      "cilindros": 2,
      "aspiracion": "NA",
      "potenciaHp": 73,
      "torqueNm": 67
    }
  ],
  "transmisiones": [
    {
      "codigo": "código o nombre corto de caja (ej. Manual 6 velocidades o CVT)",
      "descripcion": "descripción corta",
      "tipo": "manual | cvt | dct | automatedManual",
      "marchas": 6
    }
  ]
}

Reglas:
- "combustible" y "tipo" DEBEN ser exactamente uno de los valores listados (el consumidor los valida contra enums estrictos).
- "cilindrada" DEBE expresarse SIEMPRE en litros (ej. 150 cc = 0.15, 689 cc = 0.689, 1000 cc = 1.0).
- "drivetrain" indica la transmisión secundaria de fábrica: "CADENA", "CORREA" o "CARDAN". Si no estás seguro, OMÍTELO.
- "potenciaHp" es la potencia en HP y "torqueNm" en Nm (números sin unidad). Si la fuente solo da otra unidad, CONVIERTE exactamente con: 1 kW = 1.341 HP; 1 PS (CV) = 0.9863 HP; 1 lb-ft = 1.3558 Nm; 1 kgm = 9.8067 Nm. NUNCA reportes la cifra sin convertir.
- Usa códigos reales de fábrica; si no existe código público, usa un nombre descriptivo corto (ej. "Monocilíndrico 155 cc"). NUNCA escribas "Desconocido", "Unknown" o "N/A".
- Campos opcionales: omítelos si no los conoces con certeza.
- Si no encuentras datos confiables de la motocicleta, devuelve {"motores": [], "transmisiones": []}. NO inventes.`,
			marcaLimpia, modeloLimpio, anio, trimTexto)
	}

	return fmt.Sprintf(`Eres un experto automotriz con acceso a búsqueda web. Investiga las motorizaciones de fábrica ofrecidas para este vehículo:

- Marca: %s
- Modelo: %s
- Año: %d
- Trim: %s

Usa la búsqueda web para verificar los datos reales de ese modelo/año específico (códigos de motor y de transmisión que el fabricante usó de fábrica).

Devuelve EXCLUSIVAMENTE un JSON válido (sin markdown, sin texto adicional) con esta estructura:

{
  "drivetrain": "FWD | RWD | AWD | 4WD",
  "motores": [
    {
      "codigo": "código de motor de fábrica (ej. 2JZ-GTE)",
      "descripcion": "descripción corta (ej. 3.0L I6 biturbo)",
      "combustible": "gasolina | diesel | hibrido | electrico | gas",
      "cilindrada": 3.0,
      "cilindros": 6,
      "aspiracion": "NA | Turbo | Twin-Turbo | Supercharger",
      "potenciaHp": 280,
      "torqueNm": 450
    }
  ],
  "transmisiones": [
    {
      "codigo": "código de caja de fábrica (ej. R154)",
      "descripcion": "descripción corta (ej. manual 5 velocidades)",
      "tipo": "manual | automatica | cvt | dct | automatedManual",
      "marchas": 5
    }
  ]
}

Reglas:
- "combustible" y "tipo" DEBEN ser exactamente uno de los valores listados (el consumidor los valida contra enums estrictos).
- "drivetrain" es la tracción de fábrica de ese modelo/año (ej. Mustang → RWD, Golf → FWD). DEBE ser exactamente uno de los valores listados; si el modelo se ofreció con varias tracciones o no estás seguro, OMÍTELO.
- "potenciaHp" es la potencia de esa motorización en caballos de fuerza (HP) y "torqueNm" su torque en newton-metro (Nm): números sin unidad. Si la fuente solo da otra unidad, CONVIERTE exactamente con: 1 kW = 1.341 HP; 1 PS (CV) = 0.9863 HP; 1 lb-ft = 1.3558 Nm; 1 kgm = 9.8067 Nm. NUNCA reportes la cifra de otra unidad sin convertir.
- Lista TODAS las motorizaciones de fábrica de ese modelo/año (típicamente 1 a 4 opciones).
- Usa códigos reales de fábrica; si un código no existe públicamente, usa un nombre descriptivo corto (ej. "Manual 5 velocidades"). NUNCA escribas "Desconocido", "Unknown" o "N/A" como código.
- Campos opcionales (descripcion, cilindrada, cilindros, aspiracion, potenciaHp, torqueNm, marchas): omítelos si no los conoces con certeza.
- Si no encuentras datos confiables del vehículo, devuelve {"motores": [], "transmisiones": []}. NO inventes.`,
		marcaLimpia, modeloLimpio, anio, trimTexto)
}
